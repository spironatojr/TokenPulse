import SwiftUI
import AppKit
import Combine
import Carbon
import TokenPulseCore

@main
final class TokenPulseMain {
    static func main() {
        // Optional headless preview renderer for automated visual verification
        if let idx = CommandLine.arguments.firstIndex(of: "--render-preview"), idx + 1 < CommandLine.arguments.count {
            let outputDir = CommandLine.arguments[idx + 1]
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                PreviewRenderer.renderAll(to: outputDir)
            }
            return
        }

        let app = NSApplication.shared
        let delegate = TokenPulseAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Custom borderless floating NSPanel that accepts key events and renders the razor-sharp
/// TokenPulse accent-bordered popup directly under the macOS menu bar icon (no grey NSPopover chrome!).
final class TokenPulsePanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let handler = onKeyEvent, handler(event) {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class TokenPulseAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var viewModel: AgentsViewModel!
    private var statusItem: NSStatusItem!
    private var panel: TokenPulsePanel!
    private var hostingController: NSHostingController<AnyView>?
    private var cancellables: Set<AnyCancellable> = []
    private var globalClickMonitor: Any?
    private var toggleHotKeyRef: EventHotKeyRef?
    private var launchHotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var lastTitle: String = ""
    private var lastAlarming: Bool? = nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        viewModel = AgentsViewModel(coordinator: UsageCoordinator(), autoStart: true)
        setupStatusBar()
        setupFloatingPanel()
        installHotKeyHandler()
        syncGlobalHotKeys()

