import AppKit
import SwiftUI

@main
struct OneVPNMacApp: App {
    @State private var settings: AppSettings
    @State private var catalog: ServerCatalog
    @State private var routingRules: RoutingRules
    @State private var vpnStore: VPNStore
    @State private var lockManager: BiometricLockManager

    init() {
        let settings = AppSettings()
        let catalog = ServerCatalog()
        let rules = RoutingRules()
        let lockManager = BiometricLockManager()
        lockManager.lockIfEnabled(settings.faceIDLock)
        _settings = State(initialValue: settings)
        _catalog = State(initialValue: catalog)
        _routingRules = State(initialValue: rules)
        _lockManager = State(initialValue: lockManager)
        _vpnStore = State(initialValue: VPNStore(settings: settings, catalog: catalog, routingRules: rules))
    }

    var body: some Scene {
        WindowGroup("One VPN", id: "main") {
            ZStack {
                // Locked replaces the app: open sheets, the toolbar and VoiceOver reach past an overlay.
                if settings.faceIDLock && lockManager.isLocked {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.teal)
                        Text("One VPN Locked")
                            .font(.title2.weight(.semibold))
                        Text("Authenticate with Touch ID or your password to continue.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let lastError = lockManager.lastError, !lastError.isEmpty {
                            Text(lastError)
                                .font(.caption)
                                .dangerText()
                        }
                        Button("Unlock") { lockManager.unlock() }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                } else {
                    MacContentView()
                        .environment(settings)
                        .environment(catalog)
                        .environment(routingRules)
                        .environment(vpnStore)
                }
            }
            .preferredColorScheme(settings.theme.colorScheme)
            .frame(minWidth: 780, minHeight: 560)
            .onAppear {
                lockManager.lockIfEnabled(settings.faceIDLock)
                if settings.faceIDLock && lockManager.isLocked {
                    lockManager.unlock()
                }
            }
            .onChange(of: settings.faceIDLock) { _, enabled in
                if !enabled {
                    lockManager.lockIfEnabled(false)
                }
            }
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
