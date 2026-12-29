import SwiftUI

enum OneTab: Hashable {
    case home, servers, split, settings
}

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: OneTab = .home
    /// Mode waiting for the first-run alert to be accepted.
    @State private var pendingStop: VPNStore.MasterStop?

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab, onSelectStop: selectStop)
                .tabItem {
                    Label("VPN", systemImage: "shield.fill")
                }
                .tag(OneTab.home)

            ServersView(selectedTab: $selectedTab, onSelectStop: selectStop)
                .tabItem {
                    Label("Servers", systemImage: "globe")
                }
                .tag(OneTab.servers)

            SplitTunnelView()
                .tabItem {
                    Label("Apps", systemImage: "arrow.triangle.branch")
                }
                .tag(OneTab.split)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(OneTab.settings)
        }
        .tint(OnePalette.teal(for: settings.theme.colorScheme ?? colorScheme))
        .alert(
            "Before you connect",
            isPresented: Binding(
                get: { pendingStop != nil },
                set: { if !$0 { pendingStop = nil } }
            ),
            presenting: pendingStop
        ) { stop in
            Button("Continue") {
                settings.hasSeenTrustCard = true
                vpnStore.selectMasterStop(stop)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("""
            • Fast: Quickest connection for everyday browsing.
            • Private: Hides your location (slower).
            • We never sell or log your browsing.
            """)
        }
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

    private func selectStop(_ stop: VPNStore.MasterStop) {
        if stop != .off && !settings.hasSeenTrustCard {
            pendingStop = stop
        } else {
            vpnStore.selectMasterStop(stop)
        }
    }
}
