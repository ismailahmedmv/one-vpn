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
                    VStack(alignment: .leading, spacing: 3) {
                        Text("One VPN")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text("Zero-server private routing for macOS")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    heroCard

                    HStack(spacing: 14) {
                        cardButton("Location", value: vpnStore.activeRouteTitle, opens: .servers) {
                            routeGradientIcon
                        }
                        cardButton("Apps & exceptions", value: settings.splitSummary, opens: .split) {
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
                                .accessibilityHidden(true)
                        }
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
        .onChange(of: vpnStore.statusTitle) { _, title in
            // Tells VoiceOver when the connection changes, wherever it is on the screen.
            AccessibilityNotification.Announcement(title).post()
        }
    }

    /// Connection status over the mode switch it describes.
    private var heroCard: some View {
        VStack(spacing: 14) {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    StatusDot(state: vpnStore.state, stop: vpnStore.currentStop)
                    Text(vpnStore.statusTitle)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                }
                Text(vpnStore.statusSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if case .error = vpnStore.state {
                    Button("Try again") {
                        vpnStore.selectMasterStop(vpnStore.lastChosenStop)
                    }
                }
            }

            CatsCradleMacSwitch(currentStop: vpnStore.currentStop) { stop in
                guard stop != vpnStore.currentStop || stop == .off else { return }
                vpnStore.selectMasterStop(stop)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .oneGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func cardButton(
        _ title: String,
        value: String,
        opens section: MacSection,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        Button {
            selection = section
        } label: {
            HStack(spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .oneGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            .accessibilityHidden(true)
    }
}

/// Mac sizes for the rubber-band switch: full in the window, compact in the menu bar popover.
struct CatsCradleMacSwitch: View {
    let currentStop: VPNStore.MasterStop
    var compact = false
    let onSelect: (VPNStore.MasterStop) -> Void

    var body: some View {
        CatsCradleSwitch(
            currentStop: currentStop,
            compact: compact,
            identifierPrefix: "mac_stop_",
            onSelect: onSelect
        )
        .frame(height: compact ? 172 : 250)
    }
}