        Publishers.CombineLatest3(viewModel.$records, viewModel.$settings, viewModel.$now)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.updateStatusBarAppearance()
                self?.resizePanelToFit()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(viewModel.$settings, viewModel.$isRecordingHotKey)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.syncGlobalHotKeys()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(viewModel.$activePage, viewModel.$expandedProviderId)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.resizePanelToFit()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(viewModel.$installing, viewModel.$hasLoaded)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.resizePanelToFit()
                }
            }
            .store(in: &cancellables)

        updateStatusBarAppearance()

        if CommandLine.arguments.contains("--open") || !UserDefaults.standard.bool(forKey: "TokenPulseLaunchedOnce") {
            UserDefaults.standard.set(true, forKey: "TokenPulseLaunchedOnce")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.showPanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        unregisterGlobalHotKeys()
        if let handler = hotKeyHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    // MARK: - Status Bar

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func updateStatusBarAppearance() {
        guard let button = statusItem?.button else { return }
        let alarming = viewModel.isAnyAlarming
        let label = viewModel.menuBarLabel
        let formatted = label.isEmpty ? "" : " \(label)"

        if lastAlarming != alarming {
            let tint: NSColor? = alarming ? viewModel.theme.urgent.nsColor : nil
            button.image = MenuBarIconFactory.robotImage(size: 16, tint: tint)
            lastAlarming = alarming
        }

        if lastTitle != formatted {
            button.title = formatted
            button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            lastTitle = formatted
        }
    }

    @objc private func statusItemClicked(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
            return
        }
        togglePanel()
    }

    private func showContextMenu() {
        let l10n = viewModel.l10n
        let menu = NSMenu()
        let toggleHint = viewModel.settings.togglePanelHotKey.enabled ? " (\(viewModel.settings.togglePanelHotKey.displayString))" : ""
        let launchHint = viewModel.settings.launchDefaultAgentHotKey.enabled ? " (\(viewModel.settings.launchDefaultAgentHotKey.displayString))" : ""
        menu.addItem(NSMenuItem(title: l10n.menuOpenPanel(toggleHint), action: #selector(menuOpenPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: l10n.menuLaunchDefault(viewModel.defaultProvider.displayName, hint: launchHint), action: #selector(menuLaunchDefaultAgent), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: l10n.menuRefreshNow, action: #selector(menuRefreshNow), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: l10n.menuBreakdown, action: #selector(menuOpenBreakdown), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: l10n.menuSwitchTheme, action: #selector(menuOpenThemes), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: l10n.menuQuit, action: #selector(menuQuit), keyEquivalent: "q"))
        for item in menu.items { item.target = self }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenPanel() { showPanel() }
    @objc private func menuLaunchDefaultAgent() {
        hidePanel()
        viewModel.launchDefaultAgent()
    }
    @objc private func menuRefreshNow() { viewModel.refreshNow() }
    @objc private func menuOpenBreakdown() {
        viewModel.openBreakdown(for: nil)
        showPanel()
    }
    @objc private func menuOpenThemes() {
        viewModel.activePage = .themes
        showPanel()
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Floating TokenPulse Panel

    private func setupFloatingPanel() {
        let p = TokenPulsePanel(
            contentRect: NSRect(x: 0, y: 0, width: PulseStyle.panelWidth, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.delegate = self

        let rootView = AgentsPanelView(
            viewModel: viewModel,
            onClose: { [weak self] in self?.hidePanel() },
            onQuit: { NSApp.terminate(nil) }
        )
        let host = NSHostingController(rootView: AnyView(rootView))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = host
        self.hostingController = host

        p.onKeyEvent = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        self.panel = p
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        // While recording a global shortcut, let the shortcut recorder monitor handle the keystroke
        if viewModel.isRecordingHotKey {
            return false
        }

        // Never hijack typing inside text fields (e.g. Claude token SecureField)
        if panel.firstResponder is NSTextView {
            if event.keyCode == 53 {
                panel.makeFirstResponder(nil)
                return true
            }
            return false
        }

        // Escape closes subviews first, then closes panel
        if event.keyCode == 53 {
            if viewModel.activePage != .index {
                viewModel.activePage = .index
            } else {
                hidePanel()
            }
            return true
        }

        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if chars == "r" && event.modifierFlags.intersection([.command, .control, .option]).isEmpty && viewModel.activePage != .settings {
            viewModel.refreshNow()
            return true
        }

        if viewModel.activePage == .index {
            // Number keys highlight a provider
            if let num = Int(chars), num >= 1, num <= viewModel.records.count {
                viewModel.highlightedIndex = num - 1
                return true
            }
            // Ctrl+Up / Ctrl+Down reorders highlighted provider
            if event.modifierFlags.contains(.control), let idx = viewModel.highlightedIndex, idx < viewModel.records.count {
                if event.keyCode == 126 { // Up
                    viewModel.moveProvider(id: viewModel.records[idx].id, delta: -1)
                    return true
                }
                if event.keyCode == 125 { // Down
                    viewModel.moveProvider(id: viewModel.records[idx].id, delta: 1)
                    return true
                }
            }
            // Up / Down moves highlight
            if event.keyCode == 126 { // Up
                let cur = viewModel.highlightedIndex ?? viewModel.records.count
                viewModel.highlightedIndex = max(0, cur - 1)
                return true
            }
            if event.keyCode == 125 { // Down
                let cur = viewModel.highlightedIndex ?? -1
                viewModel.highlightedIndex = min(max(0, viewModel.records.count - 1), cur + 1)
                return true
            }
            // Enter toggles breakdown drawer or launches highlighted provider
            if event.keyCode == 36, let idx = viewModel.highlightedIndex, idx < viewModel.records.count {
                viewModel.toggleExpanded(viewModel.records[idx].id)
                return true
            }
        }
        return false
    }

    func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        resizePanelToFit()
        positionPanelUnderStatusItem()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        viewModel.panelOpened()

        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hidePanel()
                }
            }
        }
    }

    func hidePanel() {
        panel.orderOut(nil)
        viewModel.panelClosed()
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    private func resizePanelToFit() {
        guard let host = hostingController else { return }
        host.view.layoutSubtreeIfNeeded()
        let fitting = host.sizeThatFits(in: NSSize(width: PulseStyle.panelWidth, height: 740))
        let targetH = max(240, min(740, ceil(fitting.height)))
        let currentFrame = panel.frame
        if abs(currentFrame.height - targetH) > 1 || abs(currentFrame.width - PulseStyle.panelWidth) > 1 {
            let newY = currentFrame.maxY - targetH
            panel.setFrame(NSRect(x: currentFrame.minX, y: newY, width: PulseStyle.panelWidth, height: targetH), display: true)
        }
    }

    private func positionPanelUnderStatusItem() {
        let panelSize = panel.frame.size
        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = visibleFrame.maxX - panelSize.width - 8
        var y = visibleFrame.maxY - panelSize.height - 6

        if let button = statusItem.button, let btnWindow = button.window {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let desiredX = btnRect.midX - panelSize.width / 2
            x = max(visibleFrame.minX + 8, min(visibleFrame.maxX - panelSize.width - 8, desiredX))
            y = btnRect.minY - panelSize.height - 6
        }

        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    // MARK: - Global Hotkeys (Carbon RegisterEventHotKey — no Accessibility permission required)

    private func installHotKeyHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }
                let delegate = Unmanaged<TokenPulseAppDelegate>.fromOpaque(userData).takeUnretainedValue()
                let triggeredId = hotKeyID.id
                Task { @MainActor in
                    switch triggeredId {
                    case 1:
                        delegate.togglePanel()
                    case 2:
                        delegate.hidePanel()
                        delegate.viewModel.launchDefaultAgent()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &hotKeyHandlerRef
        )
    }

    private func unregisterGlobalHotKeys() {
        if let hk = toggleHotKeyRef {
            UnregisterEventHotKey(hk)
            toggleHotKeyRef = nil
        }
        if let hk = launchHotKeyRef {
            UnregisterEventHotKey(hk)
            launchHotKeyRef = nil
        }
    }

    private func syncGlobalHotKeys() {
        unregisterGlobalHotKeys()
        // Pause global hotkeys while the user is actively recording a new key combo
        guard !viewModel.isRecordingHotKey else { return }

        let sig = OSType(0x54504C53) // 'TPLS'
        let toggle = viewModel.settings.togglePanelHotKey
        if toggle.enabled {
            let id1 = EventHotKeyID(signature: sig, id: 1)
            RegisterEventHotKey(toggle.keyCode, toggle.modifiers, id1, GetApplicationEventTarget(), 0, &toggleHotKeyRef)
        }

        let launch = viewModel.settings.launchDefaultAgentHotKey
        if launch.enabled {
            let id2 = EventHotKeyID(signature: sig, id: 2)
            RegisterEventHotKey(launch.keyCode, launch.modifiers, id2, GetApplicationEventTarget(), 0, &launchHotKeyRef)
        }
    }
}

// MARK: - Visual Verification Screenshot Renderer

@MainActor
enum PreviewRenderer {
    static func renderAll(to dirPath: String) {
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let vm = AgentsViewModel(coordinator: UsageCoordinator(), autoStart: false)
        let now = Date()
        let recent = PulseFormatting.recentLocalDateStrings(days: 7, referenceDate: now)

        // Always render sample data and default settings: these images are published in the README,
        // so they must never contain the real account names or usage cached on this Mac.
        vm.settings = AppSettings()
        vm.records = [
            UsageRecord(
                id: "claude", name: "Claude", ready: true, hasLocalStats: true,
                tierLabel: "Max 20x", accountName: "user@example.com",
                limits: [
                    LimitWindow(label: "Session (5-hour)", title: "Session", percent: 0.28, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(4 * 3600 + 9 * 60))),
                    LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: 0.44, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(3 * 86400 + 3 * 3600))),
                    LimitWindow(label: "Opus Weekly", title: "Opus Weekly", percent: 0.18, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(3 * 86400 + 3 * 3600)))
                ],
                todayPrompts: 38, todaySessions: 5, todayTotalTokens: 1_840_000,
                recentDays: zip(recent, [420_000, 1_120_000, 890_000, 2_450_000, 1_680_000, 3_100_000, 1_840_000]).map { DailyTokens(date: $0, messageCount: $1) },
                totalPrompts: 412, totalSessions: 49, activeDays: 19,
                modelUsage: [
                    "claude-opus-5-6": TokenBucket(inputTokens: 1_450_000, outputTokens: 620_000, cacheReadInputTokens: 6_800_000, cacheCreationInputTokens: 980_000),
                    "claude-sonnet-5-6": TokenBucket(inputTokens: 620_000, outputTokens: 280_000, cacheReadInputTokens: 1_900_000, cacheCreationInputTokens: 210_000)
                ]
            ),
            UsageRecord(
                id: "agy", name: "Antigravity", ready: true, hasLocalStats: true,
                tierLabel: "Pro", accountName: "user@example.com",
                limits: [
                    LimitWindow(label: "Session (5-hour)", title: "Session", percent: 0.19, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(2 * 3600 + 39 * 60))),
                    LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: 0.34, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(5 * 86400 + 8 * 3600)))
                ],
                todayPrompts: 24, todaySessions: 4, todayTotalTokens: 2_310_000,
                recentDays: zip(recent, [310_000, 640_000, 1_420_000, 980_000, 2_100_000, 1_750_000, 2_310_000]).map { DailyTokens(date: $0, messageCount: $1) },
                totalPrompts: 285, totalSessions: 32, activeDays: 14,
                modelUsage: [
                    "gemini-3-pro": TokenBucket(inputTokens: 2_100_000, outputTokens: 740_000, cacheReadInputTokens: 4_900_000, cacheCreationInputTokens: 320_000),
                    "gemini-3-flash": TokenBucket(inputTokens: 490_000, outputTokens: 190_000, cacheReadInputTokens: 820_000, cacheCreationInputTokens: 40_000)
                ]
            ),
            UsageRecord(
                id: "codex", name: "Codex", ready: true, hasLocalStats: true,
                tierLabel: "Plus", accountName: "user@example.com",
                limits: [
                    LimitWindow(label: "Session (5-hour)", title: "Session", percent: 0.52, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(3 * 3600 + 18 * 60))),
                    LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: 0.27, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(4 * 86400 + 11 * 3600)))
                ],
                todayPrompts: 19, todaySessions: 3, todayTotalTokens: 960_000,
                recentDays: zip(recent, [180_000, 520_000, 410_000, 1_190_000, 740_000, 1_050_000, 960_000]).map { DailyTokens(date: $0, messageCount: $1) },
                totalPrompts: 176, totalSessions: 21, activeDays: 11,
                modelUsage: [
                    "gpt-5.3-codex": TokenBucket(inputTokens: 980_000, outputTokens: 410_000, cacheReadInputTokens: 2_600_000, cacheCreationInputTokens: 0)
                ]
            )
        ]
        vm.shownPhrase = vm.summaryPhrases.first ?? "24.8M tokens this week"

        func saveSnapshot(name: String, page: PanelPage, themeId: String = "tokyo-night", lang: AppLanguage = .en) {
            vm.activePage = page
            vm.settings.themeId = themeId
            vm.settings.language = lang
            vm.shownPhrase = vm.summaryPhrases.first ?? ""
            let style = vm.style
            let base = AgentsPanelView(viewModel: vm, onClose: {}, onQuit: {})
            let renderView = base.panelBody(style: style)
                .frame(width: PulseStyle.panelWidth)
                .background(style.background)
                .overlay(
                    Rectangle()
                        .strokeBorder(style.accent, lineWidth: PulseStyle.borderWidth)
                )
                .preferredColorScheme(vm.theme.isLight ? .light : .dark)
            let renderer = ImageRenderer(content: renderView)
            renderer.scale = 2.0
            if let cgImage = renderer.cgImage {
                let rep = NSBitmapImageRep(cgImage: cgImage)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("\(name).png"))
                }
            }
        }

        saveSnapshot(name: "panel", page: .index)
        saveSnapshot(name: "breakdown", page: .breakdown)
        saveSnapshot(name: "themes", page: .themes)
        saveSnapshot(name: "settings", page: .settings)
        saveSnapshot(name: "panel-catppuccin", page: .index, themeId: "catppuccin")
        saveSnapshot(name: "panel-gruvbox", page: .index, themeId: "gruvbox")
        saveSnapshot(name: "panel-rose-pine-dawn", page: .index, themeId: "rose-pine")
        saveSnapshot(name: "panel-pt-br", page: .index, lang: .ptBR)

        vm.settings.latestKnownVersion = "99.0.0"
        saveSnapshot(name: "panel-update", page: .index)
        vm.settings.latestKnownVersion = ""

        saveSnapshot(name: "add", page: .add)
        vm.activePage = .add
        vm.installing = .grok
        saveSnapshot(name: "add-install", page: .add)
        saveSnapshot(name: "add-install-pt-br", page: .add, lang: .ptBR)

        // Also render a signed-out state preview (1 signed-in + 2 signed-out providers)
        let savedRecords = vm.records
        vm.records = savedRecords.map { rec in
            if rec.id == "agy" || rec.id == "codex" {
                var copy = rec
                copy.tierLabel = ""
                copy.accountName = ""
                copy.limits = []
                copy.usageStatusText = "Waiting for auth"
                copy.authHelpText = copy.providerID?.defaultAuthHelp ?? ""
                copy.ready = true
                return copy
            }
            return rec
        }
        saveSnapshot(name: "panel-signed-out", page: .index)

        vm.hasLoaded = true
        vm.records = []
        saveSnapshot(name: "first-run", page: .index)

        vm.records = savedRecords + [
            UsageRecord(
                id: "grok", name: "Grok", ready: true, tierLabel: "SuperGrok", accountName: "user@example.com",
                limits: [LimitWindow(label: "Weekly", percent: 0.61, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(2 * 86400 + 6 * 3600)))]
            ),
            UsageRecord(
                id: "kimi", name: "Kimi", ready: true,
                limits: [
                    LimitWindow(label: "Session", percent: 0.12, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(3600 + 22 * 60))),
                    LimitWindow(label: "Weekly", percent: 0.38, resetsAt: PulseFormatting.iso8601Now(now.addingTimeInterval(6 * 86400 + 2 * 3600)))
                ]
            )
        ]
        saveSnapshot(name: "panel-all", page: .index)
        vm.expandedProviderId = "kimi"
        saveSnapshot(name: "panel-expanded-pt-br", page: .index, lang: .ptBR)
        vm.expandedProviderId = nil
        vm.records = savedRecords
    }
}
