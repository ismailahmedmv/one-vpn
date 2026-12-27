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
    @State private var reconnectTask: Task<Void, Never>? = nil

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
                            Text("A random local ID — no email or account needed.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            settings.regenerateAnonymousID()
                        } label: {
                            Text("New ID").frame(minWidth: 44, minHeight: 44)
                        }
                        .font(.subheadline.weight(.medium))
                        .buttonStyle(.borderless)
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
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderless)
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
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderless)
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
                        "Face ID Lock",
                        systemName: "faceid",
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
                    DisclosureGroup("Advanced settings", isExpanded: $showAdvanced) {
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
                            "Extra privacy hop",
                            subtitle: isFullMaskActive
                                ? "Extra relay protection in Private mode"
                                : "Available in Private mode only",
                            isOn: isFullMaskActive ? $settings.multiHop : .constant(false)
                        )
                        .disabled(!isFullMaskActive)
                        verifyConnectionRow

                        Text("DNS provider")
                            .font(.footnote)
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
                scheduleReconnect()
            }
            .onChange(of: settings.preferredProtocol) { _, _ in
                scheduleReconnect()
            }
            .onChange(of: settings.tlsFragmentation) { _, _ in
                scheduleReconnect()
            }
            .onChange(of: settings.multiHop) { _, _ in
                scheduleReconnect()
            }
        }
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            vpnStore.reconnectIfActive()
        }
    }

    private var verifyConnectionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check my connection")
                    if let snapshot = tunnelSnapshot {
                        Text(tunnelSummary(for: snapshot))
                            .font(.caption)
                            .foregroundStyle(snapshot.state == "error" ? OnePalette.danger(for: colorScheme) : .secondary)
                    } else {
                        Text("Checks your connection status via Cloudflare")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    runTraceCheck()
                } label: {
                    Text(traceBusy ? "Checking…" : "Run Check").frame(minWidth: 44, minHeight: 44)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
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
                    .dangerText()
            }
        }
    }

    private func dnsRow(for provider: DNSProvider) -> some View {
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
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settings.dnsProvider == provider ? .isSelected : [])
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
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
