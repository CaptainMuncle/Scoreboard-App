import Foundation
import Network
import Observation

/// Connects the controller iPhone to one or more scoreboard iPads over the local
/// network or peer-to-peer Wi-Fi, so it works even in gyms without Wi-Fi.
///
/// The scoreboard advertises itself with Bonjour; the controller browses and connects
/// to the board the coach picks (remembered for automatic reconnects).
@Observable
final class PeerLink {
    enum Role { case controller, display }

    static let serviceType = "_scoped-board._tcp"

    let role: Role
    private(set) var nearbyBoards: [String] = []
    private(set) var connectedNames: [String] = []
    var isConnected: Bool { !connectedNames.isEmpty }

    /// Called with each payload received from a peer.
    @ObservationIgnored var onReceive: ((Data) -> Void)?
    /// Called whenever a new peer finishes connecting.
    @ObservationIgnored var onPeerConnected: (() -> Void)?

    @ObservationIgnored private var displayName: String
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var endpoints: [String: NWEndpoint] = [:]
    @ObservationIgnored private var peers: [PeerConnection] = []

    private static let rememberedBoardKey = "rememberedBoardName"

    init(role: Role, displayName: String) {
        self.role = role
        self.displayName = displayName
    }

    private static var parameters: NWParameters {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        return parameters
    }

    // MARK: Lifecycle

    func start() {
        stop()
        switch role {
        case .display: startListening()
        case .controller: startBrowsing()
        }
    }

    func stop() {
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        peers.forEach { $0.close() }
        peers = []
        connectedNames = []
    }

    func restart() {
        nearbyBoards = []
        endpoints = [:]
        start()
    }

    /// Renames this board on the network.
    func rename(to name: String) {
        guard name != displayName else { return }
        displayName = name
        restart()
    }

    func send(_ data: Data) {
        for peer in peers where peer.isReady {
            peer.send(data)
        }
    }

    // MARK: Display (listener)

    private func startListening() {
        guard let listener = try? NWListener(using: Self.parameters) else { return }
        listener.service = NWListener.Service(name: displayName, type: Self.serviceType)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.add(PeerConnection(name: "Coach", connection: connection)) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed = state { self?.retryLater() }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    // MARK: Controller (browser)

    var rememberedBoard: String? {
        UserDefaults.standard.string(forKey: Self.rememberedBoardKey)
    }

    func connect(toBoard name: String) {
        UserDefaults.standard.set(name, forKey: Self.rememberedBoardKey)
        guard let endpoint = endpoints[name], !peers.contains(where: { $0.name == name }) else { return }
        add(PeerConnection(name: name, connection: NWConnection(to: endpoint, using: Self.parameters)))
    }

    func forgetBoard() {
        UserDefaults.standard.removeObject(forKey: Self.rememberedBoardKey)
        peers.forEach { $0.close() }
        peers = []
        connectedNames = []
    }

    private func startBrowsing() {
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: Self.parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed = state { self?.retryLater() }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [String: NWEndpoint] = [:]
        for result in results {
            if case let .service(name, _, _, _) = result.endpoint {
                found[name] = result.endpoint
            }
        }
        endpoints = found
        nearbyBoards = found.keys.sorted()
        reconnectRememberedBoard()
    }

    private func reconnectRememberedBoard() {
        guard role == .controller, let name = rememberedBoard, endpoints[name] != nil else { return }
        connect(toBoard: name)
    }

    // MARK: Connections

    private func add(_ peer: PeerConnection) {
        peer.onReady = { [weak self] in
            self?.refreshNames()
            self?.onPeerConnected?()
        }
        peer.onMessage = { [weak self] data in self?.onReceive?(data) }
        peer.onClose = { [weak self, weak peer] in
            guard let self else { return }
            self.peers.removeAll { $0 === peer }
            self.refreshNames()
            // Keep trying the coach's board if the link drops mid-game.
            Task {
                try? await Task.sleep(for: .seconds(2))
                self.reconnectRememberedBoard()
            }
        }
        peers.append(peer)
        peer.start()
    }

    private func refreshNames() {
        connectedNames = peers.filter(\.isReady).map(\.name)
    }

    private func retryLater() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            self.start()
        }
    }
}

/// One TCP connection carrying length-prefixed messages (4-byte big-endian size + JSON).
private final class PeerConnection {
    let name: String
    private let connection: NWConnection
    private(set) var isReady = false

    var onReady: (() -> Void)?
    var onMessage: ((Data) -> Void)?
    var onClose: (() -> Void)?

    private static let maxMessageSize = 1_000_000

    init(name: String, connection: NWConnection) {
        self.name = name
        self.connection = connection
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        connection.start(queue: .main)
        receiveHeader()
    }

    func close() {
        onClose = nil
        connection.cancel()
    }

    func send(_ data: Data) {
        var framed = Data()
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { framed.append(contentsOf: $0) }
        framed.append(data)
        connection.send(content: framed, completion: .contentProcessed { _ in })
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isReady = true
            onReady?()
        case .waiting:
            // No route to the board right now; give up and let the reconnect logic retry.
            connection.cancel()
        case .failed, .cancelled:
            isReady = false
            let close = onClose
            onClose = nil
            close?()
        default:
            break
        }
    }

    private func receiveHeader() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard error == nil, let header, header.count == 4 else {
                    if isComplete || error != nil { self.connection.cancel() }
                    return
                }
                let length = header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                guard length > 0, length <= Self.maxMessageSize else {
                    self.connection.cancel()
                    return
                }
                self.receiveBody(length: Int(length))
            }
        }
    }

    private func receiveBody(length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard error == nil, let body, body.count == length else {
                    self.connection.cancel()
                    return
                }
                self.onMessage?(body)
                self.receiveHeader()
            }
        }
    }
}
