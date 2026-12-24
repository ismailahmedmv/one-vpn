import SwiftUI

struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: OneTab

    var body: some View {
        ZStack {
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.55), value: vpnStore.state.visualState)

            ScrollView {
                VStack(spacing: 20) {
                    // Top header + subtle status capsule
                    HStack(alignment: .center) {
                        Text("One VPN")
                            .font(.largeTitle.bold())
                        Spacer()
                        Text(topBadgeLabel)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .oneGlass(in: Capsule())
                    }
                    .padding(.top, 8)

                    // Minimal Atmospheric Route Arc Stage + Status Readout
                    VStack(spacing: 12) {
                        RouteTopologyBanner(
                            visualState: vpnStore.state.visualState,
                            isDnsOnly: vpnStore.armedMode == .dnsOnly,
                            relayLabel: vpnStore.armedMode == .dnsOnly
                                ? settings.dnsProvider.shortLabel
                                : (settings.selectedRouteId == "cf-warp-masque" ? "Edge" : "Relay"),
                            colorScheme: colorScheme
                        )
                        .frame(height: 118)

                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(statusDotColor)
                                    .frame(width: 8, height: 8)
                                Text(statusTitle)
                                    .font(.title2.weight(.semibold))
                            }
                            Text(statusSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 22)
                    .oneGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))

                    // Option B: Standby-Style Dual-Deck Liquid Glass Switch Console
                    DualDeckLiquidGlassConsole(
                        visualState: vpnStore.state.visualState,
                        armedMode: vpnStore.armedMode,
                        colorScheme: colorScheme,
                        onConnect: { vpnStore.connect() },
                        onDisconnect: { vpnStore.disconnect() },
                        onSelectMode: { vpnStore.selectArmedMode($0) }
                    )

                    // Clean Floating Route Row + Split Tunneling Row
                    VStack(spacing: 12) {
                        Button {
                            selectedTab = .servers
                        } label: {
                            HStack(spacing: 12) {
                                routeGradientIcon
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(vpnStore.activeRouteTitle)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(vpnStore.activeRouteSubtitle)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .oneGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            selectedTab = .split
                        } label: {
                            HStack {
                                Text("Split Tunneling")
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(settings.splitMode == .exclude ? "Exclude" : "Include") · \(settings.selectedAppIDs.count) apps")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .oneGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
    }

    private var topBadgeLabel: String {
        switch vpnStore.state {
        case .disconnected, .error:
            return "Standby"
        case .connecting:
            return "Connecting"
        case .connected:
            return vpnStore.armedMode.displayName
        }
    }

    private var routeGradientIcon: some View {
        let (colors, symbol): ([Color], String) = switch settings.selectedRouteId {
        case "cf-warp-masque":
            ([Color(red: 1.0, green: 0.70, blue: 0.25), Color(red: 1.0, green: 0.48, blue: 0.0)], "cloud.bolt.fill")
        case "tor-webtunnel-cn":
            ([Color(red: 0.49, green: 0.48, blue: 1.0), Color(red: 0.29, green: 0.28, blue: 0.76)], "network.badge.shield.half.filled")
        case "tor-snowflake-cn":
            ([Color(red: 0.35, green: 0.78, blue: 0.98), Color(red: 0.0, green: 0.48, blue: 1.0)], "snowflake")
        default:
            ([Color(red: 0.15, green: 0.70, blue: 0.77), Color(red: 0.04, green: 0.48, blue: 0.52)], "sparkles")
        }
        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 34, height: 34)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }

    private var statusDotColor: Color {
        switch vpnStore.state {
        case .disconnected: Color(uiColor: .tertiaryLabel)
        case .connecting: .orange
        case .connected: vpnStore.armedMode == .dnsOnly ? .orange : OnePalette.accentGreen(for: colorScheme)
        case .error: .red
        }
    }

    private var statusTitle: String {
        switch vpnStore.state {
        case .disconnected: "Standby"
        case .connecting: "Connecting…"
        case .connected: vpnStore.armedMode == .dnsOnly ? "DNS Protected" : "Protected"
        case .error: "Connection Error"
        }
    }

    private var statusSubtitle: String {
        switch vpnStore.state {
        case .disconnected:
            "Slide to engage \(vpnStore.armedMode.displayName)"
        case .connecting(_, _, let message):
            message
        case .connected(_, let routeName, let proto, let simulated):
            let base = vpnStore.armedMode == .dnsOnly
                ? routeName
                : "\(routeName) · \(proto.displayName)"
            return simulated ? "\(base) (Simulated)" : base
        case .error(let message):
            message
        }
    }
}

private extension DNSProvider {
    var shortLabel: String {
        switch self {
        case .cloudflareStandard: "1.1.1.1"
        case .cloudflareMalware: "1.1.1.2"
        case .cloudflareFamily: "1.1.1.3"
        case .quad9: "Quad9"
        case .adguard: "AdGuard"
        case .system: "DNS"
        }
    }
}

/// Architectural minimal Device -> DNS / Stealth Relay encrypted arc.
private struct RouteTopologyBanner: View {
    let visualState: ConnectionVisualState
    let isDnsOnly: Bool
    let relayLabel: String
    let colorScheme: ColorScheme

    var body: some View {
        let activeColor: Color = switch visualState {
        case .disconnected: Color(uiColor: .tertiaryLabel).opacity(0.45)
        case .connecting: .orange
        case .connected: isDnsOnly ? .orange : OnePalette.teal(for: colorScheme)
        }

        GeometryReader { geo in
            let w = geo.size.width
            let left = CGPoint(x: 42, y: 84)
            let right = CGPoint(x: w - 42, y: 84)
            let control = CGPoint(x: w / 2, y: 4)
            let mid = CGPoint(x: w / 2, y: 44)

            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 16, y: 88))
                    p.addLine(to: CGPoint(x: w - 16, y: 88))
                }
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)

                Path { p in
                    p.addEllipse(in: CGRect(x: w * 0.14, y: 20, width: w * 0.72, height: 140))
                }
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)

                Path { p in
                    p.move(to: left)
                    p.addQuadCurve(to: right, control: control)
                }
                .stroke(
                    activeColor,
                    style: StrokeStyle(
                        lineWidth: visualState == .disconnected ? 1.8 : 2.5,
                        lineCap: .round,
                        dash: visualState == .disconnected ? [] : [6, 6]
                    )
                )

                Circle()
                    .fill(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.88))
                    .frame(width: 28, height: 28)
                    .overlay {
                        Circle().stroke(activeColor.opacity(0.55), lineWidth: 1)
                    }
                    .overlay {
                        Image(systemName: visualState == .connected ? "checkmark.shield.fill" : "shield")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(visualState == .disconnected ? Color.secondary : activeColor)
                    }
                    .position(mid)

                VStack(spacing: 6) {
                    Circle()
                        .fill(Color.primary.opacity(0.72))
                        .frame(width: 10, height: 10)
                    Text("iPhone")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .position(x: left.x, y: left.y + 12)

                VStack(spacing: 6) {
                    Circle()
                        .fill(activeColor)
                        .frame(width: 10, height: 10)
                    Text(relayLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .position(x: right.x, y: right.y + 12)
            }
        }
    }
}

