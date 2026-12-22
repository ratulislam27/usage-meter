import Foundation

enum Provider: String, CaseIterable, Identifiable {
    case claude, codex

    var id: String { rawValue }
    var title: String { self == .claude ? "Claude" : "Codex" }
}

/// Ordered by how much attention it needs: the highest wins when summarising a provider.
enum AgentState: Int, Comparable {
    case idle, done, working, needsInput

    static func < (a: AgentState, b: AgentState) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .done: return "Done"
        case .working: return "Working"
        case .needsInput: return "Needs you"
        }
    }
}

struct AgentSession: Identifiable, Equatable {
    let id: String
    let provider: Provider
    var title: String
    var folder: String
    var state: AgentState
    var since: Date
}

struct UsageWindow: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let percent: Double
    let resets: String?
    var resetsAt: Date?

    var isWeekly: Bool { label.hasPrefix("Weekly") }
    /// An allowance for one model only, which does not stop all work when used up.
    var isScoped: Bool { label.hasPrefix("Weekly ") }
    var isFull: Bool { percent.rounded() >= 100 }
    /// A tag of two or three characters, such as "5h" or "7D".
    var shortLabel: String {
        if isWeekly { return "7D" }
        let count = Int(label.prefix { $0.isNumber }) ?? 1
        return "\(count)\(label.hasSuffix("-day") ? "D" : "h")"
    }

    /// How long the whole window lasts, read from its label.
    private var minutes: Int {
        if isWeekly { return 7 * 24 * 60 }
        let count = Int(label.prefix { $0.isNumber }) ?? 1
        return count * (label.hasSuffix("-day") ? 24 * 60 : 60)
    }

    /// Time until this limit comes back, when it is used up.
    func wait(now: Date = Date()) -> Wait? {
        guard isFull, let resetsAt else { return nil }
        let left = Int((resetsAt.timeIntervalSince(now) / 60).rounded(.up))
        // Longer than the window itself means the reset time was misread or is out of date.
        guard left > 0, left <= minutes + 10 else { return nil }
        return Wait(left: left, total: minutes)
    }
}

/// Whole minutes, so two readings within the same minute compare equal.
struct Wait: Equatable {
    let left: Int
    let total: Int

    /// The larger unit, such as "2h".
    var major: String {
        left >= 1440 ? "\(left / 1440)d" : left >= 60 ? "\(left / 60)h" : "\(left)m"
    }

    /// The smaller unit, such as "14m". None in the last hour.
    var minor: String? {
        left >= 1440 ? "\(left % 1440 / 60)h" : left >= 60 ? "\(left % 60)m" : nil
    }

    var text: String { [major, minor].compactMap { $0 }.joined(separator: " ") }
    /// How much of the window is still to be waited out.
    var fraction: Double { min(Double(left) / Double(total), 1) }
}

struct ProviderUsage: Equatable {
    var windows: [UsageWindow] = []
    var updated: Date?
    var error: String?

    /// How long a failed check may go on showing the last good figures.
    static let staleAfter: TimeInterval = 10 * 60

    /// What to show after a check. A failed one keeps the last good figures, but only briefly:
    /// a limit can be reset at any time, and old figures would go on calling it used up.
    func replacing(_ old: ProviderUsage?, now: Date = Date()) -> ProviderUsage {
        guard windows.isEmpty, var old, !old.windows.isEmpty,
              let updated = old.updated, now.timeIntervalSince(updated) < Self.staleAfter
        else { return self }
        old.error = error
        return old
    }

    /// The longest wait among the used-up limits that stop all work.
    func wait(now: Date = Date()) -> Wait? {
        windows.filter { !$0.isScoped }.compactMap { $0.wait(now: now) }.max { $0.left < $1.left }
    }
}
