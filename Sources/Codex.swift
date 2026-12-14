import Foundation

/// Follows Codex's session logs for status, and asks Codex's own app-server for limits.
final class CodexSource {
    private let root = Paths.home.appendingPathComponent(".codex")

    private struct Rollout {
        var offset: UInt64 = 0
        var partial = Data()
        var isSubagent = false
        var id = ""
        var folder = ""
        var working = false
        var changed = Date.distantPast
        var finished: Date?
        /// call id -> asked at, for questions and approvals that block until answered.
        var blocking: [String: Date] = [:]
        /// A question sent without waiting. Cleared by the next message from the user.
        var openQuestion = false
        var autoApproves = false
    }

    private var rollouts: [String: Rollout] = [:]
    private var titles: [String: String] = [:]
    private var titlesRead = Date.distantPast
    /// The newest limits Codex has written into any session log.
    private(set) var liveUsage: ProviderUsage?

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: Status

    func sessions(acknowledged: Date) -> [AgentSession] {
        readTitles()
        var result: [AgentSession] = []
        let now = Date()
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = FileManager.default.enumerator(
            at: root.appendingPathComponent("sessions"), includingPropertiesForKeys: keys)
        else { return [] }

        for case let file as URL in files where file.pathExtension == "jsonl" {
            guard let modified = try? file.resourceValues(forKeys: Set(keys)).contentModificationDate,
                  now.timeIntervalSince(modified) < 12 * 3600
            else { continue }

            var r = rollouts[file.path] ?? start(file)
            if !r.isSubagent { advance(&r, file) }
            rollouts[file.path] = r
            if r.isSubagent { continue }

            let quiet = now.timeIntervalSince(modified)
            var state: AgentState = .idle
            let blockedLongEnough = r.blocking.values.contains { now.timeIntervalSince($0) > 4 }

            if r.working && quiet < 30 * 60 {
                state = blockedLongEnough || r.openQuestion ? .needsInput : .working
            } else if r.openQuestion && quiet < 2 * 3600 {
                state = .needsInput
            } else if let done = r.finished, done > acknowledged, now.timeIntervalSince(done) < 30 * 60 {
                state = .done
            }

            result.append(AgentSession(
                id: r.id, provider: .codex,
                title: titles[r.id] ?? r.folder,
                folder: r.folder, state: state, since: r.changed))
        }
        return result
    }

    private func start(_ file: URL) -> Rollout {
        var r = Rollout()
        guard let handle = try? FileHandle(forReadingFrom: file) else { return r }
        defer { try? handle.close() }
        // The first line carries the session details and can be very long.
        let head = String(decoding: (try? handle.read(upToCount: 65_536)) ?? Data(), as: UTF8.self)
        // Helpers Codex starts itself, such as its approval reviewer, are not jobs the user gave it.
        r.isSubagent = head.contains("\"source\":{\"subagent\"")
            || head.contains("\"thread_source\":\"subagent\"")
        r.id = Self.field("id", in: head) ?? file.lastPathComponent
        r.folder = ((Self.field("cwd", in: head) ?? "") as NSString).lastPathComponent
        // Only the recent end of a long log matters.
        let size = (try? handle.seekToEnd()) ?? 0
        r.offset = size > 2_000_000 ? size - 2_000_000 : 0
        return r
    }

    private static func field(_ name: String, in text: String) -> String? {
        guard let from = text.range(of: "\"\(name)\":\""),
              let to = text[from.upperBound...].firstIndex(of: "\"")
        else { return nil }
        return String(text[from.upperBound..<to])
    }

    private func advance(_ r: inout Rollout, _ file: URL) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        if size < r.offset { r.offset = 0; r.partial = Data() }
        guard size > r.offset, (try? handle.seek(toOffset: r.offset)) != nil,
              let chunk = try? handle.readToEnd()
        else { return }
        r.offset += UInt64(chunk.count)

