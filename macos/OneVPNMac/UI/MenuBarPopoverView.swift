import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = settings
        let accent = statusColor(for: vpnStore.state, stop: vpnStore.currentStop, colorScheme: colorScheme)

        VStack(spacing: 14) {
            // Live Header with Shield Badge
            HStack(spacing: 12) {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: vpnStore.menuBarSymbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(vpnStore.state == .disconnected ? .secondary : accent)
                            .symbolEffect(.pulse, isActive: vpnStore.state.visualState == .connecting)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(vpnStore.statusTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(vpnStore.statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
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
                .accessibilityLabel("Toggle Light / Dark theme")
            }

            if case .error = vpnStore.state {
                Button("Try again") {
                    vpnStore.selectMasterStop(vpnStore.lastChosenStop)
                }
                .controlSize(.small)
            }

            CatsCradleMacSwitch(currentStop: vpnStore.currentStop, compact: true) { stop in
                guard stop != vpnStore.currentStop || stop == .off else { return }
                vpnStore.selectMasterStop(stop)
            }

            // Quick Protection Toggles
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Local sites skip the VPN", isOn: $settings.regionalDirectBypass)
                Toggle("Block ads & pop-ups", isOn: $settings.blockAds)
                Toggle("Block trackers & analytics", isOn: $settings.blockTrackers)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .oneGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: settings.blockAds) { vpnStore.applySettingsChange() }
            .onChange(of: settings.blockTrackers) { vpnStore.applySettingsChange() }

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
        .onChange(of: vpnStore.isAskingForCloudflareTerms) { _, isAsking in
            // The main window shows the terms.
            if isAsking {
                openWindow(id: "main")
                NSApplication.shared.activate()
            }
        }
        .frame(width: 332)
        .background(
            OnePalette.ambientGradient(for: colorScheme, state: vpnStore.state.visualState)
        )
    }
}
