import AppKit
import Combine
import UserNotifications

final class Store: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var usage: [Provider: ProviderUsage] = [:]
    @Published private(set) var refreshing: Set<Provider> = []
    /// Moves on each minute while a limit is used up, so the countdowns redraw.
    @Published private(set) var minute = 0
    @Published var expanded = false {
        didSet {
            guard oldValue != expanded else { return }
            acknowledge()
            if expanded && !isSample { providers.forEach { refreshUsage($0, olderThan: 15) } }
        }
    }

    let settings = Settings()

    private var isSample = false
    var providers: [Provider] { isSample ? Provider.allCases : settings.providers }
    private var settingsWatch: AnyCancellable?
    var onAlert: (AgentSession) -> Void = { _ in }

    init() {
        // Views watch the store, so pass settings changes through to them.
        settingsWatch = settings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        settings.onProvidersChange = { [weak self] in
            guard let self else { return }
            self.scan()
            self.providers.filter { self.usage[$0] == nil }
                .forEach { self.refreshUsage($0, olderThan: 0) }
        }
    }

    /// Made-up figures for the welcome screen and guide.
    static func sample() -> Store {
        let store = Store()
        store.isSample = true
        func windows(_ session: Double, _ week: Double) -> ProviderUsage {
            ProviderUsage(windows: [
                UsageWindow(label: "5-hour", percent: session, resets: "2:00 PM"),
                UsageWindow(label: "Weekly", percent: week, resets: "Friday 7:00 PM"),
            ])
        }
        store.usage = [.claude: windows(32, 61), .codex: windows(12, 48)]
        store.sessions = [
            AgentSession(id: "a", provider: .claude, title: "Website redesign", folder: "website",
                         state: .working, since: Date()),
            AgentSession(id: "b", provider: .codex, title: "Fix sign-in bug", folder: "app",
                         state: .done, since: Date()),
        ]
        return store
    }

    private let claude = ClaudeSource()
    private let codex = CodexSource()
    private let queue = DispatchQueue(label: "usagemeter.status", qos: .utility)
    private var timer: Timer?
    private var wakeWatch: NSObjectProtocol?
    private var acknowledged = Date.distantPast
    private var known: [String: AgentState] = [:]
    private var firstScan = true
    private var settler = Settler()
    private var scanning = false
    private var lastUsageFetch: [Provider: Date] = [:]

    func start() {
        scan()
        refreshUsage()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.scan() }
        // Limits may have reset while the Mac slept.
        wakeWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshUsage() }
    }

    /// How old the figures may get, as chosen in Settings.
    private func maxAge(of provider: Provider) -> TimeInterval {
        settings.refreshInterval
    }

    func state(of provider: Provider) -> AgentState {
        sessions.filter { $0.provider == provider }.map(\.state).max() ?? .idle
    }

    /// Marks finished jobs as seen.
    func acknowledge() {
        acknowledged = Date()
        scan()
    }

    private func scan() {
        if scanning { return }
        scanning = true
        let since = acknowledged
        let shown = providers
        queue.async { [weak self] in
            guard let self else { return }
            let claude = shown.contains(.claude) ? self.claude.sessions(acknowledged: since) : []
            let codex = shown.contains(.codex) ? self.codex.sessions(acknowledged: since) : []
            let live = shown.contains(.codex) ? self.codex.liveUsage : nil
            DispatchQueue.main.async {
                self.scanning = false
                let found = self.settler.settle(claude + codex)
                    .sorted { ($0.state, $0.since) > ($1.state, $1.since) }
                self.announce(found)
                if found != self.sessions { self.sessions = found }
                self.apply(live, to: .codex)
                self.countDown()
                self.providers.forEach { self.refreshUsage($0, olderThan: self.maxAge(of: $0)) }
            }
        }
    }

    private func countDown() {
        let now = Date()
        for provider in providers {
            let full = (usage[provider]?.windows ?? []).filter(\.isFull)
            if full.isEmpty { continue }
            let current = Int(now.timeIntervalSince1970 / 60)
            if current != minute { minute = current }
            // A limit that should be back by now is checked again soon.
            if full.contains(where: { $0.resetsAt.map { $0 <= now } ?? false }) {
                refreshUsage(provider, olderThan: 30)
            }
        }
    }

    /// Takes figures found in a session log, if they are recent and newer than what is shown.
    private func apply(_ live: ProviderUsage?, to provider: Provider) {
        guard let live, let time = live.updated, Date().timeIntervalSince(time) < 600,
              time > usage[provider]?.updated ?? .distantPast
        else { return }
        usage[provider] = live
    }

    private func announce(_ found: [AgentSession]) {
        var next: [String: AgentState] = [:]
        for s in found {
            next[s.id] = s.state
            guard !firstScan, let before = known[s.id], before != s.state else { continue }
            if s.state == .needsInput {
                alert(s, .input)
            } else if s.state == .done && before != .idle {
                alert(s, .done)
            }
            // A job starting or stopping is when the figures move.
            if before == .working || s.state == .working { refreshUsage(s.provider, olderThan: 10) }
        }
        known = next
        firstScan = false
    }

    private func alert(_ session: AgentSession, _ chime: Chime) {
        onAlert(session)
        if settings.sound { chime.play() }
        guard settings.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = chime.headline(for: session.provider)
        content.body = session.title
        // Reusing an identifier would update the old banner quietly, so clear it first.
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [session.id])
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: session.id, content: content, trigger: nil))
    }

    /// For details shown somewhere other than the floating bar, such as the notch.
    func detailsShown() {
        acknowledge()
        if !isSample { providers.forEach { refreshUsage($0, olderThan: 15) } }
    }

    /// When the figures were last checked, for the details footer.
    var updatedText: String {
        if !refreshing.isEmpty { return "Updating…" }
        // Only what is on screen counts. A provider turned off keeps its old figures.
        guard let oldest = providers.compactMap({ usage[$0]?.updated }).min() else { return "" }
        let f = DateFormatter()
        f.timeStyle = .short
        // A check that has failed since an earlier day must not read as today.
        if !Calendar.current.isDateInToday(oldest) {
            f.dateStyle = .medium
            f.doesRelativeDateFormatting = true
        }
        return "Updated \(f.string(from: oldest))"
    }

    /// Turns the floating bar off from the bar itself. The menu bar icon brings it back.
    func hideWidget() {
        settings.showWidget = false
        expanded = false
    }

    func refreshUsage() {
        providers.forEach { refreshUsage($0, olderThan: 0) }
    }

    private func refreshUsage(_ provider: Provider, olderThan age: TimeInterval) {
        if refreshing.contains(provider) { return }
        if let last = lastUsageFetch[provider], Date().timeIntervalSince(last) < age { return }
        refreshing.insert(provider)
        lastUsageFetch[provider] = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fresh = provider == .claude ? ClaudeSource.usage() : CodexSource.usage()
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing.remove(provider)
                // Keep the last good numbers if one check fails.
                if fresh.windows.isEmpty, var old = self.usage[provider], !old.windows.isEmpty {
                    old.error = fresh.error
                    self.usage[provider] = old
                } else {
                    self.usage[provider] = fresh
                }
            }
        }
    }
}
