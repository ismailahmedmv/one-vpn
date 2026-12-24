import SwiftUI

@main
struct OneVPNApp: App {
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
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(catalog)
                .environment(routingRules)
                .environment(vpnStore)
                .preferredColorScheme(settings.theme.colorScheme)
        }
    }
}
