import AppKit

/// The short sound for each alert: one for a finished job, another for a waiting question.
enum Chime: String {
    case done = "Glass"
    case input = "Ping"

    func play() { NSSound(named: rawValue)?.play() }

    func headline(for provider: Provider) -> String {
        self == .done ? "\(provider.title) is done" : "\(provider.title) needs your input"
    }
}
