import AuthenticationServices
import Combine
import SwiftUI

/// Sign in to SCOPED Cloud, where games are tracked.
/// Needs the "Sign in with Apple" capability on the app target.
@MainActor
final class AccountManager: ObservableObject {
    @Published private(set) var userName: String?
    @Published private(set) var plan: String?
    @Published private(set) var minutesUsed: Int?
    @Published private(set) var minutesAllowed: Int?
    @Published var error: String?
    @Published private(set) var working = false
    /// nil = not checked yet; true = a SCOPED Cloud server answered at the cloud address.
    @Published private(set) var cloudReachable: Bool?
    @Published private(set) var cloudStatus = ""

    let settings: AppSettings
    let client: ServerClient

    init(settings: AppSettings, client: ServerClient) {
        self.settings = settings
        self.client = client
    }

    var signedIn: Bool { !settings.cloudToken.isEmpty }

    func configure(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = [.fullName, .email]
    }

    func handle(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { error = e.localizedDescription }
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                error = "Apple didn't return a sign-in token. Try again."
                return
            }
            let name = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
            working = true
            defer { working = false }
            do {
                let reply = try await client.signInWithApple(identityToken: token, name: name)
                settings.cloudToken = reply.token
                userName = reply.user.name ?? reply.user.email ?? "Signed in"
                plan = reply.user.plan
                await refresh()
            } catch {
                self.error = "Sign-in failed. " + Self.plain(error)
            }
        }
    }

    /// Checks SCOPED Cloud is answering.
    func checkCloud() async {
        cloudStatus = "Checking…"
        do {
            _ = try await client.health()
            cloudReachable = true
            cloudStatus = "Connected to SCOPED Cloud."
        } catch {
            cloudReachable = false
            cloudStatus = Self.plain(error)
        }
    }

    /// Turns network errors into what to do next (no server words).
    nonisolated static func plain(_ error: Error) -> String {
        let down = "SCOPED Cloud isn't answering right now. Games you record are saved on this device and send when it's back. Try again in a few minutes."
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet: return "This device is offline. Connect to the internet and try again."
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost, .timedOut,
                 .secureConnectionFailed, .serverCertificateUntrusted: return down
            default: break
            }
        }
        if case ServerError.badStatus(let code, let msg)? = error as? ServerError {
            switch code {
            case 401: return "Your sign-in has expired. Sign in again in Settings."
            case 402: return detail(msg) ?? "You've used this month's tracking time. It resets on the 1st."
            case 502, 503, 504, 530: return down
            default: return "Something went wrong on SCOPED Cloud (\(code)). Try again in a minute."
            }
        }
        if case ServerError.noServer? = error as? ServerError {
            return "Sign in with Apple in Settings to use SCOPED Cloud."
        }
        return error.localizedDescription
    }

    /// The server's own message ({"detail": "..."}), when it sent one.
    nonisolated private static func detail(_ body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["detail"] as? String
    }

    func refresh() async {
        guard signedIn else { return }
        do {
            let me = try await client.me()
            userName = me.user.name ?? me.user.email ?? "Signed in"
            plan = me.plan
            settings.maxTierName = me.max_tier
            minutesUsed = me.seconds_used_this_month.map { Int($0 / 60) }
            minutesAllowed = me.seconds_allowed_per_month.map { Int($0 / 60) }
        } catch {
            if case ServerError.badStatus(401, _)? = error as? ServerError { signOut() }
        }
    }

    func signOut() {
        settings.cloudToken = ""
        userName = nil
        plan = nil
        settings.maxTierName = "max"
    }

    /// App Store rule: accounts must be deletable from inside the app.
    func deleteAccount() async {
        working = true
        defer { working = false }
        do {
            try await client.deleteAccount()
            signOut()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The account part of the tracking settings.
struct AccountSection: View {
    @ObservedObject var account: AccountManager
    @EnvironmentObject var settings: AppSettings
    @State private var confirmDelete = false

    var body: some View {
        Section {
            if account.signedIn {
                LabeledContent("Signed in", value: account.userName ?? "…")
                if let used = account.minutesUsed {
                    LabeledContent("Tracked this month",
                                   value: account.minutesAllowed.map { "\(used) of \($0) min" } ?? "\(used) min")
                }
                Button("Sign out") { account.signOut() }
                Button("Delete account", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete your account and every game stored on SCOPED Cloud?",
                                        isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete everything", role: .destructive) { Task { await account.deleteAccount() } }
                    }
            } else {
                // Only say something when SCOPED Cloud can't be reached.
                if account.cloudReachable == false {
                    HStack {
                        Text(account.cloudStatus).font(SD.body(13)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Try again") { Task { await account.checkCloud() } }
                    }
                }
                SignInWithAppleButton(.signIn) { account.configure($0) } onCompletion: { r in
                    Task { await account.handle(r) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 44)
                .disabled(account.working)
                if account.working { ProgressView() }
            }
            if let e = account.error { Text(e).font(SD.body(13)).foregroundStyle(Theme.amber) }
        } header: { Text("SCOPED Cloud") } footer: {
            Text(account.signedIn
                 ? "Your games are tracked on SCOPED Cloud and show up on every device you sign in on. It's free, up to 20 hours of games a month."
                 : "Sign in with Apple to track games on SCOPED Cloud. It's free.")
        }
        .task {
            await account.refresh()
            if !account.signedIn { await account.checkCloud() }
        }
    }
}

/// Links to the privacy policy, terms and support pages (served by SCOPED Cloud).
struct LegalSection: View {
    var body: some View {
        Section("About") {
            if let url = URL(string: AppSettings.cloudAddress + "/privacy") {
                Link("Privacy policy", destination: url)
            }
            if let url = URL(string: AppSettings.cloudAddress + "/terms") {
                Link("Terms of use", destination: url)
            }
            if let url = URL(string: AppSettings.cloudAddress + "/support") {
                Link("Help and support", destination: url)
            }
        }
    }
}
