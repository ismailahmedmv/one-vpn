import Foundation

/// A user-added split tunneling entry shared across iOS and macOS.
/// Stored with zero prefilled defaults under the `excludedSplitApps` and
/// `includedSplitApps` preference keys.
struct SplitAppEntry: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case macApp
        case catalog
        case custom
    }

    let id: String
    var name: String
    var kind: Kind
    var path: String?
    var domains: [String]

    init(
        id: String,
        name: String,
        kind: Kind,
        path: String? = nil,
        domains: [String] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.path = path
        self.domains = domains
    }
}
