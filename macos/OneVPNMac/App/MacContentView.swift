import SwiftUI

enum MacSection: String, CaseIterable, Identifiable {
    case home
    case servers
    case split
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "VPN"
        case .servers: return "Servers"
        case .split: return "Apps & exceptions"
        case .settings: return "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "shield.fill"
        case .servers: return "globe"
        case .split: return "arrow.triangle.branch"
        case .settings: return "gearshape.fill"
        }
    }
}

struct MacContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var selection: MacSection? = .home

    private var isError: Bool {
        if case .error = vpnStore.state { return true }
        return false
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(MacSection.allCases, selection: $selection) { section in
                    Label(section.title, systemImage: section.symbolName)
                        .tag(section)
                }
                .listStyle(.sidebar)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        StatusDot(state: vpnStore.state, stop: vpnStore.currentStop)
                        Text(isError ? "Couldn't connect" : vpnStore.currentStop.displayName)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button {
                            settings.theme = colorScheme == .dark ? .light : .dark
                        } label: {
                            Image(systemName: settings.theme == .system
                                ? "circle.lefthalf.filled"
                                : (colorScheme == .dark ? "moon.stars.fill" : "sun.max.fill"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Switch between Light and Dark themes")
                    }
                    Text(vpnStore.activeRouteTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
        } detail: {
            switch selection ?? .home {
            case .home:
                MacHomeView(selection: $selection)
            case .servers:
                MacServersView(selection: $selection)
            case .split:
                MacSplitTunnelView()
            case .settings:
                MacSettingsView()
            }
        }
        .tint(OnePalette.teal(for: settings.theme.colorScheme ?? colorScheme))
        .sheet(
            isPresented: Binding(
                get: { vpnStore.isAskingForCloudflareTerms },
                set: { if !$0 { vpnStore.declineCloudflareTerms() } }
            )
        ) {
            CloudflareTermsView(
                onAccept: { vpnStore.acceptCloudflareTerms() },
                onDecline: { vpnStore.declineCloudflareTerms() }
            )
        }
    }
}

/// Collapsible group that opens from anywhere on its title and shows its content as normal rows.
/// (A system `DisclosureGroup` squeezes its content together in a grouped Mac form.)
struct MacDisclosureGroup<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: Content

    var body: some View {
        Button {
            withAnimation { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                Text(title)
                Spacer()
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

        if isExpanded {
            content
        }
    }
}
