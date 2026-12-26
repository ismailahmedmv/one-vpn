import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAdvanced = false
    private let firebaseService = FirebaseAnonymousAuthService()
    @State private var firebaseUID: String? = nil
    @State private var firebaseBusy = false
    @State private var firebaseError: String? = nil
    @State private var traceBusy = false
    @State private var traceResult: String? = nil
    @State private var traceError: String? = nil
    @State private var tunnelSnapshot: TunnelStatusSnapshot? = nil

    private var isFullMaskActive: Bool {
        settings.routingProfile == .fullMask && settings.tunnelMode == .fullTunnel
    }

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
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Optional Cloud Session")
                                .font(.subheadline)
                            if let uid = firebaseUID {
                                Text("Connected · \(String(uid.prefix(8)))…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if firebaseService.isConfigured {
                                Text("Anonymous Firebase Auth ready")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Local-only ID (optional Firebase config not bundled)")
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
                            .font(.caption.weight(.semibold))
                        } else if firebaseService.isConfigured {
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
                            .font(.caption.weight(.semibold))
                            .disabled(firebaseBusy)
                        }
                    }
                    if let firebaseError {
                        Text(firebaseError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text("Free forever. No email address, phone number, or browsing logs.")
                }

                Section("Appearance") {
                    HStack(spacing: 12) {
                        settingsIcon(
                            systemName: settings.theme == .system
                                ? "circle.lefthalf.filled"
                                : (settings.theme == .dark ? "moon.stars.fill" : "sun.max.fill"),
                            top: settings.theme == .system
                                ? Color(red: 0.15, green: 0.70, blue: 0.77)
                                : (settings.theme == .dark
                                    ? Color(red: 0.49, green: 0.48, blue: 1.0)
                                    : Color(red: 1.0, green: 0.70, blue: 0.25)),
                            bottom: settings.theme == .system
                                ? Color(red: 0.04, green: 0.48, blue: 0.52)
                                : (settings.theme == .dark
                                    ? Color(red: 0.29, green: 0.28, blue: 0.76)
                                    : Color(red: 1.0, green: 0.58, blue: 0.0))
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
                            let changed = settings.dnsProvider != provider
                            settings.dnsProvider = provider
                            if changed && vpnStore.isActive {
                                vpnStore.reconnectIfActive()
                            }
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
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Verify Connection")
                                if let snapshot = tunnelSnapshot {
                                    Text(tunnelSummary(for: snapshot))
                                        .font(.caption)
                                        .foregroundStyle(snapshot.state == "error" ? Color.red : Color.secondary)
                                } else {
                                    Text("Checks Cloudflare trace (warp, colo, http, kex)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button(traceBusy ? "Checking…" : "Run Check") {
                                runTraceCheck()
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(traceBusy)
                        }
                        if let traceResult {
                            Text(traceResult)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if let traceError {
                            Text(traceError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                Section {
                    iconToggle(
                        "Block Ads & Pop-up Domains",
                        systemName: "hand.raised.slash.fill",
                        top: Color(red: 1.0, green: 0.52, blue: 0.24),
                        bottom: Color(red: 0.90, green: 0.30, blue: 0.14),
                        isOn: $settings.blockAds
                    )
                    iconToggle(
                        "Block Trackers & Analytics",
                        systemName: "eye.slash.fill",
                        top: Color(red: 0.34, green: 0.72, blue: 0.96),
                        bottom: Color(red: 0.12, green: 0.45, blue: 0.85),
                        isOn: $settings.blockTrackers
                    )
                } header: {
                    Text("Ad & Tracker Blocking")
                } footer: {
                    Text("Optional DNS-level filters adapted from One Browser (compact lists for low memory). HTTPS upgrades, pop-up blocking, and link tracker stripping (utm_, fbclid) run at the browser layer in One Browser and the planned browser extension.")
                }

                Section {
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
                    Toggle(isOn: isFullMaskActive ? .constant(true) : $settings.trafficPadding) {
                        HStack(spacing: 12) {
                            settingsIcon(
                                systemName: "waveform.path",
                                top: Color(red: 0.34, green: 0.82, blue: 0.89),
                                bottom: Color(red: 0.04, green: 0.52, blue: 0.56)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Traffic Padding")
                                Text(
                                    isFullMaskActive
                                        ? "Active automatically on WARP Full Mask (~20–100%+ extra data)"
                                        : "Adds dummy packets to hide timing (~20–100%+ extra data)"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tint(OnePalette.accentGreen(for: colorScheme))
                    .disabled(isFullMaskActive)
                    iconToggle(
                        "Face ID Lock",
                        systemName: "faceid",
                        top: Color(red: 0.36, green: 0.89, blue: 0.49),
                        bottom: Color(red: 0.16, green: 0.71, blue: 0.30),
                        isOn: $settings.faceIDLock
                    )
                } header: {
                    Text("Privacy & Security")
                } footer: {
                    Text("On Tor routes, iOS relaxes includeAllNetworks (with enforceRoutes enabled) so Tor circuits can refresh. Post-Quantum Keys and Traffic Padding apply to Cloudflare WARP MASQUE routes; Tor uses multi-hop onion encryption.")
                }

                Section("Advanced") {
                    DisclosureGroup("Advanced Options", isExpanded: $showAdvanced) {
                        Toggle(isOn: isFullMaskActive ? $settings.multiHop : .constant(false)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Multi-Hop Routing")
                                Text(
                                    isFullMaskActive
                                        ? "Full Mask relay hardening & PQ padding (2-hop chains run via Desktop Core)"
                                        : "Available in Full Mask mode only"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .tint(OnePalette.accentGreen(for: colorScheme))
                        .disabled(!isFullMaskActive)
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
            .onAppear {
                firebaseUID = firebaseService.currentSession?.uid
                tunnelSnapshot = TunnelStatusStore.read()
            }
            .onChange(of: settings.blockAds) { _, _ in
                vpnStore.reconnectIfActive()
            }
            .onChange(of: settings.blockTrackers) { _, _ in
                vpnStore.reconnectIfActive()
            }
            .onChange(of: settings.killSwitch) { _, _ in
                vpnStore.reconnectIfActive()
            }
            .onChange(of: settings.postQuantum) { _, _ in
                vpnStore.reconnectIfActive()
            }
            .onChange(of: settings.trafficPadding) { _, _ in
                vpnStore.reconnectIfActive()
            }
        }
    }

    private func tunnelSummary(for snapshot: TunnelStatusSnapshot) -> String {
        if snapshot.state == "error", let lastError = snapshot.lastError, !lastError.isEmpty {
            return "Error (\(snapshot.engine)): \(lastError)"
        }
        var parts: [String] = [snapshot.state]
        if !snapshot.engine.isEmpty {
            parts.append(snapshot.engine)
        }
        if !snapshot.mode.isEmpty {
            parts.append(snapshot.mode)
        }
        if !snapshot.endpoint.isEmpty {
            parts.append(snapshot.endpoint)
        }
        return parts.joined(separator: " · ")
    }

    private func runTraceCheck() {
        traceBusy = true
        traceResult = nil
        traceError = nil
        tunnelSnapshot = TunnelStatusStore.read()
        Task {
            do {
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 10
                config.timeoutIntervalForResource = 10
                config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                let session = URLSession(configuration: config)
                let url = URL(string: "https://1.1.1.1/cdn-cgi/trace")!
                let (data, _) = try await session.data(from: url)
                let body = String(data: data, encoding: .utf8) ?? ""
                var fields: [String: String] = [:]
                for line in body.split(separator: "\n") {
                    let parts = line.split(separator: "=", maxSplits: 1)
                    if parts.count == 2 {
                        fields[String(parts[0])] = String(parts[1])
                    }
                }
                let summary = ["warp", "colo", "http", "kex"]
                    .compactMap { key in fields[key].map { "\(key)=\($0)" } }
                    .joined(separator: "  ")
                await MainActor.run {
                    traceResult = summary.isEmpty ? "No trace fields returned" : summary
                    tunnelSnapshot = TunnelStatusStore.read()
                    traceBusy = false
                }
            } catch {
                await MainActor.run {
                    traceError = error.localizedDescription
                    tunnelSnapshot = TunnelStatusStore.read()
                    traceBusy = false
                }
            }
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
