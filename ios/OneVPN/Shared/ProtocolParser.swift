import Foundation

enum ProfileParseError: LocalizedError, Equatable {
    case empty
    case unsupportedFormat
    case invalidURL
    case missingField(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            "Paste a configuration before importing."
        case .unsupportedFormat:
            "Supported formats: .ovpn, WireGuard (.conf / INI), vless://, hysteria2://, or hy2://."
        case .invalidURL:
            "The link could not be parsed."
        case .missingField(let field):
            "Missing required field: \(field)."
        }
    }
}

/// Validates and parses optional user-supplied `vless://`, `hysteria2://`,
/// `hy2://`, and WireGuard INI profiles.
enum ProtocolParser {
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
        if lower.contains("client") && lower.contains("remote ") {
            return try parseOpenVPN(trimmed)
        }
        throw ProfileParseError.unsupportedFormat
    }

    private static func parseVLESS(_ raw: String) throws -> ImportedProfile {
        guard let components = URLComponents(string: raw),
              let host = components.host, !host.isEmpty else {
            throw ProfileParseError.invalidURL
        }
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
        guard let components = URLComponents(string: raw),
              let host = components.host, !host.isEmpty else {
            throw ProfileParseError.invalidURL
        }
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
        if let colon = endpoint.lastIndex(of: ":") {
            host = String(endpoint[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            port = Int(endpoint[endpoint.index(after: colon)...]) ?? 51820
        } else {
            host = endpoint
            port = 51820
        }
        guard !host.isEmpty, (1...65535).contains(port) else {
            throw ProfileParseError.missingField("valid Endpoint")
        }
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
            if parts.count >= 2 && parts[0].lowercased() == "remote" {
                host = String(parts[1])
                if parts.count >= 3, let parsedPort = Int(parts[2]), (1...65535).contains(parsedPort) {
                    port = parsedPort
                }
                break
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

    private static func decodedFragment(_ fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        let decoded = fragment.removingPercentEncoding ?? fragment
        return decoded
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
