import Foundation

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    static let support: URL = {
        let url = home.appendingPathComponent("Library/Application Support/UsageMeter")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }()

    static func firstExecutable(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static let lock = NSLock()
    private static var shellAnswers: [String: String?] = [:]

    /// The usual places command line tools land, then whatever the user's own shell would run.
    static func findTool(_ name: String) -> String? {
        let h = home.path
        var folders = [
            "\(h)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(h)/.npm-global/bin",
            "\(h)/.volta/bin", "\(h)/.bun/bin", "\(h)/.yarn/bin", "\(h)/.asdf/shims",
        ]
        let nvm = "\(h)/.nvm/versions/node"
        folders += ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { "\(nvm)/\($0)/bin" }
        if let found = firstExecutable(folders.map { "\($0)/\(name)" }) { return found }

        lock.lock()
        defer { lock.unlock() }
        if let cached = shellAnswers[name] { return cached }
        let answer = Shell.lookUp(name)
        shellAnswers[name] = answer
        return answer
    }
}

enum Shell {
    /// Environment for the provider command line tools. Apps opened from Finder get a very small PATH.
    static func environment(for executable: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Claude Code needs the user name to find its sign-in.
        if env["USER"] == nil { env["USER"] = NSUserName() }
        let dir = (executable as NSString).deletingLastPathComponent
        env["PATH"] = [dir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        // Drop settings inherited from a Claude Code session, so the user's own sign-in is used.
        for key in env.keys where key.hasPrefix("CLAUDE") || key.hasPrefix("ANTHROPIC") {
            env.removeValue(forKey: key)
        }
        return env
    }

    static func process(_ executable: String, _ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.environment = environment(for: executable)
        p.currentDirectoryURL = Paths.support
        p.standardError = FileHandle.nullDevice
        return p
    }

    static func lookUp(_ name: String) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-ilc", "command -v \(name)"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        watchdog(p, seconds: 5)
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return text.split(separator: "\n").map(String.init)
            .last { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Stops a process that has not finished within `seconds`.
    static func watchdog(_ p: Process, seconds: Double) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if p.isRunning { p.terminate() }
        }
    }
}
