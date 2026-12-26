import SwiftUI

struct SplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAddSheet = false
    @State private var newRule = ""
    @State private var ruleError: String?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
                Section {
                    Picker("Mode", selection: $settings.splitMode) {
                        ForEach(SplitTunnelMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                Section {
                    Toggle(isOn: $settings.regionalDirectBypass) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Regional Direct")
                            Text("64 regional domains routed directly")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OnePalette.accentGreen(for: colorScheme))

                    Toggle(isOn: $settings.lanBypass) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Local Network")
                            Text("LAN, AirPlay, and local printers")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OnePalette.accentGreen(for: colorScheme))
                } header: {
                    Text("Presets")
                } footer: {
                    Text(
                        settings.splitMode == .exclude
                            ? "Selected apps, domains, and local networks bypass the VPN directly."
                            : "Only selected apps, domains, and IP ranges use the VPN tunnel."
                    )
                }

                Section {
                    if settings.splitApps.isEmpty {
                        Text(
                            settings.splitMode == .exclude
                                ? "No exceptions added. Tap Add App or Service to exclude an app or service from the VPN."
                                : "No allowed apps added. Tap Add App or Service to select what should use the VPN."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    } else {
                        ForEach(settings.splitApps) { entry in
                            HStack(spacing: 12) {
                                splitIcon(for: entry)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name)
                                    Text(entrySubtitle(for: entry))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { settings.splitApps[$0].id }
                            for id in ids {
                                settings.removeSplitApp(id: id)
                            }
                        }
                    }

                    Button {
                        showAddSheet = true
                    } label: {
                        Label("Add App or Service", systemImage: "plus.circle.fill")
                    }
                } header: {
                    HStack {
                        Text(settings.splitMode == .exclude ? "Exceptions" : "Allowed Apps")
                        Spacer()
                        Text("\(settings.splitApps.count) Added")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("iOS does not allow consumer apps to list installed apps or apply per-app bundle routing without MDM. Added entries route by domain and may affect other apps using the same services.")
                }

                Section("Domains & IP Addresses") {
                    if settings.customRules.isEmpty {
                        Text("No custom domain or CIDR rules added.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(settings.customRules, id: \.self) { rule in
                            Text(rule)
                                .font(.system(.subheadline, design: .monospaced))
                        }
                        .onDelete { offsets in
                            let rules = offsets.map { settings.customRules[$0] }
                            for rule in rules {
                                settings.removeCustomRule(rule)
                            }
                        }
                    }

                    HStack {
                        TextField("Add domain or CIDR…", text: $newRule)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onChange(of: newRule) { _, _ in ruleError = nil }
                            .onSubmit(addRule)
                        Button("Add", action: addRule)
                            .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let ruleError {
                        Text(ruleError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Split Tunneling")
            .sheet(isPresented: $showAddSheet) {
                AddSplitAppSheet()
            }
        }
    }

    @ViewBuilder
    private func splitIcon(for entry: SplitAppEntry) -> some View {
        if let pack = AppRulePacks.all.first(where: { $0.id == entry.id }) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: pack.topHex), Color(hex: pack.bottomHex)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: pack.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(OnePalette.accentGreen(for: colorScheme).opacity(0.18))
                .frame(width: 30, height: 30)
                .overlay {
                    Text(String(entry.name.prefix(1)).uppercased())
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(OnePalette.accentGreen(for: colorScheme))
                }
        }
    }

    private func entrySubtitle(for entry: SplitAppEntry) -> String {
        if entry.domains.isEmpty {
            return entry.kind == .custom ? "Custom entry" : "Service rule pack"
        }
        return "\(entry.domains.count) \(entry.domains.count == 1 ? "domain" : "domains")"
    }

    private func addRule() {
        guard RoutingRules.isValidRule(newRule) else {
            ruleError = "Enter a valid domain, IP, or CIDR (e.g. example.com or 10.0.0.0/8)."
            return
        }
        settings.addCustomRule(newRule)
        newRule = ""
        ruleError = nil
    }
}

private struct AddSplitAppSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var search = ""
    @State private var customName = ""
    @State private var customDomains = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("App or service name", text: $customName)
                    TextField("Domains or CIDRs (comma-separated)", text: $customDomains)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add Custom Entry") {
                        addCustomEntry()
                    }
                    .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Custom App or Service")
                } footer: {
                    Text("Add any app name with its domains or IP ranges. Domains are also applied to your routing rules.")
                }

                Section("Browse Service Catalog") {
                    ForEach(filteredCatalog) { pack in
                        let selected = settings.isAppSelected(pack.id)
                        Button {
                            settings.toggleApp(pack.id)
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(hex: pack.topHex), Color(hex: pack.bottomHex)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        Image(systemName: pack.symbolName)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pack.name)
                                        .foregroundStyle(.primary)
                                    Text(pack.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(selected ? OnePalette.accentGreen(for: colorScheme) : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(settings.splitMode == .exclude ? "Add Exception" : "Allow App")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Filter services")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var filteredCatalog: [AppRulePack] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return AppRulePacks.all }
        return AppRulePacks.all.filter {
            $0.name.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    private func addCustomEntry() {
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let parsedDomains = customDomains
            .components(separatedBy: CharacterSet(charactersIn: ",\n;"))
            .map { RoutingRules.normalize($0) }
            .filter { !$0.isEmpty }
        let entry = SplitAppEntry(
            id: "custom-\(UUID().uuidString.lowercased())",
            name: name,
            kind: .custom,
            domains: parsedDomains
        )
        settings.addSplitApp(entry)
        for domain in parsedDomains {
            settings.addCustomRule(domain)
        }
        customName = ""
        customDomains = ""
        dismiss()
    }
}

private extension Color {
    init(hex: UInt) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