/// Option B: Unified Dual-Deck Liquid Glass Switch Console.
/// Top deck: tactile master slider (tap or slide to connect/disconnect).
/// Bottom deck: 3 armed mode stops (DNS Only / Full Speed / Full Mask).
private struct DualDeckLiquidGlassConsole: View {
    let visualState: ConnectionVisualState
    let armedMode: VPNStore.ArmedMode
    let colorScheme: ColorScheme
    let onConnect: () -> Void
    let onDisconnect: () -> Void
    let onSelectMode: (VPNStore.ArmedMode) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    private let trackHeight: CGFloat = 68
    private let thumbWidth: CGFloat = 78
    private let inset: CGFloat = 6

    var body: some View {
        VStack(spacing: 0) {
            // Top Deck: Master Slider
            GeometryReader { geo in
                let maxOffset = max(0, geo.size.width - thumbWidth - inset * 2)
                let restOffset: CGFloat = switch visualState {
                case .disconnected: 0
                case .connecting: maxOffset * 0.5
                case .connected: maxOffset
                }
                let currentOffset = min(max(0, restOffset + dragOffset), maxOffset)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(trackFill)
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.5)
                        }

                    HStack {
                        if visualState == .connected {
                            Text("Protected · Slide off")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(armedMode == .dnsOnly ? .orange : OnePalette.teal(for: colorScheme))
                                .padding(.leading, 22)
                            Spacer()
                        } else {
                            Spacer()
                            Text(visualState == .connecting ? "Connecting…" : "Slide to connect")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 24)
                        }
                    }
                    .allowsHitTesting(false)

