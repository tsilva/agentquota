import AppKit
import SwiftUI

struct ProviderSettingsView: View {
    @ObservedObject var runtime: AgentQuotaRuntime
    @State private var expanded: QuotaProvider? = .claude

    static func makeWindow(runtime: AgentQuotaRuntime) -> NSWindow {
        let content = NSHostingView(rootView: ProviderSettingsView(runtime: runtime))
        content.safeAreaRegions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: content.fittingSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "AgentQuota Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = content
        window.isReleasedWhenClosed = false

        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        let actions = NSHostingView(rootView: SettingsActions())
        actions.frame.size = actions.fittingSize
        accessory.view = actions
        window.addTitlebarAccessoryViewController(accessory)
        return window
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("AgentQuota Settings")
                .font(.system(size: 14, weight: .semibold))
                .frame(height: 34)
                .accessibilityHidden(true)
            Divider()
            providerList
        }
        .padding(.bottom, 16)
    }

    private var providerList: some View {
        VStack(spacing: 0) {
            ForEach(runtime.stores, id: \.provider) { store in
                if store.provider != runtime.stores.first?.provider { Divider() }
                header(store)
                if expanded == store.provider {
                    Divider()
                    switch store.provider {
                    case .claude:
                        ClaudeSettings(poller: runtime.claudePoller)
                    case .codex:
                        CodexSettings(settings: runtime.executableSettings, store: store)
                    }
                }
            }
        }
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.13)))
        .padding(16)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func header(_ store: QuotaStore) -> some View {
        let provider = store.provider
        let title = provider == .claude ? "Claude Code" : provider.rawValue
        let isExpanded = expanded == provider
        let status = connectionStatus(store)
        return Button {
            expanded = isExpanded ? nil : provider
        } label: {
            HStack(spacing: 12) {
                DisclosureChevron(expanded: isExpanded)
                ProviderIcon(provider: provider)
                    .font(.system(size: 18, weight: .semibold))
                    .scaleEffect(1.15)
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(status.color).frame(width: 7, height: 7)
                    Text(status.label).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue("\(status.label), \(isExpanded ? "expanded" : "collapsed")")
    }

    private func connectionStatus(_ store: QuotaStore) -> (label: String, color: Color) {
        if store.provider == .claude {
            let poller = runtime.claudePoller
            if poller.issue != nil { return ("Check failed", .orange) }
            if store.snapshot == nil && poller.isChecking { return ("Checking…", .secondary) }
            if store.snapshot == nil && !poller.automaticChecksEnabled {
                return (poller.directory == nil ? "Set up" : "Paused", .secondary)
            }
        }
        if store.connectionState.recoveryMessage != nil { return (store.connectionState.label, .orange) }
        if store.isSnapshotStale { return ("Cached", .orange) }
        return (store.connectionState.label, store.connectionState.isConnected ? .green : .secondary)
    }
}

private struct SettingsActions: View {
    var body: some View {
        Menu {
            Button("About AgentQuota") { NSApp.orderFrontStandardAboutPanel(nil) }
            Divider()
            Button("Quit AgentQuota") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .accessibilityLabel("More actions")
        .help("About or quit AgentQuota")
    }
}

private struct DisclosureChevron: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 12)
            .accessibilityHidden(true)
    }
}

private struct SettingsPath: View {
    let title: String
    let url: URL?
    let isFolder: Bool
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
            HStack(spacing: 7) {
                Image(systemName: isFolder ? "folder.fill" : "terminal")
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
                if let url {
                    Text(isFolder ? url.pathComponents.suffix(3).joined(separator: "  ›  ") : url.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(url.path)
                        .accessibilityLabel(url.path)
                } else {
                    Text(isFolder ? "No folder selected" : "No executable selected")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(url == nil ? "Choose…" : "Change…", action: choose)
                    .controlSize(.small)
                    .accessibilityLabel("\(url == nil ? "Choose" : "Change") \(title.lowercased())")
            }
            .padding(.leading, 9)
            .padding(.trailing, 4)
            .frame(height: 30)
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.16)))
        }
        .padding(.vertical, 11)
    }
}

private struct ClaudeSettings: View {
    @ObservedObject var poller: ClaudeUsagePoller
    @State private var showStatusLine = false
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Check every minute").accessibilityHidden(true)
                Spacer()
                Toggle("Check every minute", isOn: Binding(
                    get: { poller.automaticChecksEnabled },
                    set: { enabled in
                        if enabled && poller.directory == nil {
                            chooseFolder()
                        } else {
                            poller.configure(directory: poller.directory, enabled: enabled)
                        }
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            }
            .frame(height: 40)
            .help("Run /usage in the trusted folder every 60 seconds.")
            Divider()
            SettingsPath(title: "Trusted folder", url: poller.directory, isFolder: true, choose: chooseFolder)
            if let issue = poller.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout).padding(.bottom, 10)
            }
            if let executable = Bundle.main.executableURL,
               let json = try? ClaudeReport.settingsJSON(executable: executable) {
                Divider()
                Button {
                    showStatusLine.toggle()
                } label: {
                    HStack(spacing: 10) {
                        DisclosureChevron(expanded: showStatusLine)
                        Text("Status line")
                        Spacer()
                        Text("Optional").font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showStatusLine ? "Expanded" : "Collapsed")
                if showStatusLine {
                    Text("Merge the setting into ~/.claude/settings.json to receive reports from interactive sessions. If you already use a status line, forward its input to the command.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    HStack {
                        copyButton("Copy setting", value: json)
                        copyButton("Copy command", value: ClaudeReport.command(executable: executable))
                    }
                    .padding(.top, 9)
                    .padding(.bottom, 14)
                }
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 16)
    }

    private func copyButton(_ title: String, value: String) -> some View {
        Button(copied == title ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = title }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a trusted Claude Code folder"
        let enable = poller.directory == nil || poller.automaticChecksEnabled
        panel.message = enable
            ? "Choose a folder you already trust in Claude Code. AgentQuota will run /usage there every minute."
            : "Choose a folder you already trust in Claude Code. Automatic checks will stay off."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = poller.directory
        if panel.runModal() == .OK, let url = panel.url {
            poller.configure(directory: url, enabled: enable)
        }
    }
}

private struct CodexSettings: View {
    @ObservedObject var settings: CodexExecutableSettings
    let store: QuotaStore
    @State private var selectionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPath(title: "Codex executable", url: settings.selectedExecutableURL,
                         isFolder: false, choose: chooseExecutable)
            if let error = selectionError ?? settings.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).padding(.bottom, 10)
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 16)
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.title = "Choose the Codex executable"
        panel.message = "Select the Codex command AgentQuota should use."
        panel.prompt = "Use Codex"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.selectedExecutableURL?.deletingLastPathComponent()

        guard panel.runModal() == .OK, let executableURL = panel.url else {
            return
        }

        do {
            try settings.selectExecutable(executableURL)
            selectionError = nil
            store.retry()
        } catch {
            selectionError = error.localizedDescription
        }
    }
}
