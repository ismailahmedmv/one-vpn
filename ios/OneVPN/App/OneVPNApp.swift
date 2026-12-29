import SwiftUI

@main
struct OneVPNApp: App {
    @Environment(\.scenePhase) private var scenePhase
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
        WindowGroup {
            ZStack {
                // Locked replaces the app: open sheets, the toolbar and VoiceOver reach past an overlay.
                if settings.faceIDLock && lockManager.isLocked {
                    AppLockOverlayView(lastError: lockManager.lastError) {
                        lockManager.unlock()
                    }
                    .transition(.opacity)
                } else {
                    ContentView()
                        .environment(settings)
                        .environment(catalog)
                        .environment(routingRules)
                        .environment(vpnStore)
                }
            }
            .preferredColorScheme(settings.theme.colorScheme)
            .onAppear {
                lockManager.lockIfEnabled(settings.faceIDLock)
                if settings.faceIDLock && lockManager.isLocked {
                    lockManager.unlock()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    lockManager.lockIfEnabled(settings.faceIDLock)
                } else if newPhase == .active && settings.faceIDLock && lockManager.isLocked {
                    lockManager.unlock()
                }
            }
            .onChange(of: settings.faceIDLock) { _, enabled in
                if !enabled {
                    lockManager.lockIfEnabled(false)
                }
            }
        }
    }
}

private struct AppLockOverlayView: View {
    let lastError: String?
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 56))
                .foregroundStyle(.teal)
            Text("One VPN Locked")
                .font(.title2.weight(.semibold))
            Text("Authenticate with Face ID or device passcode to continue.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let lastError, !lastError.isEmpty {
                Text(lastError)
                    .font(.caption)
                    .dangerText()
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Button("Unlock", action: onUnlock)
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }
}
