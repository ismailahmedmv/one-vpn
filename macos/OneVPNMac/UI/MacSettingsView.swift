import AppKit
import SwiftUI

struct MacSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAdvanced = false
    @State private var copiedID = false
    private let firebaseService = FirebaseAnonymousAuthService()
    @State private var firebaseUID: String? = nil
    @State private var firebaseBusy = false
    @State private var firebaseError: String? = nil

    private var isFullMaskActive: Bool {
        settings.routingProfile == .fullMask && settings.tunnelMode == .fullTunnel
    }

    var body: some View {
        @Bindable var settings = settings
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
                        Text("A random local ID — no email or account needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(copiedID ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(settings.anonymousID, forType: .string)
                        copiedID = true
                    }
                    Button("New ID") {
                        settings.regenerateAnonymousID()
                        copiedID = false
                    }
                }
                if firebaseService.isConfigured {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Optional Cloud Session")
                                .font(.subheadline)
                            if let uid = firebaseUID {
                                Text("Connected · \(String(uid.prefix(8)))…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if firebaseUID != nil {
                            Button("Sign Out") {
                                firebaseService.signOut()
                                firebaseUID = nil
                            }
                        } else {
                            Button(firebaseBusy ? "Connecting…" : "Connect") {
                                firebaseBusy = true
                                firebaseError = nil
                                Task {
                                    do {
                                        let session = try await firebaseService.signInAnonymously()
                                        firebaseUID = session.uid
                                    } catch {
                                        firebaseError = error.localizedDescription
                                    }
                                    firebaseBusy = false
                                }
                            }
                            .disabled(firebaseBusy)
                        }
                    }
                    if let firebaseError {
                        Text(firebaseError)
                            .font(.caption)
                            .dangerText()
                    }
                }
            } header: {
                Text("Account")
            } footer: {
                Text("Free forever. No email, phone number, or browsing logs.")
            }

            Section("Appearance") {
                HStack(spacing: 12) {
                    let icon = appearanceIconSpec
                    settingsIcon(
                        systemName: icon.symbol,
                        top: icon.top,
                        bottom: icon.bottom
                    )
                    Picker("Theme", selection: $settings.theme) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section("Block Ads & Trackers") {
                iconToggle(
                    "Block ads & pop-ups",
                    systemName: "hand.raised.slash.fill",
                    top: Color(red: 1.0, green: 0.52, blue: 0.24),
                    bottom: Color(red: 0.90, green: 0.30, blue: 0.14),
                    isOn: $settings.blockAds
                )
                iconToggle(
                    "Block trackers & analytics",
                    systemName: "eye.slash.fill",
                    top: Color(red: 0.34, green: 0.72, blue: 0.96),
                    bottom: Color(red: 0.12, green: 0.45, blue: 0.85),
                    isOn: $settings.blockTrackers
                )
            }

            Section {
                iconToggle(
                    "Block internet if VPN drops",
                    systemName: "shield.slash.fill",
                    top: Color(red: 1.0, green: 0.41, blue: 0.38),
                    bottom: Color(red: 1.0, green: 0.23, blue: 0.19),
                    isOn: $settings.killSwitch
                )
                iconToggle(
                    "Touch ID Lock",
                    systemName: "touchid",
                    top: Color(red: 0.36, green: 0.89, blue: 0.49),
                    bottom: Color(red: 0.16, green: 0.71, blue: 0.30),
                    isOn: $settings.faceIDLock
                )
            } header: {
                Text("Privacy & Security")
            } footer: {
                Text("In Private mode or with a country chosen, traffic isn't blocked if the VPN drops.")
            }

            Section {
                MacDisclosureGroup(title: "Advanced settings", isExpanded: $showAdvanced) {
                    Picker("Protocol", selection: $settings.preferredProtocol) {
                        ForEach(VPNProtocol.allCases) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    advancedToggle("Help connect on restricted networks", isOn: $settings.tlsFragmentation)
                    advancedToggle("Reconnect on network change", isOn: $settings.autoHotSwap)
                    advancedToggle(
                        "Future-proof encryption",
                        subtitle: "Uses post-quantum keys on Fast routes",
                        isOn: $settings.postQuantum
                    )
                    advancedToggle(
                        "Hide traffic patterns (uses more data)",
                        subtitle: isFullMaskActive
                            ? "Always on in Private mode"
                            : "Adds padding packets to mask timing",
                        isOn: isFullMaskActive ? .constant(true) : $settings.trafficPadding
                    )
                    .disabled(isFullMaskActive)
                    advancedToggle(
                        "Multi-Hop Routing",
                        subtitle: isFullMaskActive
                            ? "Extra relay protection in Private mode"
                            : "Available in Private mode only",
                        isOn: isFullMaskActive ? $settings.multiHop : .constant(false)
                    )
                    .disabled(!isFullMaskActive)

                    Text("DNS provider")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(DNSProvider.allCases) { dnsRow(for: $0) }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Text("One VPN \(Self.version)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onAppear {
            firebaseUID = firebaseService.currentSession?.uid
        }
        .task(id: copiedID) {
            guard copiedID else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                copiedID = false
            }
        }
        .onChange(of: settings.blockAds) { vpnStore.applySettingsChange() }
        .onChange(of: settings.blockTrackers) { vpnStore.applySettingsChange() }
        .onChange(of: settings.killSwitch) { vpnStore.applySettingsChange() }
        .onChange(of: settings.preferredProtocol) { vpnStore.applySettingsChange() }
        .onChange(of: settings.tlsFragmentation) { vpnStore.applySettingsChange() }
        .onChange(of: settings.postQuantum) { vpnStore.applySettingsChange() }
        .onChange(of: settings.trafficPadding) { vpnStore.applySettingsChange() }
        .onChange(of: settings.multiHop) { vpnStore.applySettingsChange() }
        .onChange(of: settings.dnsProvider) { vpnStore.applySettingsChange() }
    }

    private var appearanceIconSpec: (symbol: String, top: Color, bottom: Color) {
        switch settings.theme {
        case .system:
            return ("circle.lefthalf.filled", Color(red: 0.15, green: 0.70, blue: 0.77), Color(red: 0.04, green: 0.48, blue: 0.52))
        case .dark:
            return ("moon.stars.fill", Color(red: 0.49, green: 0.48, blue: 1.0), Color(red: 0.29, green: 0.28, blue: 0.76))
        case .light:
            return ("sun.max.fill", Color(red: 1.0, green: 0.70, blue: 0.25), Color(red: 1.0, green: 0.58, blue: 0.0))
        }
    }

    private func dnsRow(for provider: DNSProvider) -> some View {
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
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OnePalette.teal(for: colorScheme))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settings.dnsProvider == provider ? .isSelected : [])
    }

    private func settingsIcon(systemName: String, top: Color, bottom: Color) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 28, height: 28)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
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

    private func advancedToggle(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .tint(OnePalette.accentGreen(for: colorScheme))
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["OneVPNBuildNumber"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
