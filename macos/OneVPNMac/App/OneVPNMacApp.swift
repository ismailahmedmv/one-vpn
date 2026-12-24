import AppKit
import SwiftUI

@main
struct OneVPNMacApp: App {
    @State private var settings: AppSettings
    @State private var catalog: ServerCatalog
    @State private var routingRules: RoutingRules
    @State private var vpnStore: VPNStore

    init() {
        let settings = AppSettings()
        let catalog = ServerCatalog()
        let rules = RoutingRules()
        _settings = State(initialValue: settings)
        _catalog = State(initialValue: catalog)
        _routingRules = State(initialValue: rules)
        _vpnStore = State(initialValue: VPNStore(settings: settings, catalog: catalog, routingRules: rules))
    }

    var body: some Scene {
        WindowGroup("One VPN", id: "main") {
            MacContentView()
                .environment(settings)
                .environment(catalog)
                .environment(routingRules)
                .environment(vpnStore)
                .preferredColorScheme(settings.theme.colorScheme)
                .frame(minWidth: 780, minHeight: 560)
        }
        .defaultSize(width: 920, height: 640)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarPopoverView()
                .environment(settings)
                .environment(catalog)
                .environment(routingRules)
                .environment(vpnStore)
                .preferredColorScheme(settings.theme.colorScheme)
        } label: {
            Label("One VPN", systemImage: vpnStore.menuBarSymbolName)
        }
        .menuBarExtraStyle(.window)
    }
}
