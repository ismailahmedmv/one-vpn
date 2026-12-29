import SwiftUI

struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: OneTab
    let onSelectStop: (VPNStore.MasterStop) -> Void

    var body: some View {
        ZStack {
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.55), value: vpnStore.state.visualState)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("One VPN")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 8)

                    heroCard

                    VStack(spacing: 12) {
                        locationRow
                        appsRow
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .onChange(of: statusTitle) { _, title in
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
                    Text(statusTitle)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                Text(statusSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    // Always leaves room for two lines, so the dots stay put as the text changes.
                    .lineLimit(2...6)
                if case .error = vpnStore.state {
                    Button("Try again") {
                        onSelectStop(vpnStore.lastChosenStop)
                    }
                    .buttonStyle(.bordered)
                }
            }

            CatsCradleSwitch(currentStop: vpnStore.currentStop, onSelect: onSelectStop)
                .frame(height: 250)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .oneGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var locationRow: some View {
        Button {
            selectedTab = .servers
        } label: {
            HStack(spacing: 12) {
                routeGradientIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text("Location")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(vpnStore.activeRouteTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                chevron
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .oneGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var appsRow: some View {
        Button {
            selectedTab = .split
        } label: {
            HStack {
                Text("Apps & exceptions")
                    .foregroundStyle(.primary)
                Spacer()
                Text(settings.splitSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                chevron
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .oneGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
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
            .accessibilityHidden(true)
    }

    private var statusTitle: String {
        switch vpnStore.state {
        case .disconnected:
            "Not protected"
        case .connecting:
            "Connecting…"
        case .connected(_, let routeName, _, _):
            vpnStore.currentStop == .dnsOnly ? "Safe DNS is on" : "Protected · \(routeName)"
        case .error:
            "Connection Error"
        }
    }

    private var statusSubtitle: String {
        switch vpnStore.state {
        case .disconnected:
            "Drag or tap the dots below"
        case .connecting(_, _, let message):
            message
        case .connected:
            vpnStore.currentStop.hint
        case .error(let message):
            message
        }
    }
}
