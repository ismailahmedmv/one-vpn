import SwiftUI

enum OneTab: Hashable {
    case home, servers, split, settings
}

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: OneTab = .home

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab)
                .tabItem {
                    Label("VPN", systemImage: "shield.fill")
                }
                .tag(OneTab.home)

            ServersView(selectedTab: $selectedTab)
                .tabItem {
                    Label("Servers", systemImage: "globe")
                }
                .tag(OneTab.servers)

            SplitTunnelView()
                .tabItem {
                    Label("Split", systemImage: "arrow.triangle.branch")
                }
                .tag(OneTab.split)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(OneTab.settings)
        }
        .tint(OnePalette.teal(for: settings.theme.colorScheme ?? colorScheme))
    }
}
