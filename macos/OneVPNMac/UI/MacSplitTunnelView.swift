import SwiftUI

struct MacSplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var appSearch = ""
    @State private var newRule = ""

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Routing Mode", selection: $settings.splitMode) {
                    ForEach(SplitTunnelMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Mode")
            } footer: {
                Text(
                    settings.splitMode == .exclude
                        ? "Selected app packs, domains, and local networks bypass the VPN directly."
                        : "Only selected app packs, domains, and IP ranges use the VPN tunnel."
                )
            }

            Section("Presets") {
                Toggle(isOn: $settings.regionalDirectBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Regional Direct")
                        Text("64 regional domains routed directly in Full Mask")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OnePalette.accentGreen(for: colorScheme))

                Toggle(isOn: $settings.lanBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Network")
                        Text("LAN, AirPlay, Bonjour, and local printers")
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
            }

            Section {
                TextField("Filter application packs…", text: $appSearch)
                    .textFieldStyle(.roundedBorder)

                ForEach(filteredApps) { pack in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(macHex: pack.topHex), Color(macHex: pack.bottomHex)],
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
                    Text("Application Rule Packs")
                    Spacer()
                    Text("\(settings.selectedAppIDs.count) Selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Applies curated domain and CIDR rule packs cleanly inside the macOS packet tunnel without requiring MDM per-app profiles.")
            }

            Section("Domains & IP Addresses") {
                ForEach(settings.customRules, id: \.self) { rule in
                    HStack {
                        Text(rule)
                            .font(.system(.subheadline, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            settings.removeCustomRule(rule)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove rule")
                    }
                }

                HStack {
                    TextField("Add domain or CIDR (e.g. home-nas.local)…", text: $newRule)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addRule)
                    Button("Add", action: addRule)
                        .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Split Tunneling")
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
    init(macHex hex: UInt) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
