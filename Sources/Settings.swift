import Foundation
import ServiceManagement
import UserNotifications

/// Which limit the Dock icon shows.
enum DockLimit: String {
    case session, weekly
}

/// Where the always-visible meter lives.
enum WidgetStyle: String {
    /// A small bar the user can drag anywhere.
    case floating
    /// Around the camera notch, on Macs that have one.
    case notch
}

/// What opens the details below the notch.
enum NotchOpening: String {
    /// Resting the pointer on the meter.
    case hover
    /// Clicking anywhere on the meter.
    case click
}

/// The unit the user counts the refresh interval in.
enum RefreshUnit: String, CaseIterable {
    case seconds, minutes

    /// Each check starts Claude Code or Codex, so very short intervals are not offered.
    var range: ClosedRange<Int> { self == .seconds ? 15...300 : 1...120 }
    var step: Int { self == .seconds ? 5 : 1 }
    var factor: Int { self == .seconds ? 1 : 60 }
}

/// The user's choices, saved between launches.
final class Settings: ObservableObject {
    private static let defaults = UserDefaults.standard

    private static func read(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private static func isSetUp(_ provider: Provider) -> Bool {
        FileManager.default.fileExists(
            atPath: Paths.home.appendingPathComponent(".\(provider.rawValue)").path)
    }

    var onProvidersChange: () -> Void = {}
    var onWidgetVisibilityChange: () -> Void = {}
    var onDockChange: () -> Void = {}

    @Published var showClaude = read("showClaude", isSetUp(.claude) || !isSetUp(.codex)) {
        didSet { Self.defaults.set(showClaude, forKey: "showClaude"); onProvidersChange() }
    }
    @Published var showCodex = read("showCodex", isSetUp(.codex) || !isSetUp(.claude)) {
        didSet { Self.defaults.set(showCodex, forKey: "showCodex"); onProvidersChange() }
    }
    @Published var showShortLimit = read("showShortLimit", true) {
        didSet { Self.defaults.set(showShortLimit, forKey: "showShortLimit") }
    }
    @Published var showWeeklyLimit = read("showWeeklyLimit", true) {
        didSet { Self.defaults.set(showWeeklyLimit, forKey: "showWeeklyLimit") }
    }
    @Published var showSessions = read("showSessions", true) {
        didSet { Self.defaults.set(showSessions, forKey: "showSessions") }
    }
    @Published var showWidget = read("showWidget", true) {
        didSet { Self.defaults.set(showWidget, forKey: "showWidget"); onWidgetVisibilityChange() }
    }
    @Published var widgetStyle = WidgetStyle(rawValue: defaults.string(forKey: "widgetStyle") ?? "") ?? .floating {
        didSet { Self.defaults.set(widgetStyle.rawValue, forKey: "widgetStyle"); onWidgetVisibilityChange() }
    }
    @Published var notchOpening = NotchOpening(rawValue: defaults.string(forKey: "notchOpening") ?? "") ?? .hover {
        didSet { Self.defaults.set(notchOpening.rawValue, forKey: "notchOpening") }
    }
    @Published var showDock = read("showDock", true) {
        didSet { Self.defaults.set(showDock, forKey: "showDock"); onDockChange() }
    }
    @Published var dockLimit = DockLimit(rawValue: defaults.string(forKey: "dockLimit") ?? "") ?? .session {
        didSet { Self.defaults.set(dockLimit.rawValue, forKey: "dockLimit") }
    }
    @Published var refreshUnit = RefreshUnit(rawValue: defaults.string(forKey: "refreshUnit") ?? "") ?? .minutes {
        didSet {
            Self.defaults.set(refreshUnit.rawValue, forKey: "refreshUnit")
            // Keep the same length of time, as near as the new unit allows.
            guard oldValue != refreshUnit else { return }
            let seconds = refreshAmount * oldValue.factor
            let converted = Int((Double(seconds) / Double(refreshUnit.factor)).rounded(.up))
            refreshAmount = converted
        }
    }
    @Published var refreshAmount = defaults.object(forKey: "refreshAmount") as? Int ?? 2 {
        didSet {
            // Assigning here does not call didSet again.
            let clamped = min(max(refreshAmount, refreshUnit.range.lowerBound), refreshUnit.range.upperBound)
            if clamped != refreshAmount { refreshAmount = clamped }
            Self.defaults.set(clamped, forKey: "refreshAmount")
        }
    }

    /// How often usage figures are checked, in seconds.
    var refreshInterval: TimeInterval {
        let unit = refreshUnit
        let amount = min(max(refreshAmount, unit.range.lowerBound), unit.range.upperBound)
        return TimeInterval(amount * unit.factor)
    }

    @Published var bounceDock = read("bounceDock", true) {
        didSet { Self.defaults.set(bounceDock, forKey: "bounceDock") }
    }
    @Published var sound = read("sound", true) {
        didSet { Self.defaults.set(sound, forKey: "sound") }
    }
    @Published private(set) var notifications = read("notifications", true) {
        didSet { Self.defaults.set(notifications, forKey: "notifications") }
    }
    @Published private(set) var notificationsRefused = false
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var loginError: String?

    var providers: [Provider] {
        Provider.allCases.filter { $0 == .claude ? showClaude : showCodex }
    }

    /// Whether the small floating bar includes this limit.
    func shows(_ window: UsageWindow) -> Bool {
        window.isWeekly ? showWeeklyLimit : showShortLimit
    }

    func setNotifications(_ on: Bool) {
        notificationsRefused = false
        // Saved before macOS answers, so the choice survives the app restarting to install itself.
        notifications = on
        guard on else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            DispatchQueue.main.async {
                self.notifications = granted
                self.notificationsRefused = !granted
            }
        }
    }

    /// Asks macOS for permission if banners are wanted. It only prompts the first time.
    func confirmNotifications() {
        if notifications { setNotifications(true) }
    }

    // MARK: Open at login

    static var isInstalled: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/") || path.hasPrefix(Paths.home.path + "/Applications/")
    }

    static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    var opensAtLogin: Bool { loginStatus == .enabled || loginStatus == .requiresApproval }

    func setOpensAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = "Could not change this. Move Usage Meter to Applications and try again."
        }
        refreshLoginStatus()
    }

    func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    /// The welcome screen asked for this before the app was moved into Applications.
    func applyPendingLogin() {
        guard Self.isInstalled, Self.defaults.bool(forKey: "loginRequested") else { return }
        Self.defaults.removeObject(forKey: "loginRequested")
        setOpensAtLogin(true)
    }

    var welcomed: Bool {
        get { Self.defaults.bool(forKey: "welcomed") }
        set { Self.defaults.set(newValue, forKey: "welcomed") }
    }

    func requestLoginAfterInstall(_ wanted: Bool) {
        Self.defaults.set(wanted, forKey: "loginRequested")
    }
}
