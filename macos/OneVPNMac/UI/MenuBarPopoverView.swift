import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = settings
        let accent = stopAccentColor(for: vpnStore.currentStop, colorScheme: colorScheme)

        VStack(spacing: 14) {
            // Live Header with Shield Badge
            HStack(spacing: 12) {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: vpnStore.menuBarSymbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(vpnStore.currentStop == .off ? .secondary : accent)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(vpnStore.statusTitle)
                        .font(.headline)
                    Text(vpnStore.activeRouteTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    settings.theme = colorScheme == .dark ? .light : .dark
                } label: {
                    Image(systemName: settings.theme == .system
                        ? "circle.lefthalf.filled"
                        : (colorScheme == .dark ? "moon.stars.fill" : "sun.max.fill"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Toggle Light / Dark theme")
            }

            // Compact 4-Detent Liquid Glass Master Switch
            FourStateMacGlassSwitch(
                currentStop: vpnStore.currentStop,
                colorScheme: colorScheme,
                compact: true,
                onSelect: { stop in
                    vpnStore.selectMasterStop(stop)
                }
            )

            // Quick Protection Toggles
            VStack(spacing: 8) {
                Toggle("Regional Direct Bypass", isOn: $settings.regionalDirectBypass)
                Toggle("Block Ads & Pop-ups (DNS)", isOn: $settings.blockAds)
                Toggle("Block Trackers (DNS)", isOn: $settings.blockTrackers)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.subheadline)
            .padding(12)
            .oneGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Divider()

            HStack {
                Button {
                    openWindow(id: "main")
                    NSApplication.shared.activate()
                } label: {
                    Label("Open One VPN", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .tint(OnePalette.teal(for: colorScheme))
                .controlSize(.small)

                Spacer()

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 332)
        .background(
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
        )
    }
}
