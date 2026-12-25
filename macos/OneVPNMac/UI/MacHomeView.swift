import SwiftUI

struct MacHomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: MacSection?

    var body: some View {
        ZStack {
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.5), value: vpnStore.state.visualState)

            ScrollView {
                VStack(spacing: 22) {
                    // Top Header + Live Mode Capsule
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("One VPN")
                                .font(.largeTitle.bold())
                            Text("Zero-server private routing for macOS")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(stopAccentColor(for: vpnStore.currentStop, colorScheme: colorScheme))
                                .frame(width: 8, height: 8)
                            Text(vpnStore.currentStop.displayName)
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .oneGlass(in: Capsule())
                    }

                    // Atmospheric Route Arc Stage + Calm Status Readout
                    VStack(spacing: 14) {
                        MacRouteTopologyBanner(
                            stop: vpnStore.currentStop,
                            visualState: vpnStore.state.visualState,
                            relayLabel: vpnStore.currentStop == .dnsOnly
                                ? settings.dnsProvider.shortLabel
                                : (settings.selectedRouteId == "cf-warp-masque" ? "Edge" : "Relay"),
                            colorScheme: colorScheme
                        )
                        .frame(height: 124)

                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(stopAccentColor(for: vpnStore.currentStop, colorScheme: colorScheme))
                                    .frame(width: 8, height: 8)
                                Text(vpnStore.statusTitle)
                                    .font(.title2.weight(.semibold))
                            }
                            Text(vpnStore.statusSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 24)
                    .oneGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))

                    // Signature 4-Detent Liquid Glass Master Switch
                    VStack(spacing: 10) {
                        FourStateMacGlassSwitch(
                            currentStop: vpnStore.currentStop,
                            colorScheme: colorScheme,
                            compact: false,
                            onSelect: { stop in
                                vpnStore.selectMasterStop(stop)
                            }
                        )
                        Text(vpnStore.stopHintText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    // Active Route + Split Tunneling Floating Cards
                    HStack(spacing: 14) {
                        Button {
                            selection = .servers
                        } label: {
                            HStack(spacing: 12) {
                                routeGradientIcon
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Route")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(vpnStore.activeRouteTitle)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(vpnStore.activeRouteSubtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .oneGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            selection = .split
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.25, green: 0.78, blue: 0.88), OnePalette.teal(for: colorScheme)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 36, height: 36)
                                    .overlay {
                                        Image(systemName: "arrow.triangle.branch")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Split Tunneling")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("\(settings.splitMode.displayName) · \(settings.splitApps.count) \(settings.splitApps.count == 1 ? "app" : "apps")")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(splitPresetSummary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .oneGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    // Active Protections Status Bar
                    HStack(spacing: 10) {
                        protectionPill(
                            label: "DNS: \(settings.dnsProvider.shortLabel)",
                            symbol: "lock.icloud.fill",
                            active: settings.dnsProvider != .system
                        )
                        protectionPill(
                            label: vpnStore.isFullMaskActive
                                ? "Padding: Auto"
                                : (settings.trafficPadding ? "Padding: On" : "Padding: Off"),
                            symbol: "waveform.path",
                            active: vpnStore.effectiveTrafficPadding
                        )
                        if vpnStore.effectiveMultiHop {
                            protectionPill(
                                label: "Multi-Hop",
                                symbol: "point.3.connected.trianglepath.dotted",
                                active: true
                            )
                        }
                        if settings.blockAds || settings.blockTrackers {
                            protectionPill(
                                label: "DNS Filter",
                                symbol: "hand.raised.slash.fill",
                                active: true
                            )
                        }
                        Spacer()
                        Button("Settings…") {
                            selection = .settings
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    .padding(.horizontal, 4)
                }
                .padding(26)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var splitPresetSummary: String {
        switch (settings.regionalDirectBypass, settings.lanBypass) {
        case (true, true): return "Regional Direct + LAN bypass"
        case (true, false): return "Regional Direct active"
        case (false, true): return "LAN bypass active"
        case (false, false): return "Custom rules only"
        }
    }

    private func protectionPill(label: String, symbol: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(active ? OnePalette.teal(for: colorScheme) : .secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .oneGlass(in: Capsule())
    }

    private var routeGradientIcon: some View {
        let colors: [Color]
        let symbol: String
        switch settings.selectedRouteId {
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
        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 36, height: 36)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

/// Architectural minimal Mac -> Shield -> DNS / Relay encrypted arc.
private struct MacRouteTopologyBanner: View {
    let stop: VPNStore.MasterStop
    let visualState: ConnectionVisualState
    let relayLabel: String
    let colorScheme: ColorScheme

    var body: some View {
        let activeColor: Color = {
            switch stop {
            case .off: return OnePalette.tertiaryLabel.opacity(0.45)
            case .dnsOnly: return .orange
            case .fullSpeed: return Color(red: 0.04, green: 0.52, blue: 0.96)
            case .fullMask: return OnePalette.teal(for: colorScheme)
            }
        }()

        GeometryReader { geo in
            let w = geo.size.width
            let left = CGPoint(x: 56, y: 88)
            let right = CGPoint(x: w - 56, y: 88)
            let control = CGPoint(x: w / 2, y: 4)
            let mid = CGPoint(x: w / 2, y: 46)

            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 20, y: 92))
                    p.addLine(to: CGPoint(x: w - 20, y: 92))
                }
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)

                Path { p in
                    p.addEllipse(in: CGRect(x: w * 0.16, y: 20, width: w * 0.68, height: 146))
                }
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)

                Path { p in
                    p.move(to: left)
                    p.addQuadCurve(to: right, control: control)
                }
                .stroke(
                    activeColor,
                    style: StrokeStyle(
                        lineWidth: stop == .off ? 1.8 : 2.6,
                        lineCap: .round,
                        dash: stop == .off ? [] : [6, 6]
                    )
                )

                Circle()
                    .fill(OnePalette.secondaryCardBackground.opacity(0.92))
                    .frame(width: 32, height: 32)
                    .overlay { Circle().stroke(activeColor.opacity(0.55), lineWidth: 1.2) }
                    .overlay {
                        Image(systemName: visualState == .connected ? "checkmark.shield.fill" : "shield")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(stop == .off ? Color.secondary : activeColor)
                    }
                    .position(mid)

                VStack(spacing: 6) {
                    Circle()
                        .fill(Color.primary.opacity(0.72))
                        .frame(width: 10, height: 10)
                    Text("Mac")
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

/// 4-Detent Horizontal Liquid Glass Master Switch that snaps cleanly
/// across Off (0), DNS (1), Speed (2), and Mask (3) via click or drag.
struct FourStateMacGlassSwitch: View {
    let currentStop: VPNStore.MasterStop
    let colorScheme: ColorScheme
    let compact: Bool
    let onSelect: (VPNStore.MasterStop) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    private var trackHeight: CGFloat { compact ? 58 : 78 }
    private var inset: CGFloat { compact ? 4 : 6 }
    private var cornerRadius: CGFloat { compact ? 18 : 24 }
    private var thumbCornerRadius: CGFloat { compact ? 14 : 18 }

    var body: some View {
        GeometryReader { geo in
            let innerWidth = max(0, geo.size.width - inset * 2)
            let segmentWidth = innerWidth / 4
            let maxOffset = segmentWidth * 3
            let restOffset = segmentWidth * CGFloat(currentStop.rawValue)
            let liveOffset = min(max(0, restOffset + dragOffset), maxOffset)
            let activeIndex = isDragging
                ? min(max(0, Int((liveOffset / max(segmentWidth, 1)).rounded())), 3)
                : currentStop.rawValue
            let activeStop = VPNStore.MasterStop(rawValue: activeIndex) ?? .off

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04))
                    .oneGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                RoundedRectangle(cornerRadius: thumbCornerRadius, style: .continuous)
                    .fill(thumbFill(for: activeStop))
                    .frame(width: segmentWidth, height: trackHeight - inset * 2)
                    .shadow(color: thumbShadow(for: activeStop), radius: compact ? 6 : 10, y: 3)
                    .overlay {
                        RoundedRectangle(cornerRadius: thumbCornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.75), .white.opacity(0.14)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    }
                    .offset(x: inset + liveOffset)
                    .animation(isDragging ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: currentStop)

                HStack(spacing: 0) {
                    ForEach(VPNStore.MasterStop.allCases) { stop in
                        let isSelected = stop.rawValue == activeIndex
                        Button {
                            onSelect(stop)
                        } label: {
                            VStack(spacing: compact ? 3 : 5) {
                                Image(systemName: stop.symbolName)
                                    .font(.system(size: compact ? 14 : 18, weight: .semibold))
                                Text(stop.shortLabel)
                                    .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                            }
                            .foregroundStyle(labelColor(stop: stop, isSelected: isSelected))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mac_stop_\(stop.shortLabel.lowercased())")
                    }
                }
                .padding(.horizontal, inset)
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        isDragging = true
                        dragOffset = value.translation.width
                    }
                    .onEnded { value in
                        let finalX = min(max(0, restOffset + value.translation.width), maxOffset)
                        let targetRaw = min(max(0, Int((finalX / max(segmentWidth, 1)).rounded())), 3)
                        isDragging = false
                        dragOffset = 0
                        if let target = VPNStore.MasterStop(rawValue: targetRaw) {
                            onSelect(target)
                        }
                    }
            )
        }
        .frame(height: trackHeight)
    }

    private func labelColor(stop: VPNStore.MasterStop, isSelected: Bool) -> Color {
        guard isSelected else { return .secondary }
        return stop == .off ? .primary : .white
    }

    private func thumbFill(for stop: VPNStore.MasterStop) -> AnyShapeStyle {
        switch stop {
        case .off:
            return AnyShapeStyle(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [.white.opacity(0.24), .white.opacity(0.10)]
                        : [.white, Color(red: 0.94, green: 0.97, blue: 0.99)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .dnsOnly:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [.orange, Color(red: 0.88, green: 0.48, blue: 0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .fullSpeed:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.66, blue: 0.99), Color(red: 0.04, green: 0.46, blue: 0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .fullMask:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [OnePalette.teal(for: colorScheme), OnePalette.accentGreen(for: colorScheme)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private func thumbShadow(for stop: VPNStore.MasterStop) -> Color {
        switch stop {
        case .off:
            return .black.opacity(colorScheme == .dark ? 0.36 : 0.12)
        case .dnsOnly:
            return .orange.opacity(0.32)
        case .fullSpeed:
            return Color(red: 0.04, green: 0.46, blue: 0.92).opacity(0.32)
        case .fullMask:
            return OnePalette.teal(for: colorScheme).opacity(0.34)
        }
    }
}
