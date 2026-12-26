import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MacSplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAppPicker = false
    @State private var newRule = ""
    @State private var ruleError: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Routing Mode", selection: $settings.splitMode) {
                    ForEach(SplitTunnelMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Mode")
            } footer: {
                Text(
                    settings.splitMode == .exclude
                        ? "Selected apps, domains, and local networks bypass the VPN directly."
                        : "Only selected apps, domains, and IP ranges use the VPN tunnel."
                )
            }

            Section("Presets") {
                Toggle(isOn: $settings.regionalDirectBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Regional Direct")
                        Text("64 regional domains routed directly in Full Mask")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OnePalette.accentGreen(for: colorScheme))

                Toggle(isOn: $settings.lanBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Network")
                        Text("LAN, AirPlay, Bonjour, and local printers")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OnePalette.accentGreen(for: colorScheme))
            }

            Section {
                if settings.splitApps.isEmpty {
                    Text(
                        settings.splitMode == .exclude
                            ? "No exceptions added. Add any installed Mac app to bypass the VPN."
                            : "No allowed apps added. Add any installed Mac app to route through the VPN."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.splitApps) { entry in
                        HStack(spacing: 12) {
                            macAppIcon(for: entry)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                Text(entry.id)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                settings.removeSplitApp(id: entry.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove app")
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        showAppPicker = true
                    } label: {
                        Label("Add Installed App…", systemImage: "plus.circle.fill")
                    }
                    Button {
                        browseForApp()
                    } label: {
                        Label("Browse .app…", systemImage: "folder")
                    }
                }
            } header: {
                HStack {
                    Text(settings.splitMode == .exclude ? "Exception Apps" : "Allowed Apps")
                    Spacer()
                    Text("\(settings.splitApps.count) Added")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Saved — not yet enforced per-app. Full kernel-level per-app socket bypass on macOS requires a companion Transparent Proxy system extension.")
            }

            Section("Domains & IP Addresses") {
                if settings.customRules.isEmpty {
                    Text("No custom domain or CIDR rules added.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.customRules, id: \.self) { rule in
                        HStack {
                            Text(rule)
                                .font(.system(.subheadline, design: .monospaced))
                            Spacer()
                            Button(role: .destructive) {
                                settings.removeCustomRule(rule)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove rule")
                        }
                    }
                }

                HStack {
                    TextField("Add domain or CIDR…", text: $newRule)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: newRule) { _, _ in ruleError = nil }
                        .onSubmit(addRule)
                    Button("Add", action: addRule)
                        .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let ruleError {
                    Text(ruleError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Split Tunneling")
        .sheet(isPresented: $showAppPicker) {
            MacAddInstalledAppSheet()
        }
    }

    @ViewBuilder
    private func macAppIcon(for entry: SplitAppEntry) -> some View {
        if let path = entry.path {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 28, height: 28)
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(OnePalette.accentGreen(for: colorScheme).opacity(0.18))
                .frame(width: 28, height: 28)
                .overlay {
                    Text(String(entry.name.prefix(1)).uppercased())
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(OnePalette.accentGreen(for: colorScheme))
                }
        }
    }

    private func browseForApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let entry = InstalledMacApps.entry(for: url) {
                    settings.addSplitApp(entry)
                }
            }
        }
    }

    private func addRule() {
        guard RoutingRules.isValidRule(newRule) else {
            ruleError = "Enter a valid domain, IP, or CIDR (e.g. example.com or 10.0.0.0/8)."
            return
        }
        settings.addCustomRule(newRule)
        newRule = ""
        ruleError = nil
    }
}

private struct MacAddInstalledAppSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var installedApps: [SplitAppEntry] = []
    @State private var search = ""

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(settings.splitMode == .exclude ? "Add Exception App" : "Allow Installed App")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            TextField("Search installed apps…", text: $search)
                .textFieldStyle(.roundedBorder)

            List(filteredApps) { entry in
                let selected = settings.isAppSelected(entry.id)
                Button {
                    if selected {
                        settings.removeSplitApp(id: entry.id)
                    } else {
                        settings.addSplitApp(entry)
                    }
                } label: {
                    HStack(spacing: 10) {
                        if let path = entry.path {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable()
                                .frame(width: 24, height: 24)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                            Text(entry.id)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                            .foregroundStyle(selected ? OnePalette.accentGreen(for: colorScheme) : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
        }
        .padding(16)
        .frame(width: 460, height: 480)
        .task {
            installedApps = InstalledMacApps.discoverInstalledApps()
        }
    }

    private var filteredApps: [SplitAppEntry] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return installedApps }
        return installedApps.filter {
            $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q)
        }
    }
}
