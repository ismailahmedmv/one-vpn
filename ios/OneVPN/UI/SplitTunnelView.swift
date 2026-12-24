import SwiftUI

struct SplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var appSearch = ""
    @State private var newRule = ""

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

                    Toggle(isOn: $settings.trustedWifiPause) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pause on Trusted Wi-Fi")
                            Text("Auto-pause on your home network")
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
                    ForEach(filteredApps) { pack in
                        HStack(spacing: 12) {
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
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pack.name)
                                Text(pack.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle(
                                pack.name,
                                isOn: Binding(
                                    get: { settings.isAppSelected(pack.id) },
                                    set: { _ in settings.toggleApp(pack.id) }
                                )
                            )
                            .labelsHidden()
                            .tint(OnePalette.accentGreen(for: colorScheme))
                        }
                    }
                } header: {
                    HStack {
                        Text("Applications")
                        Spacer()
                        Text("\(settings.selectedAppIDs.count) Selected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("On consumer iPhone, Apple restricts per-app bundle routing to MDM devices, so selecting an app applies its curated domain and IP rule pack. Android uses native per-app VPN routing.")
                }

                Section("Domains & IP Addresses") {
                    ForEach(settings.customRules, id: \.self) { rule in
                        Text(rule)
                            .font(.system(.subheadline, design: .monospaced))
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            settings.removeCustomRule(settings.customRules[index])
                        }
                    }

                    HStack {
                        TextField("Add domain or CIDR…", text: $newRule)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit(addRule)
                        Button("Add", action: addRule)
                            .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Split Tunneling")
            .searchable(text: $appSearch, prompt: "Search apps")
        }
    }

    private var filteredApps: [AppRulePack] {
        let q = appSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return AppRulePacks.all }
        return AppRulePacks.all.filter {
            $0.name.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    private func addRule() {
        settings.addCustomRule(newRule)
        newRule = ""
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
