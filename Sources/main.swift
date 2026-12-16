import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate,
    UNUserNotificationCenterDelegate {
    private let store = Store()
    private var widget: WidgetController!
    private var notch: NotchController!
    private var dock: DockIcon!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var settings: Settings { store.settings }
    private var dockWatch: AnyCancellable?
    private var bounce: Int?
    private var welcomeWindow: NSWindow?
    private var welcomeModel: WelcomeModel?
    private var started = false
    private var choicesMade = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        replaceOlderCopies()
        UNUserNotificationCenter.current().delegate = self
        widget = WidgetController(store: store) { [weak self] in self?.openSettings() }
        notch = NotchController(store: store) { [weak self] in self?.openSettings() }
        dock = DockIcon(store: store)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "gauge.medium", accessibilityDescription: "Usage Meter")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        widget.panel.onRightClick = { [weak self] event in
            guard let view = self?.widget.panel.contentView else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
        notch.panel.onRightClick = { [weak self] event in
            guard let view = self?.notch.panel.contentView else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }

        NSApp.mainMenu = mainMenu()
        settings.onWidgetVisibilityChange = { [weak self] in
            self?.widget.applyVisibility()
            self?.notch.applyVisibility()
        }
        settings.onDockChange = { [weak self] in self?.applyDockVisibility() }
        store.onAlert = { [weak self] session in
            self?.bounceDock(for: session)
            self?.notch.pulse(session)
        }
        dockWatch = store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshDock() }
        settings.applyPendingLogin()
        let testing = ["--snapshot", "--clicktest"].contains(where: CommandLine.arguments.contains)
        if (!settings.welcomed && !testing) || CommandLine.arguments.contains("--welcome") {
            showWelcome()
        } else {
            begin()
        }
        developmentChecks()
    }

    /// Shows the meter and starts watching.
    private func begin() {
        widget.applyVisibility()
        notch.applyVisibility()
        applyDockVisibility()
        if !started {
            started = true
            settings.confirmNotifications()
            store.start()
        }
    }

    // MARK: Welcome

    private func showWelcome() {
        if welcomeWindow == nil {
            let model = WelcomeModel(settings: settings)
            let view = WelcomeView(model: model) { [weak self] in self?.finishWelcome() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.title = "Welcome to Usage Meter"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            welcomeWindow = window
            welcomeModel = model
            model.checkTools()
        }
        // A normal app while the welcome screen is up, so it is easy to find.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    private func finishWelcome() {
        guard let model = welcomeModel else { return }
        model.error = nil
        settings.showWidget = model.floating
        settings.showDock = model.dock
        settings.dockLimit = model.dockLimit
        settings.sound = model.sound
        settings.setNotifications(model.notify)
        choicesMade = true
        // A copy running from a temporary place asks again once it is installed.
        if !Settings.isTranslocated { settings.welcomed = true }

        if Settings.isInstalled {
            if model.openAtLogin != settings.opensAtLogin { settings.setOpensAtLogin(model.openAtLogin) }
        } else if model.install && !Settings.isTranslocated {
            settings.requestLoginAfterInstall(model.openAtLogin)
            do {
                let app = try Installer.install()
                Installer.relaunch(app) { model.error = "Installed, but could not open it. Open it from Applications." }
            } catch {
                model.error = "Could not install. Drag Usage Meter into Applications in Finder instead."
            }
            return
        }
        welcomeWindow?.close()
    }

    /// Closing the first-launch screen without choosing quits, so nothing is picked for the user.
    func windowWillClose(_ notification: Notification) {
        guard settings.welcomed || choicesMade else { return NSApp.terminate(nil) }
        welcomeWindow = nil
        welcomeModel = nil
        DispatchQueue.main.async {
            self.begin()
            // Leave the welcome screen's temporary Dock icon behind if it is not wanted.
            if !self.settings.showDock { NSApp.setActivationPolicy(.accessory) }
        }
    }

    /// Banners show even while one of our own windows is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        done([.banner])
    }

    /// Only one widget at a time: the copy opened last wins.
    private func replaceOlderCopies() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: id)
        where other != .current {
            other.terminate()
        }
    }

    // MARK: Dock

    private func applyDockVisibility() {
        if welcomeWindow != nil { return }
        let policy: NSApplication.ActivationPolicy = settings.showDock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return refreshDock() }
        NSApp.setActivationPolicy(policy)
        dock.reset()
        refreshDock()
        // Changing policy sends open windows to the back.
        if settingsWindow?.isVisible == true {
            DispatchQueue.main.async { self.openSettings() }
        }
    }

    private func refreshDock() {
        guard started, settings.showDock else { return }
        dock.update()
        if let request = bounce, !store.providers.contains(where: { store.state(of: $0) == .needsInput }) {
            NSApp.cancelUserAttentionRequest(request)
            bounce = nil
        }
    }

    private func bounceDock(for session: AgentSession) {
        guard settings.showDock, settings.bounceDock else { return }
        if session.state == .needsInput {
            bounce = NSApp.requestUserAttention(.criticalRequest)
        } else {
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// A click on the Dock icon shows the details. Without a Dock icon, opening the app shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if welcomeWindow != nil {
            showWelcome()
        } else if settings.showDock && settingsWindow?.isVisible != true {
            widget.togglePeek(at: NSEvent.mouseLocation)
        } else {
            openSettings()
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for provider in store.providers {
            let limits = (store.usage[provider]?.windows ?? [])
                .map { "\($0.label) \(Int($0.percent.rounded()))% used" }
            let line = ([store.state(of: provider).label] + limits).joined(separator: " · ")
            menu.addItem(withTitle: "\(provider.title): \(line)", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        add("Show Details", #selector(showDetailsFromDock), to: menu)
        add("Refresh Usage", #selector(refresh), to: menu)
        add("Settings…", #selector(openSettings), to: menu)
        return menu
    }

    @objc private func showDetailsFromDock() {
        widget.togglePeek(at: NSEvent.mouseLocation)
    }

    // MARK: Menus

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// Shown at the top of the screen while the app has a Dock icon and is in front.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        add("Settings…", #selector(openSettings), to: app, key: ",")
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(.separator())
        add("Quit Usage Meter", #selector(quit), to: app, key: "q")
        let holder = NSMenuItem()
        holder.submenu = app
        main.addItem(holder)
        return main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("Floating Bar", #selector(toggleWidget), to: menu).state = settings.showWidget ? .on : .off
        add("Dock Icon", #selector(toggleDock), to: menu).state = settings.showDock ? .on : .off
        menu.addItem(.separator())
        if settings.showsFloating {
            add(store.expanded ? "Collapse" : "Show Details", #selector(toggleDetails), to: menu)
        }
        add("Refresh Usage", #selector(refresh), to: menu, key: "r")
        add("Settings…", #selector(openSettings), to: menu, key: ",")
        menu.addItem(.separator())
        add("Quit Usage Meter", #selector(quit), to: menu, key: "q")
    }

    @objc private func toggleWidget() { settings.showWidget.toggle() }
    @objc private func toggleDock() { settings.showDock.toggle() }
    @objc private func toggleDetails() { store.expanded.toggle() }
    @objc private func refresh() { store.refreshUsage() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openSettings() {
        settings.refreshLoginStatus()
        if settingsWindow == nil {
            let view = SettingsView(
                settings: settings,
                resetPosition: { [weak self] in self?.widget.resetPosition() },
                showWelcome: { [weak self] in self?.showWelcome() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Usage Meter Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Development

    private func developmentChecks() {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--snapshot-welcome"), args.count > flag + 1 {
            snapshotWelcome(into: URL(fileURLWithPath: args[flag + 1]))
        }
        if let flag = args.firstIndex(of: "--snapshot"), args.count > flag + 1 {
            snapshot(into: URL(fileURLWithPath: args[flag + 1]))
        }
        if args.contains("--clicktest") {
            ClickTest(store: store, panel: widget.panel, notch: notch, settingsShown: { [weak self] in
                self?.settingsWindow?.isVisible == true
            }, peek: { [weak self] in self?.widget.togglePeek(at: $0) }).run()
        }
    }

    /// `--snapshot-welcome <folder>` saves each page of the welcome screen, then quits.
    private func snapshotWelcome(into folder: URL) {
        func save(_ page: Int) {
            guard page < 3 else { return NSApp.terminate(nil) }
            welcomeModel?.page = page
            if page == 2 { welcomeModel?.floating = true; welcomeModel?.dock = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                if let view = welcomeWindow?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("welcome\(page + 1).png"))
                }
                save(page + 1)
            }
        }
        if welcomeWindow == nil { showWelcome() }
        welcomeWindow?.appearance = NSAppearance(named: .aqua)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { save(0) }
    }

    /// `--snapshot <folder>` saves pictures of the widget, Dock icon and Settings, then quits.
    private func snapshot(into folder: URL) {
        func write(_ rep: NSBitmapImageRep, _ name: String) {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent(name))
        }
        func save(_ view: NSView?, _ name: String) {
            guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            view.subviews.first.map { $0.cacheDisplay(in: $0.bounds, to: rep) }
            write(rep, name)
        }
        func after(_ seconds: Double, _ work: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
        after(15) { [self] in
            save(widget.panel.contentView, "compact.png")
            if let data = dock.image()?.tiffRepresentation, let rep = NSBitmapImageRep(data: data) {
                write(rep, "dock.png")
            }
            NotchController.picture(store: store, expanded: false, pulse: nil).map { write($0, "notch.png") }
            if let session = store.sessions.first ?? Store.sample().sessions.first {
                var asking = session
                asking.state = .needsInput
                NotchController.picture(store: store, expanded: false, pulse: asking)
                    .map { write($0, "notch-pulse.png") }
            }
            store.expanded = true
            after(2) { [self] in
                NotchController.picture(store: store, expanded: true, pulse: nil).map { write($0, "notch-expanded.png") }
                save(widget.panel.contentView, "expanded.png")
                store.expanded = false
                openSettings()
                after(2) { [self] in
                    if let view = settingsWindow?.contentView,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        write(rep, "settings.png")
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

// Prints what the app currently detects, for troubleshooting.
if CommandLine.arguments.contains("--diagnose") {
    let found = ClaudeSource().sessions(acknowledged: .distantPast)
        + CodexSource().sessions(acknowledged: .distantPast)
    print("Open at login: \(SMAppService.mainApp.status == .enabled ? "on" : "off")")
    print("Sessions:")
    for s in found { print("  \(s.provider.title)  \(s.state.label)  \(s.folder)") }
    for (provider, usage) in [(Provider.claude, ClaudeSource.usage()), (.codex, CodexSource.usage())] {
        print("\(provider.title) usage:")
        for w in usage.windows { print("  \(w.label): \(w.percent)%  resets \(w.resets ?? "-")") }
        if let error = usage.error { print("  \(error)") }
    }
    exit(0)
}

let app = NSApplication.shared

if let flag = CommandLine.arguments.firstIndex(of: "--render-guide"), CommandLine.arguments.count > flag + 1 {
    let file = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    exit(MainActor.assumeIsolated { Guide.write(to: file) } ? 0 : 1)
}
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
