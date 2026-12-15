import SwiftUI
import UIKit

enum DeviceRole: String, CaseIterable, Identifiable {
    case automatic, controller, display

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .controller: "Controller (coach)"
        case .display: "Scoreboard (players)"
        }
    }

    /// iPads show the scoreboard and iPhones control it, unless the coach picks otherwise.
    var resolved: DeviceRole {
        guard self == .automatic else { return self }
        return UIDevice.current.userInterfaceIdiom == .pad ? .display : .controller
    }
}
