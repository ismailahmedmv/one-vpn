import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAdvanced = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        settingsIcon(
                            systemName: "key.horizontal.fill",
                            top: Color(red: 0.15, green: 0.70, blue: 0.77),
                            bottom: Color(red: 0.04, green: 0.48, blue: 0.52)
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Anonymous ID")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(settings.anonymousID)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        Spacer()
                        Button("New ID") {
                            settings.regenerateAnonymousID()
                        }
                        .font(.subheadline.weight(.medium))
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text("Free forever. No email address, phone number, or browsing logs.")
                }

                Section("Appearance") {
                    HStack(spacing: 12) {
                        settingsIcon(
                            systemName: settings.theme == .dark ? "moon.stars.fill" : "sun.max.fill",
                            top: settings.theme == .dark
                                ? Color(red: 0.49, green: 0.48, blue: 1.0)
                                : Color(red: 1.0, green: 0.70, blue: 0.25),
                            bottom: settings.theme == .dark
                                ? Color(red: 0.29, green: 0.28, blue: 0.76)
                                : Color(red: 1.0, green: 0.58, blue: 0.0)
                        )
                        Picker("Theme", selection: $settings.theme) {
                            ForEach(AppTheme.allCases) { theme in
                                Text(theme.displayName).tag(theme)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("DNS Protection") {
                    ForEach(DNSProvider.allCases) { provider in
                        Button {
                            settings.dnsProvider = provider
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(provider.displayName)
                                        .foregroundStyle(.primary)
                                    Text(provider.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if settings.dnsProvider == provider {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.bold))
                                        .foregroundStyle(OnePalette.teal(for: colorScheme))
                                }
                            }
                        }
                    }
                }

                Section("Connection") {
                    Picker("Protocol", selection: $settings.preferredProtocol) {
                        ForEach(VPNProtocol.allCases) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    Toggle("TLS Fragmentation", isOn: $settings.tlsFragmentation)
                        .tint(OnePalette.accentGreen(for: colorScheme))
                    Toggle("Reconnect on Network Change", isOn: $settings.autoHotSwap)
                        .tint(OnePalette.accentGreen(for: colorScheme))
                }

                Section("Privacy & Security") {
                    iconToggle(
                        "Kill Switch",
                        systemName: "shield.slash.fill",
                        top: Color(red: 1.0, green: 0.41, blue: 0.38),
                        bottom: Color(red: 1.0, green: 0.23, blue: 0.19),
                        isOn: $settings.killSwitch
                    )
                    iconToggle(
                        "Post-Quantum Keys",
                        systemName: "lock.shield.fill",
                        top: Color(red: 0.49, green: 0.48, blue: 1.0),
                        bottom: Color(red: 0.35, green: 0.34, blue: 0.84),
                        isOn: $settings.postQuantum
                    )
                    iconToggle(
                        "Traffic Padding",
                        systemName: "waveform.path",
                        top: Color(red: 0.34, green: 0.82, blue: 0.89),
                        bottom: Color(red: 0.04, green: 0.52, blue: 0.56),
                        isOn: $settings.trafficPadding
                    )
                    iconToggle(
                        "Face ID Lock",
                        systemName: "faceid",
                        top: Color(red: 0.36, green: 0.89, blue: 0.49),
                        bottom: Color(red: 0.16, green: 0.71, blue: 0.30),
                        isOn: $settings.faceIDLock
                    )
                }

                Section("Advanced") {
                    DisclosureGroup("Advanced Options", isExpanded: $showAdvanced) {
                        Toggle(isOn: $settings.multiHop) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Multi-Hop Routing")
                                Text(
                                    settings.routingProfile == .fullMask
                                        ? "Route through two independent relays"
                                        : "Available in Full Mask mode only"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .tint(OnePalette.accentGreen(for: colorScheme))
                        .disabled(settings.routingProfile != .fullMask || settings.tunnelMode != .fullTunnel)
                    }
                }

                Section {
                    HStack {
                        Spacer()
                        Text("One VPN \(Self.version) · Non-GPL Core · Zero-Server Free")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func settingsIcon(systemName: String, top: Color, bottom: Color) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 30, height: 30)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }

    private func iconToggle(
        _ title: String,
        systemName: String,
        top: Color,
        bottom: Color,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                settingsIcon(systemName: systemName, top: top, bottom: bottom)
                Text(title)
            }
        }
        .tint(OnePalette.accentGreen(for: colorScheme))
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