        var buffer = r.partial
        buffer.append(chunk)
        var lines = buffer.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        r.partial = Data(lines.popLast() ?? Data())
        for line in lines where !line.isEmpty {
            autoreleasepool { apply(Data(line), to: &r) }
        }
    }

    private func apply(_ line: Data, to r: inout Rollout) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any]
        else { return }
        let time = (json["timestamp"] as? String).flatMap(Self.isoFormatter.date) ?? Date()

        if json["type"] as? String == "turn_context" {
            r.autoApproves = payload["approval_policy"] as? String == "never"
                || payload["approvals_reviewer"] as? String == "auto_review"
            return
        }

        if payload["type"] as? String == "token_count" {
            readLimits(payload["rate_limits"] as? [String: Any], at: time)
            return
        }

        let callID = payload["call_id"] as? String ?? ""
        switch payload["type"] as? String {
        case "task_started":
            r.working = true
            r.changed = time
            r.finished = nil
            r.blocking = [:]
        case "task_complete":
            r.working = false
            r.changed = time
            r.finished = time
            r.blocking = [:]
        case "turn_aborted":
            r.working = false
            r.changed = time
            r.blocking = [:]
            r.openQuestion = false
        case "message" where payload["role"] as? String == "user":
            r.openQuestion = false
        case "function_call", "custom_tool_call":
            let name = payload["name"] as? String ?? ""
            let input = payload["arguments"] as? String ?? payload["input"] as? String ?? ""
            if name == "request_user_input_async" {
                r.openQuestion = true
                r.changed = time
            } else if name == "request_user_input"
                        || (!r.autoApproves && input.contains("require_escalated")) {
                r.blocking[callID] = time
            }
        case "function_call_output", "custom_tool_call_output":
            r.blocking[callID] = nil
        default:
            break
        }
    }

    private func readLimits(_ limits: [String: Any]?, at time: Date) {
        // Other ids are separate allowances, not the plan limits shown here.
        guard let limits, limits["limit_id"] as? String ?? "codex" == "codex",
              time > liveUsage?.updated ?? .distantPast
        else { return }
        let windows = Self.windows(in: limits, percent: "used_percent",
                                   minutes: "window_minutes", resets: "resets_at")
        if !windows.isEmpty { liveUsage = ProviderUsage(windows: windows, updated: time) }
    }

    private func readTitles() {
        let file = root.appendingPathComponent("session_index.jsonl")
        guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              modified > titlesRead,
              let text = try? String(contentsOf: file, encoding: .utf8)
        else { return }
        titlesRead = modified
        for line in text.split(separator: "\n") {
            if let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let id = json["id"] as? String, let name = json["thread_name"] as? String {
                titles[id] = name
            }
        }
    }

    // MARK: Usage

    static func executable() -> String? {
        let home = Paths.home.path
        let inApps = ["/Applications", "\(home)/Applications"].flatMap { apps in
            ["ChatGPT.app", "Codex.app"].flatMap { app in
                ["\(apps)/\(app)/Contents/Resources/codex-cli/bin/codex",
                 "\(apps)/\(app)/Contents/Resources/codex"]
            }
        }
        return Paths.firstExecutable(inApps) ?? Paths.findTool("codex")
    }

    static func usage() -> ProviderUsage {
        guard let exe = executable() else { return ProviderUsage(error: "Codex not found") }

        let p = Shell.process(exe, ["app-server"])
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        do { try p.run() } catch { return ProviderUsage(error: "Could not start Codex") }
        Shell.watchdog(p, seconds: 30)
        defer {
            try? input.fileHandleForWriting.close()
            if p.isRunning { p.terminate() }
        }

        let requests = """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage-meter","version":"1.0"}}}
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read"}

        """
        try? input.fileHandleForWriting.write(contentsOf: Data(requests.utf8))

        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      json["id"] as? Int == 2 else { continue }
                return parse(json)
            }
        }
        return ProviderUsage(error: "No answer from Codex. Is it signed in?")
    }

    static func parse(_ json: [String: Any]) -> ProviderUsage {
        guard let result = json["result"] as? [String: Any],
              let limits = result["rateLimits"] as? [String: Any]
        else { return ProviderUsage(error: "No limits reported. Sign in to Codex.") }

        let windows = windows(in: limits, percent: "usedPercent",
                              minutes: "windowDurationMins", resets: "resetsAt")
        if windows.isEmpty { return ProviderUsage(error: "This plan reports no limits") }
        return ProviderUsage(windows: windows, updated: Date())
    }

    /// The app-server and the session logs report the same limits under different key names.
    private static func windows(
        in limits: [String: Any], percent percentKey: String, minutes minutesKey: String, resets resetsKey: String
    ) -> [UsageWindow] {
        ["primary", "secondary"].compactMap { key in
            guard let w = limits[key] as? [String: Any],
                  let percent = w[percentKey] as? Double else { return nil }
            let minutes = w[minutesKey] as? Int ?? 0
            let label: String
            switch minutes {
            case 10080: label = "Weekly"
            case 60...1440: label = "\(minutes / 60)-hour"
            default: label = "\(max(1, minutes / 1440))-day"
            }
            let date = (w[resetsKey] as? Double).map { Date(timeIntervalSince1970: $0) }
            return UsageWindow(label: label, percent: percent, resets: date.map(describe), resetsAt: date)
        }
    }

    static func describe(_ date: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(date) ? "jmm" : "MMMd jmm")
        return f.string(from: date)
    }
}
