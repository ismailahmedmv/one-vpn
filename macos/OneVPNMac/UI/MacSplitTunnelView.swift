import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MacSplitTunnelView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(VPNStore.self) private var vpnStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showAppPicker = false
    @State private var showAdvanced = false
    @State private var newRule = ""
    @State private var ruleError: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Mode", selection: $settings.splitMode) {
                    ForEach(SplitTunnelMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: settings.splitMode) { _, mode in
                    if mode == .include && settings.splitApps.isEmpty {
                        showAppPicker = true
                    }
                }
            }

            Section("Presets") {
                Toggle(isOn: $settings.regionalDirectBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local sites skip the VPN")
                        Text("Faster banking and streaming at home")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OnePalette.accentGreen(for: colorScheme))

                Toggle(isOn: $settings.lanBypass) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Allow local devices")
                        Text("Printers, casting, and smart-home devices")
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
                            ? "All apps are protected. Add an app to let it skip the VPN."
                            : "Add the apps that should use the VPN."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.splitApps) { entry in
                        HStack(spacing: 12) {
                            macAppIcon(for: entry)
                                .accessibilityHidden(true)
                            appName(for: entry)
                            Spacer()
                            RemoveButton(name: entry.name) {
                                settings.removeSplitApp(id: entry.id)
                            }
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
                Text(settings.splitMode == .exclude ? "Exceptions" : "Protected apps")
            } footer: {
                Text("One VPN can't treat single Mac apps differently yet. Your choices are saved, but all apps still use the VPN for now.")
            }

            Section {
                MacDisclosureGroup(title: "Advanced", isExpanded: $showAdvanced) {
                    Text("Websites & IP addresses")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(settings.customRules, id: \.self) { rule in
                        HStack {
                            Text(rule)
                                .font(.system(.subheadline, design: .monospaced))
                            Spacer()
                            RemoveButton(name: rule) {
                                settings.removeCustomRule(rule)
                            }
                        }
                    }

                    HStack {
                        TextField("Website or address", text: $newRule, prompt: Text("Website or address, e.g. example.com"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: newRule) { _, _ in ruleError = nil }
                            .onSubmit(addRule)
                        Button("Add", action: addRule)
                            .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let ruleError {
                        Text(ruleError)
                            .font(.caption)
                            .dangerText()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Apps & exceptions")
        .sheet(isPresented: $showAppPicker, onDismiss: {
            if settings.splitMode == .include && settings.splitApps.isEmpty {
                settings.splitMode = .exclude
            }
        }) {
            MacAddInstalledAppSheet()
        }
        .onChange(of: settings.lanBypass) { vpnStore.applySettingsChange() }
        .onChange(of: settings.regionalDirectBypass) { vpnStore.applySettingsChange() }
        .onChange(of: settings.customRules) { vpnStore.applySettingsChange() }
        .onAppear {
            if !settings.customRules.isEmpty {
                showAdvanced = true
            }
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
            ruleError = "Enter a valid website or IP address, e.g. example.com."
            return
        }
        settings.addCustomRule(newRule)
        newRule = ""
        ruleError = nil
    }
}

/// App name, with the bundle ID only as a tooltip or when there is no name.
private func appName(for entry: SplitAppEntry) -> some View {
    Text(entry.name.isEmpty ? entry.id : entry.name)
        .help(entry.id)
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
                Text(settings.splitMode == .exclude ? "Skip VPN for app" : "Protect app")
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
                                .accessibilityHidden(true)
                        }
                        appName(for: entry)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                            .foregroundStyle(selected ? OnePalette.accentGreen(for: colorScheme) : .secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .listStyle(.inset)
            .overlay {
                if filteredApps.isEmpty && !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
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
