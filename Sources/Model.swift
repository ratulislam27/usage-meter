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

    var isWeekly: Bool { label.hasPrefix("Weekly") }
}

struct ProviderUsage: Equatable {
    var windows: [UsageWindow] = []
    var updated: Date?
    var error: String?
}
