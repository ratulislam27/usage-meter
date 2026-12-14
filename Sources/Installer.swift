import AppKit

/// Copies the app into Applications, for people who open it straight from the disk image or Downloads.
enum Installer {
    /// /Applications, or the user's own Applications folder when they may not write there.
    static var folder: URL {
        let shared = URL(fileURLWithPath: "/Applications")
        if FileManager.default.isWritableFile(atPath: shared.path) { return shared }
        return Paths.home.appendingPathComponent("Applications")
    }

    @discardableResult
    static func install(from source: URL = Bundle.main.bundleURL, into folder: URL = folder) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("Usage Meter.app")
        if target.standardizedFileURL == source.standardizedFileURL { return target }

        // Copy next to the destination first, so a failed copy leaves any existing version alone.
        let staging = folder.appendingPathComponent(".Usage Meter.installing.app")
        try? files.removeItem(at: staging)
        try files.copyItem(at: source, to: staging)
        if files.fileExists(atPath: target.path) {
            try files.trashItem(at: target, resultingItemURL: nil)
        }
        try files.moveItem(at: staging, to: target)
        return target
    }

    /// Starts the installed copy and quits this one.
    static func relaunch(_ app: URL, failed: @escaping () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { running, _ in
            DispatchQueue.main.async {
                if running == nil { failed() } else { NSApp.terminate(nil) }
            }
        }
    }
}
