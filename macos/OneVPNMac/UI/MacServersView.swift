import SwiftUI
import UniformTypeIdentifiers

struct MacServersView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ServerCatalog.self) private var catalog
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: MacSection?

    @State private var searchText = ""
    @State private var showingImport = false

    var body: some View {
        List {
            Section {
                ForEach(filteredFreeServers) { node in
                    Button {
                        settings.selectedRouteId = node.id
                        if vpnStore.isActive && settings.tunnelMode == .fullTunnel {
                            vpnStore.reconnectIfActive()
                        }
                        selection = .home
                    } label: {
                        HStack(spacing: 12) {
                            iconTile(for: node)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(node.city)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if settings.selectedRouteId == node.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(OnePalette.teal(for: colorScheme))
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Zero-Server Free Routes (Fastest)")
            } footer: {
                Text("No paid server required. Automatic uses Cloudflare WARP MASQUE (anycast nearest edge) or Tor bridges on restricted networks.")
            }

            if !filteredTorExitCountries.isEmpty {
                Section {
                    ForEach(filteredTorExitCountries) { node in
                        Button {
                            settings.selectedRouteId = node.id
                            if vpnStore.isActive && settings.tunnelMode == .fullTunnel {
                                vpnStore.reconnectIfActive()
                            }
                            selection = .home
                        } label: {
                            HStack(spacing: 12) {
                                Text(flagEmoji(for: node.countryCode))
                                    .font(.title3)
                                    .frame(width: 30, height: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(node.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(node.city)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if settings.selectedRouteId == node.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(OnePalette.teal(for: colorScheme))
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Free Exit Countries (Tor)")
                } footer: {
                    Text("Free country routing via embedded Arti Tor exit relays (slower speeds and more CAPTCHAs than Cloudflare WARP).")
                }
            }

            Section("My Profiles") {
                if filteredCustomProfiles.isEmpty {
                    HStack {
                        Text("Import .ovpn, WireGuard (.conf), vless://, hysteria2://, or hy2:// profiles.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Import…") {
                            showingImport = true
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(filteredCustomProfiles) { profile in
                        HStack(spacing: 12) {
                            Button {
                                settings.selectedRouteId = profile.id
                                selection = .home
                            } label: {
                                HStack(spacing: 12) {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(OnePalette.teal(for: colorScheme))
                                        .frame(width: 30, height: 30)
                                        .overlay {
                                            Image(systemName: "lock.shield.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(.white)
                                        }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("\(profile.vpnProtocol.displayName) · \(profile.host):\(profile.port)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if settings.selectedRouteId == profile.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(OnePalette.teal(for: colorScheme))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                settings.removeProfile(profile)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove profile")
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("Servers")
        .searchable(text: $searchText, prompt: "Search routes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingImport = true
                } label: {
                    Label("Import Profile", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingImport) {
            MacImportProfileSheet()
        }
    }

    private var filteredFreeServers: [ServerNode] {
        let base = catalog.servers.filter { !$0.id.hasPrefix("tor-exit-") }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.lowercased().contains(q) || $0.city.lowercased().contains(q)
        }
    }

    private var filteredTorExitCountries: [ServerNode] {
        let base = catalog.servers.filter { $0.id.hasPrefix("tor-exit-") }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.lowercased().contains(q) || $0.countryCode.lowercased().contains(q) || $0.city.lowercased().contains(q)
        }
    }

    private func flagEmoji(for countryCode: String) -> String {
        let base: UInt32 = 127397
        let scalars = countryCode.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }
        return scalars.count == 2 ? String(String.UnicodeScalarView(scalars)) : "🌐"
    }

    private var filteredCustomProfiles: [ImportedProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return settings.customProfiles }
        return settings.customProfiles.filter {
            $0.name.lowercased().contains(q) || $0.host.lowercased().contains(q)
        }
    }

    private func iconTile(for node: ServerNode) -> some View {
        let colors: [Color]
        let symbol: String
        switch node.id {
        case "hybrid-warp-tor":
            colors = [Color(red: 0.15, green: 0.70, blue: 0.77), Color(red: 0.49, green: 0.48, blue: 1.0)]
            symbol = "point.3.connected.trianglepath.dotted"
        case "cf-warp-masque":
            colors = [Color(red: 1.0, green: 0.70, blue: 0.25), Color(red: 1.0, green: 0.48, blue: 0.0)]
            symbol = "cloud.bolt.fill"
        case "tor-webtunnel-cn":
            colors = [Color(red: 0.49, green: 0.48, blue: 1.0), Color(red: 0.29, green: 0.28, blue: 0.76)]
            symbol = "network.badge.shield.half.filled"
        case "tor-snowflake-cn":
            colors = [Color(red: 0.35, green: 0.78, blue: 0.98), Color(red: 0.0, green: 0.48, blue: 1.0)]
            symbol = "snowflake"
        default:
            colors = [Color(red: 0.15, green: 0.70, blue: 0.77), Color(red: 0.04, green: 0.48, blue: 0.52)]
            symbol = "sparkles"
        }
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 30, height: 30)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

private struct MacImportProfileSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var errorMessage: String?
    @State private var showingFileImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Import VPN Profile")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    showingFileImporter = true
                } label: {
                    Label("Choose .ovpn / .conf File…", systemImage: "doc.badge.plus")
                }
            }

            Text("Paste an OpenVPN (.ovpn), WireGuard (.conf / INI), vless://, hysteria2://, or hy2:// configuration.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $input)
                .font(.system(.footnote, design: .monospaced))
                .frame(minHeight: 220)
                .padding(6)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.footnote)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add Profile") {
                    do {
                        let profile = try ProtocolParser.parse(input)
                        settings.addProfile(profile)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 500, minHeight: 380)
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [
                UTType(filenameExtension: "ovpn") ?? .plainText,
                UTType(filenameExtension: "conf") ?? .plainText,
                .plainText
            ]
        ) { result in
            switch result {
            case .success(let url):
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                do {
                    input = try String(contentsOf: url, encoding: .utf8)
                    errorMessage = nil
                } catch {
                    errorMessage = "Could not read file: \(error.localizedDescription)"
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }
}