                    HStack(spacing: 10) {
                        Capsule()
                            .fill(thumbFill)
                            .frame(width: thumbWidth, height: trackHeight - inset * 2)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.18), radius: 10, y: 4)
                            .overlay {
                                Capsule()
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [.white.opacity(0.75), .white.opacity(0.14)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 0.7
                                    )
                            }
                            .overlay {
                                Image(systemName: visualState == .connected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(thumbIconColor)
                            }

                        if visualState == .disconnected {
                            Image(systemName: "chevron.right.2")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .offset(x: inset + currentOffset)
                    .animation(isDragging ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: restOffset)
                }
                .contentShape(Capsule())
                .onTapGesture {
                    if visualState == .disconnected {
                        onConnect()
                    } else {
                        onDisconnect()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            isDragging = true
                            dragOffset = value.translation.width
                        }
                        .onEnded { value in
                            let finalX = min(max(0, restOffset + value.translation.width), maxOffset)
                            isDragging = false
                            dragOffset = 0
                            if finalX > maxOffset * 0.45 {
                                if visualState == .disconnected { onConnect() }
                            } else {
                                if visualState != .disconnected { onDisconnect() }
                            }
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(visualState == .connected ? "Disconnect VPN" : "Connect \(armedMode.displayName)")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("connectMasterControl")
            }
            .frame(height: trackHeight)
            .padding(16)

            Divider()
                .padding(.horizontal, 18)

            // Bottom Deck: 3 Fused Mode Selectors (DNS Only / Full Speed / Full Mask)
            HStack(spacing: 8) {
                ForEach(VPNStore.ArmedMode.allCases) { mode in
                    let isSelected = armedMode == mode
                    Button {
                        withAnimation(.snappy(duration: 0.24)) {
                            onSelectMode(mode)
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 19, weight: .semibold))
                            Text(mode.displayName)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSelected ? OnePalette.teal(for: colorScheme) : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(OnePalette.teal(for: colorScheme).opacity(colorScheme == .dark ? 0.20 : 0.13))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .strokeBorder(OnePalette.teal(for: colorScheme).opacity(0.24), lineWidth: 0.6)
                                    }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mode_\(mode.rawValue)")
                }
            }
            .padding(12)
        }
        .oneGlass(in: RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    private var trackFill: AnyShapeStyle {
        switch visualState {
        case .disconnected:
            AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.045))
        case .connecting:
            AnyShapeStyle(Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.18))
        case .connected:
            if armedMode == .dnsOnly {
                AnyShapeStyle(Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.20))
            } else {
                AnyShapeStyle(
                    LinearGradient(
                        colors: [
                            OnePalette.teal(for: colorScheme).opacity(0.24),
                            OnePalette.accentGreen(for: colorScheme).opacity(0.24)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
    }

    private var thumbFill: AnyShapeStyle {
        switch visualState {
        case .disconnected:
            AnyShapeStyle(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [.white.opacity(0.26), .white.opacity(0.12)]
                        : [.white, Color(red: 0.94, green: 0.98, blue: 0.99)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .connecting:
            AnyShapeStyle(
                LinearGradient(colors: [.orange, Color(red: 0.85, green: 0.47, blue: 0.02)], startPoint: .top, endPoint: .bottom)
            )
        case .connected:
            if armedMode == .dnsOnly {
                AnyShapeStyle(
                    LinearGradient(colors: [.orange, Color(red: 0.88, green: 0.50, blue: 0.04)], startPoint: .top, endPoint: .bottom)
                )
            } else {
                AnyShapeStyle(
                    LinearGradient(
                        colors: [OnePalette.teal(for: colorScheme), OnePalette.accentGreen(for: colorScheme)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
        }
    }

    private var thumbIconColor: Color {
        visualState == .disconnected ? OnePalette.teal(for: colorScheme) : .white
    }
}
