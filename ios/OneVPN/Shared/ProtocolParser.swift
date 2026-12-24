import Foundation

enum ProfileParseError: LocalizedError, Equatable {
    case empty
    case unsupportedFormat
    case invalidURL
    case missingField(String)
    case unsafeConfig(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "Paste a configuration before importing."
        case .unsupportedFormat:
            return "Supported formats: .ovpn, WireGuard (.conf / INI), vless://, hysteria2://, or hy2://."
        case .invalidURL:
            return "The link could not be parsed."
        case .missingField(let field):
            return "Missing required field: \(field)."
        case .unsafeConfig(let reason):
            return "Rejected unsafe configuration: \(reason)."
        }
    }
}

/// Validates and parses optional user-supplied `vless://`, `hysteria2://`,
/// `hy2://`, WireGuard INI, and OpenVPN `.ovpn` profiles.
enum ProtocolParser {
    private static let forbiddenOpenVPNDirectives: Set<String> = [
        "script-security",
        "up",
        "down",
        "route-up",
        "route-pre-down",
        "ipchange",
        "client-connect",
        "client-disconnect",
        "tls-verify",
        "auth-user-pass-verify",
        "learn-address",
        "plugin",
        "management"
    ]

    private static let forbiddenWireGuardKeys: Set<String> = [
        "preup",
        "postup",
        "predown",
        "postdown"
    ]

