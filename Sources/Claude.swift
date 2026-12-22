import Foundation

/// Reads what Claude Code already publishes about itself:
/// live status from ~/.claude/sessions/<pid>.json, and limits from its own `/usage` command.
final class ClaudeSource {
    private let sessionsDir = Paths.home.appendingPathComponent(".claude/sessions")
    private var previous: [String: AgentState] = [:]
    private var doneSince: [String: Date] = [:]

    // MARK: Status

    func sessions(acknowledged: Date) -> [AgentSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        var result: [AgentSession] = []
        var seen: [String: AgentState] = [:]

        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = json["pid"] as? Int,
                  kill(pid_t(pid), 0) == 0 || errno == EPERM,
                  let id = json["sessionId"] as? String
            else { continue }

            let cwd = json["cwd"] as? String ?? ""
            // Our own usage check shows up here too.
            if cwd == Paths.support.path { continue }

            let status = json["status"] as? String ?? "idle"
            let millis = json["statusUpdatedAt"] as? Double ?? json["updatedAt"] as? Double ?? 0
            let changed = Date(timeIntervalSince1970: millis / 1000)

            var state: AgentState
            switch status {
            case "busy", "shell": state = .working
            case "waiting": state = .needsInput
            default: state = .idle
            }

            if state == .idle {
                if previous[id] == .working || previous[id] == .needsInput { doneSince[id] = Date() }
                if let done = doneSince[id], done > acknowledged { state = .done }
            } else {
                doneSince[id] = nil
            }
            seen[id] = state

            let folder = (cwd as NSString).lastPathComponent
            result.append(AgentSession(
                id: id, provider: .claude,
                title: json["name"] as? String ?? folder,
                folder: folder, state: state, since: changed))
        }

        previous = seen
        doneSince = doneSince.filter { seen[$0.key] != nil }
        return result
    }

    // MARK: Usage

    static func executable() -> String? {
        let home = Paths.home.path
        if let found = Paths.firstExecutable(["\(home)/.claude/local/claude"])
            ?? Paths.findTool("claude") { return found }

        // The Claude desktop app keeps its own copy of Claude Code.
        let root = "\(home)/Library/Application Support/Claude/claude-code"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for version in versions {
            let dir = "\(root)/\(version)"
            let builds = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            let candidates = ["\(dir)/claude.app/Contents/MacOS/claude"]
                + builds.map { "\(dir)/\($0)/claude.app/Contents/MacOS/claude" }
            if let found = Paths.firstExecutable(candidates) { return found }
        }
        return nil
    }

    static func usage() -> ProviderUsage {
        guard let exe = executable() else { return ProviderUsage(error: "Claude Code not found") }
        let basic = ["-p", "/usage", "--output-format", "json", "--no-session-persistence"]
        // Quieter flags first; older versions of Claude Code do not know them.
        var answer = ask(exe, basic + ["--safe-mode", "--strict-mcp-config"])
        if answer == nil { answer = ask(exe, basic) }
        guard let text = answer else {
            return ProviderUsage(error: "No answer from Claude Code. Sign in, and update it if needed.")
        }
        let windows = parse(text)
        if windows.isEmpty { return ProviderUsage(error: "No limits reported. To sign in, run this in Terminal: claude auth login") }
        return ProviderUsage(windows: windows, updated: Date())
    }

    private static func ask(_ exe: String, _ arguments: [String]) -> String? {
        let p = Shell.process(exe, arguments)
        let out = Pipe()
        p.standardOutput = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        Shell.watchdog(p, seconds: 60)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["result"] as? String
    }

    /// Lines look like: "Current week (all models): 75% used · resets Dec 11 at 7pm (Asia/Dhaka)"
    static func parse(_ text: String) -> [UsageWindow] {
        let pattern = #"^Current (session|week)(?: \(([^)]*)\))?: (\d+(?:\.\d+)?)% used(?:.*?resets (.+?))?\s*(?:\(([^)]*)\))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            var label = "5-hour"
            if group(1) == "week" {
                let scope = group(2) ?? "all models"
                label = scope == "all models" ? "Weekly" : "Weekly \(scope)"
            }
            let resetsAt = group(4).flatMap { date(from: $0, zone: group(5)) }
            return UsageWindow(label: label, percent: Double(group(3) ?? "") ?? 0,
                               resets: group(4), resetsAt: resetsAt)
        }
    }

    /// Turns "Dec 11 at 7pm" or "7:30am" into a date. Claude Code leaves out the year, and sometimes the day.
    static func date(from text: String, zone: String?, now: Date = Date()) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? .current
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.defaultDate = calendar.startOfDay(for: now)

        for (format, step) in [("MMM d 'at' h:mma", Calendar.Component.year), ("MMM d 'at' ha", .year),
                               ("MMM d, h:mma", .year), ("MMM d, ha", .year), ("h:mma", .day), ("ha", .day)] {
            f.dateFormat = format
            guard let found = f.date(from: text) else { continue }
            // A time well behind us means the next one.
            let late = step == .day ? now : now.addingTimeInterval(-86_400)
            return found > late ? found : calendar.date(byAdding: step, value: 1, to: found)
        }
        return nil
    }
}
