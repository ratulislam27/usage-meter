import Foundation

/// Between the steps of one job a tool can look finished, or look like it is asking, for a moment.
/// A job counts as finished only after it has stayed quiet, and as needing input only if the
/// question is still there a few seconds later. Until then it keeps showing what it showed before.
struct Settler {
    static let finishedAfter: TimeInterval = 10
    static let askingAfter: TimeInterval = 3

    private var shown: [String: AgentState] = [:]
    private var waiting: [String: Date] = [:]

    mutating func settle(_ found: [AgentSession], now: Date = Date()) -> [AgentSession] {
        var next: [String: AgentState] = [:]
        var stillWaiting: [String: Date] = [:]
        let result = found.map { session -> AgentSession in
            var session = session
            if let before = shown[session.id], let delay = Self.delay(from: before, to: session.state) {
                let since = waiting[session.id] ?? now
                if now.timeIntervalSince(since) < delay {
                    stillWaiting[session.id] = since
                    session.state = before
                }
            }
            next[session.id] = session.state
            return session
        }
        shown = next
        waiting = stillWaiting
        return result
    }

    /// How long a change must last before it is believed. Nil means at once.
    private static func delay(from before: AgentState, to after: AgentState) -> TimeInterval? {
        switch (before, after) {
        case (.working, .idle), (.working, .done), (.needsInput, .idle), (.needsInput, .done):
            return finishedAfter
        case (.idle, .needsInput), (.done, .needsInput), (.working, .needsInput):
            return askingAfter
        default:
            return nil
        }
    }
}