    static func parse(_ rawInput: String) throws -> ImportedProfile {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProfileParseError.empty }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("vless://") {
            return try parseVLESS(trimmed)
        }
        if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") {
            return try parseHysteria2(trimmed)
        }
        if trimmed.contains("[Interface]") && trimmed.contains("[Peer]") {
            return try parseWireGuard(trimmed)
        }
        if lower.contains("client") && (lower.contains("remote ") || lower.contains("remote\t")) {
            return try parseOpenVPN(trimmed)
        }
        throw ProfileParseError.unsupportedFormat
    }

    private static func parseVLESS(_ raw: String) throws -> ImportedProfile {
        guard !containsControlCharacters(raw),
              let components = URLComponents(string: raw),
              let host = components.host, !host.isEmpty else {
            throw ProfileParseError.invalidURL
        }
        try validateRemoteHost(host)
        guard let uuid = components.user, !uuid.isEmpty else {
            throw ProfileParseError.missingField("UUID")
        }
        let port = components.port ?? 443
        guard (1...65535).contains(port) else {
            throw ProfileParseError.missingField("valid port")
        }
        let items = Dictionary(
            (components.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { _, latest in latest }
        )
        let security = items["security"]?.lowercased() ?? ""
        let transport = items["type"]?.lowercased() ?? "tcp"
        let isReality = security == "reality"
        if isReality && ((items["pbk"] ?? "").isEmpty || (items["sni"] ?? "").isEmpty) {
            throw ProfileParseError.missingField("pbk and sni for Reality")
        }
        let isCDN = transport == "xhttp" || transport == "ws"
        let proto: VPNProtocol = isCDN ? .vlessXhttpCdn : .vlessReality
        let stealthCapable = isReality || isCDN
        let name = decodedFragment(components.fragment) ?? "VLESS · \(host)"
        return ImportedProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: name,
            host: host,
            port: port,
            vpnProtocol: proto,
            isFullMaskCapable: stealthCapable,
            rawConfig: raw
        )
    }

    private static func parseHysteria2(_ raw: String) throws -> ImportedProfile {
        guard !containsControlCharacters(raw),
              let components = URLComponents(string: raw),
              let host = components.host, !host.isEmpty else {
            throw ProfileParseError.invalidURL
        }
        try validateRemoteHost(host)
        let port = components.port ?? 443
        guard (1...65535).contains(port) else {
            throw ProfileParseError.missingField("valid port")
        }
        let name = decodedFragment(components.fragment) ?? "Hysteria 2 · \(host)"
        return ImportedProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: name,
            host: host,
            port: port,
            vpnProtocol: .hysteria2,
            isFullMaskCapable: true,
            rawConfig: raw
        )
    }

    private static func parseWireGuard(_ raw: String) throws -> ImportedProfile {
        var values: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean.isEmpty || clean.hasPrefix("#") || clean.hasPrefix("[") { continue }
            let parts = clean.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                if forbiddenWireGuardKeys.contains(key) {
                    throw ProfileParseError.unsafeConfig("WireGuard hook '\(key)' is disallowed")
                }
                values[key] = value
            }
        }
        guard !(values["privatekey"] ?? "").isEmpty else {
            throw ProfileParseError.missingField("PrivateKey")
        }
        guard !(values["publickey"] ?? "").isEmpty else {
            throw ProfileParseError.missingField("PublicKey")
        }
        guard let endpoint = values["endpoint"], !endpoint.isEmpty else {
            throw ProfileParseError.missingField("Endpoint")
        }

        let host: String
        let port: Int
        if endpoint.hasPrefix("[") {
            guard let closingBracket = endpoint.firstIndex(of: "]") else {
                throw ProfileParseError.missingField("valid Endpoint")
            }
            host = String(endpoint[endpoint.index(after: endpoint.startIndex)..<closingBracket])
            let remainder = endpoint[endpoint.index(after: closingBracket)...]
            if remainder.isEmpty {
                port = 51820
            } else if remainder.hasPrefix(":") {
                let portText = String(remainder.dropFirst())
                guard let parsed = Int(portText), (1...65535).contains(parsed) else {
                    throw ProfileParseError.missingField("valid port")
                }
                port = parsed
            } else {
                throw ProfileParseError.missingField("valid Endpoint")
            }
        } else if let colon = endpoint.firstIndex(of: ":") {
            guard endpoint.lastIndex(of: ":") == colon else {
                throw ProfileParseError.missingField("valid Endpoint")
            }
            host = String(endpoint[..<colon])
            let portText = String(endpoint[endpoint.index(after: colon)...])
            guard let parsed = Int(portText), (1...65535).contains(parsed) else {
                throw ProfileParseError.missingField("valid port")
            }
            port = parsed
        } else {
            host = endpoint
            port = 51820
        }

        try validateRemoteHost(host)
        return ImportedProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: "WireGuard · \(host)",
            host: host,
            port: port,
            vpnProtocol: .wireGuard,
            isFullMaskCapable: false,
            rawConfig: raw
        )
    }

    private static func parseOpenVPN(_ raw: String) throws -> ImportedProfile {
        var host = ""
        var port = 1194
        for line in raw.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean.isEmpty || clean.hasPrefix("#") || clean.hasPrefix(";") { continue }
            let parts = clean.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { continue }
            let directive = first.lowercased()
            if forbiddenOpenVPNDirectives.contains(directive) {
                throw ProfileParseError.unsafeConfig("OpenVPN directive '\(directive)' is disallowed")
            }
            if directive == "remote" {
                guard parts.count >= 2 else {
                    throw ProfileParseError.missingField("remote host")
                }
                let candidateHost = String(parts[1])
                try validateRemoteHost(candidateHost)
                var candidatePort = 1194
                if parts.count >= 3 {
                    guard let parsedPort = Int(parts[2]), (1...65535).contains(parsedPort) else {
                        throw ProfileParseError.missingField("valid port")
                    }
                    candidatePort = parsedPort
                }
                if host.isEmpty {
                    host = candidateHost
                    port = candidatePort
                }
            }
        }
        guard !host.isEmpty else {
            throw ProfileParseError.missingField("remote host")
        }
        return ImportedProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: "OpenVPN · \(host)",
            host: host,
            port: port,
            vpnProtocol: .openVPN,
            isFullMaskCapable: false,
            rawConfig: raw
        )
    }

    private static func containsControlCharacters(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return true
            }
        }
        return false
    }

    private static func containsControlOrWhitespace(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return true
            }
        }
        return false
    }

    private static func validateRemoteHost(_ rawHost: String) throws {
        guard !rawHost.isEmpty, !containsControlOrWhitespace(rawHost) else {
            throw ProfileParseError.unsafeConfig("invalid host")
        }
        let forbiddenChars = CharacterSet(charactersIn: "/\\;|$`\"'")
        if rawHost.rangeOfCharacter(from: forbiddenChars) != nil {
            throw ProfileParseError.unsafeConfig("invalid characters in host")
        }

        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        guard !host.isEmpty else {
            throw ProfileParseError.unsafeConfig("invalid host")
        }

        if host == "localhost" || host.hasSuffix(".localhost") {
            throw ProfileParseError.unsafeConfig("loopback host is not allowed")
        }
        if host == "::" || host == "::1" || host == "0:0:0:0:0:0:0:0" || host == "0:0:0:0:0:0:0:1" {
            throw ProfileParseError.unsafeConfig("loopback or unspecified IPv6 host is not allowed")
        }
        if host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb") {
            if host.contains(":") {
                throw ProfileParseError.unsafeConfig("link-local IPv6 host is not allowed")
            }
        }
        if host.hasPrefix("::ffff:") {
            let mapped = String(host.dropFirst(7))
            if isDisallowedIPv4(mapped) {
                throw ProfileParseError.unsafeConfig("loopback, unspecified, or link-local host is not allowed")
            }
        }
        if isDisallowedIPv4(host) {
            throw ProfileParseError.unsafeConfig("loopback, unspecified, or link-local host is not allowed")
        }
    }

    private static func isDisallowedIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        let a = octets[0], b = octets[1]
        return a == 0 || a == 127 || (a == 169 && b == 254)
    }

    private static func decodedFragment(_ fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        let decoded = fragment.removingPercentEncoding ?? fragment
        return decoded
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
