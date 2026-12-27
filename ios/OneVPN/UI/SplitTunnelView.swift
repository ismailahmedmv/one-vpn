import SwiftUI

struct SplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAddSheet = false
    @State private var showAdvanced = false
    @State private var newRule = ""
    @State private var ruleError: String?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
                Section {
                    Picker("Mode", selection: $settings.splitMode) {
                        Text("Except…").tag(SplitTunnelMode.exclude)
                        Text("Only these").tag(SplitTunnelMode.include)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .onChange(of: settings.splitMode) { _, mode in
                        if mode == .include && settings.splitApps.isEmpty {
                            showAddSheet = true
                        }
                    }
                } footer: {
                    Text(
                        settings.splitMode == .exclude
                            ? "Protect all apps except the ones you choose below."
                            : "Protect only the apps you choose below."
                    )
                }

                Section("Presets") {
                    Toggle(isOn: $settings.regionalDirectBypass) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Local sites skip the VPN")
                            Text("Faster banking and streaming at home")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OnePalette.accentGreen(for: colorScheme))

                    Toggle(isOn: $settings.lanBypass) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Allow local devices")
                            Text("Printers, casting, and smart-home devices")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OnePalette.accentGreen(for: colorScheme))
                }

                Section {
                    if settings.splitApps.isEmpty {
                        Text(
                            settings.splitMode == .exclude
                                ? "All apps are protected. Tap Add App or Service to let one skip the VPN."
                                : "Tap Add App or Service to choose what should use the VPN."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    } else {
                        ForEach(settings.splitApps) { entry in
                            HStack(spacing: 12) {
                                splitIcon(for: entry)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name)
                                    Text(entrySubtitle(for: entry))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                RemoveButton(name: entry.name) {
                                    settings.removeSplitApp(id: entry.id)
                                }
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
                    Text(settings.splitMode == .exclude ? "Exceptions" : "Protected apps")
                } footer: {
                    Text("iOS doesn't let a VPN app treat single apps differently. Your choices are saved, but all apps still use the VPN for now.")
                }

                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        Text("Websites & IP addresses")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        ForEach(settings.customRules, id: \.self) { rule in
                            HStack {
                                Text(rule)
                                    .font(.system(.subheadline, design: .monospaced))
                                Spacer()
                                RemoveButton(name: rule) {
                                    settings.removeCustomRule(rule)
                                }
                            }
                        }
                        .onDelete { offsets in
                            let rules = offsets.map { settings.customRules[$0] }
                            for rule in rules {
                                settings.removeCustomRule(rule)
                            }
                        }

                        HStack {
                            TextField("Website or address, e.g. example.com", text: $newRule)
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
                                .dangerText()
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Apps & exceptions")
            .sheet(isPresented: $showAddSheet) {
                AddSplitAppSheet()
            }
            .onAppear {
                if !settings.customRules.isEmpty {
                    showAdvanced = true
                }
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
            ruleError = "Enter a valid website or IP address, e.g. example.com."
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
                    TextField("Websites or addresses, separated by commas", text: $customDomains)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add Custom Entry") {
                        addCustomEntry()
                    }
                    .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Custom App or Service")
                } footer: {
                    Text("Its websites are also added to your list under Advanced.")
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
                                    .accessibilityHidden(true)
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
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(settings.splitMode == .exclude ? "Skip VPN for app" : "Protect app")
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
            .filter { !$0.isEmpty && RoutingRules.isValidRule($0) }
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
