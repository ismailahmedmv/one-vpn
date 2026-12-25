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
        case .split: return "Split Tunneling"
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
                        Circle()
                            .fill(stopAccentColor(for: vpnStore.currentStop, colorScheme: colorScheme))
                            .frame(width: 8, height: 8)
                        Text(vpnStore.currentStop.displayName)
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
    }
}

func stopAccentColor(for stop: VPNStore.MasterStop, colorScheme: ColorScheme) -> Color {
    switch stop {
    case .off:
        return OnePalette.tertiaryLabel
    case .dnsOnly:
        return .orange
    case .fullSpeed:
        return Color(red: 0.04, green: 0.52, blue: 0.96)
    case .fullMask:
        return OnePalette.teal(for: colorScheme)
    }
}
