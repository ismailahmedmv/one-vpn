#if canImport(ActivityKit)
import ActivityKit
import Foundation

struct OneVPNActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var modeLabel: String
        var routeName: String
        var statusText: String
        var isConnected: Bool
        var isDnsOnly: Bool
        var isFullSpeed: Bool
        var startedAt: Date?
    }

    var appName: String
}
#endif
