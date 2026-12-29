import SwiftUI
import UniformTypeIdentifiers

struct ServersView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ServerCatalog.self) private var catalog
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: OneTab
    let onSelectStop: (VPNStore.MasterStop) -> Void

    @State private var searchText = ""
    @State private var showBridges = false
    @State private var showMyServer = false
    @State private var showingImport = false
    @State private var profileToRemove: ImportedProfile?

    var body: some View {
        let nodes = catalog.servers.filter { $0.matches(query) }
        let fastest = nodes.filter { !$0.isCountry && !$0.isBridge }
        let countries = nodes.filter(\.isCountry)
        let bridges = nodes.filter(\.isBridge)
        let profiles = matchingProfiles

        NavigationStack {
            List {
                if !fastest.isEmpty {
                    Section {
                        ForEach(fastest) { nodeRow($0) }
                    } header: {
                        Text("Fastest (automatic location)")
                    } footer: {
                        Text("Location is picked for you.")
                    }
                }

                if !countries.isEmpty {
                    Section {
                        ForEach(countries) { nodeRow($0) }
                    } header: {
                        Text("Choose a country (slower)")
                    } footer: {
                        Text("Slower; some sites may ask you to prove you're human.")
                    }
                }

                if !bridges.isEmpty {
                    Section {
                        DisclosureGroup("Trouble connecting?", isExpanded: expansion($showBridges)) {
                            ForEach(bridges) { nodeRow($0) }
                        }
                    }
                }

                if !isSearching || !profiles.isEmpty {
                    Section {
                        DisclosureGroup("My own server", isExpanded: expansion($showMyServer)) {
                            if profiles.isEmpty {
                                Button("Import a config from your VPN provider") {
                                    showingImport = true
                                }
                            } else {
                                ForEach(profiles) { profileRow($0) }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if isSearching && nodes.isEmpty && profiles.isEmpty {
                    ContentUnavailableView("No results for \"\(query)\"", systemImage: "magnifyingglass")
                }
            }
            .navigationTitle("Servers")
            .searchable(text: $searchText, prompt: "Search locations")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingImport = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Import config")
                }
            }
            .sheet(isPresented: $showingImport) {
                ImportProfileSheet { profile in
                    settings.addProfile(profile)
                    showMyServer = true
                    reconnectIfNeeded()
                }
            }
            .alert(
                "Remove server?",
                isPresented: Binding(
                    get: { profileToRemove != nil },
                    set: { if !$0 { profileToRemove = nil } }
                ),
                presenting: profileToRemove
            ) { profile in
                Button("Remove", role: .destructive) {
                    let wasSelected = settings.selectedRouteId == profile.id
                    settings.removeProfile(profile)
                    if wasSelected {
                        reconnectIfNeeded()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { profile in
                Text("Remove \"\(profile.name)\" from your saved servers?")
            }
            .onAppear {
                if catalog.route(withID: settings.selectedRouteId)?.isBridge == true {
                    showBridges = true
                }
                if !settings.customProfiles.isEmpty {
                    showMyServer = true
                }
            }
        }
    }

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !query.isEmpty }

    private var matchingProfiles: [ImportedProfile] {
        settings.customProfiles.filter { profile in
            !isSearching || [profile.name, profile.host].contains { $0.localizedStandardContains(query) }
        }
    }

    /// Search opens every group so matches are never hidden.
    private func expansion(_ isExpanded: Binding<Bool>) -> Binding<Bool> {
        isSearching ? .constant(true) : isExpanded
    }

    private func select(_ node: ServerNode) {
        settings.selectedRouteId = node.id
        if node.isCountry {
            // Picking a country means hiding your location, so it always uses Private mode.
            onSelectStop(.fullMask)
        } else {
            if !node.isBridge {
                settings.routingProfile = .fullSpeed
            }
            reconnectIfNeeded()
        }
        selectedTab = .home
    }

    private func select(_ profile: ImportedProfile) {
        settings.selectedRouteId = profile.id
        reconnectIfNeeded()
        selectedTab = .home
    }

    private func reconnectIfNeeded() {
        if settings.tunnelMode == .fullTunnel {
            vpnStore.reconnectIfActive()
        }
    }

    private func nodeRow(_ node: ServerNode) -> some View {
        Button {
            select(node)
        } label: {
            rowLabel(id: node.id, title: node.listName, subtitle: node.city) {
                if node.isCountry {
                    Text(flagEmoji(for: node.countryCode))
                        .font(.title3)
                        .frame(width: 30, height: 30)
                } else {
                    iconTile(for: node)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settings.selectedRouteId == node.id ? .isSelected : [])
    }

    private func profileRow(_ profile: ImportedProfile) -> some View {
        HStack(spacing: 4) {
            Button {
                select(profile)
            } label: {
                rowLabel(id: profile.id, title: profile.name, subtitle: "\(profile.host):\(profile.port)") {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(OnePalette.teal(for: colorScheme))
                        .frame(width: 30, height: 30)
                        .overlay {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white)
                        }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(settings.selectedRouteId == profile.id ? .isSelected : [])

            RemoveButton(name: profile.name) {
                profileToRemove = profile
            }
        }
        .swipeActions {
            Button("Remove") {
                profileToRemove = profile
            }
            .tint(.red)
        }
    }

    private func rowLabel(
        id: String,
        title: String,
        subtitle: String,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            icon()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if settings.selectedRouteId == id {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(OnePalette.teal(for: colorScheme))
                    .accessibilityHidden(true)
            }
        }
    }

    private func flagEmoji(for countryCode: String) -> String {
        let base: UInt32 = 127397
        let scalars = countryCode.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }
        return scalars.count == 2 ? String(String.UnicodeScalarView(scalars)) : "🌐"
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

private struct ImportProfileSheet: View {
    let onImport: (ImportedProfile) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var showPasteBox = false
    @State private var errorMessage: String?
    @State private var showingFileImporter = false
    @State private var showingQRScanner = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showingQRScanner = true
                    } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                    }
                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("Choose File", systemImage: "doc.badge.plus")
                    }
                } footer: {
                    Text("Import a config from your VPN provider.")
                }

                Section {
                    Button(showPasteBox ? "Hide pasted text" : "Paste text instead") {
                        withAnimation { showPasteBox.toggle() }
                    }
                    if showPasteBox {
                        TextEditor(text: $input)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 140)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityLabel("Server config")
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .dangerText()
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Import server config")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if showPasteBox {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { importProfile(from: input) }
                            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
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
                        showPasteBox = true
                        errorMessage = nil
                    } catch {
                        errorMessage = "Could not read file: \(error.localizedDescription)"
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .sheet(isPresented: $showingQRScanner) {
                QRScannerSheet { scanned in
                    showingQRScanner = false
                    importProfile(from: scanned)
                }
            }
        }
    }

    /// Text that can't be read stays in the paste box so it can be fixed.
    private func importProfile(from text: String) {
        do {
            onImport(try ProtocolParser.parse(text))
            dismiss()
        } catch {
            input = text
            showPasteBox = true
            errorMessage = error.localizedDescription
        }
    }
}
