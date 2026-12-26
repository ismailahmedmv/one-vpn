import SwiftUI
import UIKit

struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: OneTab
    @State private var pendingTrustStop: VPNStore.MasterStop?

    var body: some View {
        ZStack {
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.55), value: vpnStore.state.visualState)
            .alert(
                "How One VPN Routes Your Traffic",
                isPresented: Binding(
                    get: { pendingTrustStop != nil },
                    set: { if !$0 { pendingTrustStop = nil } }
                )
            ) {
                Button("Got It & Connect") {
                    settings.hasSeenTrustCard = true
                    if let stop = pendingTrustStop {
                        pendingTrustStop = nil
                        vpnStore.selectMasterStop(stop)
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingTrustStop = nil
                }
            } message: {
                Text("• Fast (Cloudflare WARP): Nearest Cloudflare edge; hides traffic from ISP/Wi-Fi (location not selectable).\n• Private / Countries (Arti Tor): Multi-hop volunteer relays; masks country IP, slower, some sites show CAPTCHAs.\n• My Servers (BYO): Strictly uses your imported WireGuard server.\n\nOne VPN never uses public scraped proxies.")
            }

            ScrollView {
                VStack(spacing: 22) {
                    // Top Header + Live Mode Capsule
                    HStack(alignment: .center) {
                        Text("One VPN")
                            .font(.largeTitle.bold())
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 7, height: 7)
                            Text(vpnStore.currentStop.displayName)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .oneGlass(in: Capsule())
                    }
                    .padding(.top, 8)

                    // Minimal Atmospheric Route Arc Stage + Calm Status Readout
                    VStack(spacing: 12) {
                        RouteTopologyBanner(
                            stop: vpnStore.currentStop,
                            visualState: vpnStore.state.visualState,
                            relayLabel: vpnStore.currentStop == .dnsOnly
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
                    .padding(.vertical, 24)
                    .oneGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))

                    // Signature 4-Detent Liquid Glass Master Switch (Off / DNS Only / Full Speed / Full Mask)
                    VStack(spacing: 8) {
                        FourStateLiquidGlassSwitch(
                            currentStop: vpnStore.currentStop,
                            colorScheme: colorScheme,
                            onSelect: { stop in
                                if stop != .off && !settings.hasSeenTrustCard {
                                    pendingTrustStop = stop
                                } else {
                                    vpnStore.selectMasterStop(stop)
                                }
                            }
                        )
                        Text(stopHintText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }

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
                                Text("\(settings.splitMode.displayName) · \(settings.splitApps.count) \(settings.splitApps.count == 1 ? "app" : "apps")")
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

    private var routeGradientIcon: some View {
        let (colors, symbol): ([Color], String) = switch settings.selectedRouteId {
        case "hybrid-warp-tor":
            ([Color(red: 0.15, green: 0.70, blue: 0.77), Color(red: 0.49, green: 0.48, blue: 1.0)], "point.3.connected.trianglepath.dotted")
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
        switch vpnStore.currentStop {
        case .off: Color(uiColor: .tertiaryLabel)
        case .dnsOnly: .orange
        case .fullSpeed: Color(red: 0.04, green: 0.52, blue: 0.96)
        case .fullMask: OnePalette.teal(for: colorScheme)
        }
    }

    private var statusTitle: String {
        switch vpnStore.state {
        case .disconnected:
            return "Standby"
        case .connecting:
            return "Connecting…"
        case .connected:
            switch vpnStore.currentStop {
            case .dnsOnly: return "DNS Protected"
            case .fullSpeed: return "Full Speed"
            case .fullMask: return "Full Mask"
            case .off: return "Standby"
            }
        case .error:
            return "Connection Error"
        }
    }

    private var statusSubtitle: String {
        switch vpnStore.state {
        case .disconnected:
            return "Slide or tap to lock into any of the 4 modes"
        case .connecting(_, _, let message):
            return message
        case .connected(_, let routeName, let proto, let simulated):
            let base = vpnStore.currentStop == .dnsOnly
                ? "\(routeName) · Encrypted DoH"
                : "\(routeName) · \(proto.displayName)"
            return simulated ? "\(base) (Simulated)" : base
        case .error(let message):
            return message
        }
    }

    private var stopHintText: String {
        switch vpnStore.currentStop {
        case .off: "Off · All traffic uses your normal network"
        case .dnsOnly: "DNS Only · Encrypted \(settings.dnsProvider.shortLabel) queries only"
        case .fullSpeed: "Full Speed · Fastest direct encrypted tunnel"
        case .fullMask: "Full Mask · Obfuscated transport & regional direct rules"
        }
    }
}

/// Architectural minimal Device -> DNS / Relay encrypted arc.
private struct RouteTopologyBanner: View {
    let stop: VPNStore.MasterStop
    let visualState: ConnectionVisualState
    let relayLabel: String
    let colorScheme: ColorScheme

    var body: some View {
        let activeColor: Color = switch stop {
        case .off: Color(uiColor: .tertiaryLabel).opacity(0.45)
        case .dnsOnly: .orange
        case .fullSpeed: Color(red: 0.04, green: 0.52, blue: 0.96)
        case .fullMask: OnePalette.teal(for: colorScheme)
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
                        lineWidth: stop == .off ? 1.8 : 2.5,
                        lineCap: .round,
                        dash: stop == .off ? [] : [6, 6]
                    )
                )

                Circle()
                    .fill(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.90))
                    .frame(width: 28, height: 28)
                    .overlay { Circle().stroke(activeColor.opacity(0.55), lineWidth: 1) }
                    .overlay {
                        Image(systemName: visualState == .connected ? "checkmark.shield.fill" : "shield")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(stop == .off ? Color.secondary : activeColor)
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

/// 4-Detent Horizontal Liquid Glass Master Switch that snaps and locks
/// crisply at 4 places: Off (0), DNS Only (1), Full Speed (2), Full Mask (3).
private struct FourStateLiquidGlassSwitch: View {
    let currentStop: VPNStore.MasterStop
    let colorScheme: ColorScheme
    let onSelect: (VPNStore.MasterStop) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    private let trackHeight: CGFloat = 82
    private let inset: CGFloat = 6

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

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04))
                    .oneGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))

                // Raised magnetic Liquid Glass thumb locking onto the active stop
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(thumbFill(for: VPNStore.MasterStop(rawValue: activeIndex) ?? .off))
                    .frame(width: segmentWidth, height: trackHeight - inset * 2)
                    .shadow(color: thumbShadow(for: VPNStore.MasterStop(rawValue: activeIndex) ?? .off), radius: 10, y: 4)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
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
                    .animation(isDragging ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: currentStop)

                // 4 interactive detent stops
                HStack(spacing: 0) {
                    ForEach(VPNStore.MasterStop.allCases) { stop in
                        let isSelected = stop.rawValue == activeIndex
                        Button {
                            triggerHaptic()
                            onSelect(stop)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: stop.symbolName)
                                    .font(.system(size: 18, weight: .semibold))
                                Text(stop.shortLabel)
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(labelColor(stop: stop, isSelected: isSelected))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("stop_\(stop.shortLabel.lowercased())")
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
                            triggerHaptic()
                            onSelect(target)
                        }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("connectMasterControl")
        }
        .frame(height: trackHeight)
    }

    private func triggerHaptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        #endif
    }

    private func labelColor(stop: VPNStore.MasterStop, isSelected: Bool) -> Color {
        guard isSelected else { return .secondary }
        return stop == .off ? .primary : .white
    }

    private func thumbFill(for stop: VPNStore.MasterStop) -> AnyShapeStyle {
        switch stop {
        case .off:
            AnyShapeStyle(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [.white.opacity(0.24), .white.opacity(0.10)]
                        : [.white, Color(red: 0.94, green: 0.97, blue: 0.99)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .dnsOnly:
            AnyShapeStyle(
                LinearGradient(colors: [.orange, Color(red: 0.88, green: 0.48, blue: 0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        case .fullSpeed:
            AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.66, blue: 0.99), Color(red: 0.04, green: 0.46, blue: 0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .fullMask:
            AnyShapeStyle(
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
        case .off: .black.opacity(colorScheme == .dark ? 0.36 : 0.12)
        case .dnsOnly: .orange.opacity(0.32)
        case .fullSpeed: Color(red: 0.04, green: 0.46, blue: 0.92).opacity(0.32)
        case .fullMask: OnePalette.teal(for: colorScheme).opacity(0.34)
        }
    }
}
