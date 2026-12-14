import AppKit
import SwiftUI

/// Writes the "Start Here" PDF that ships in the disk image: UsageMeter --render-guide <file>
@MainActor
enum Guide {
    private static let page = CGSize(width: 595, height: 842) // A4

    static func write(to url: URL) -> Bool {
        var box = CGRect(origin: .zero, size: page)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        let store = Store.sample()
        for content in [AnyView(InstallPage()), AnyView(UsingPage(store: store))] {
            let sheet = content
                .padding(40)
                .frame(width: page.width, height: page.height, alignment: .topLeading)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .environment(\.staticDots, true)
            ImageRenderer(content: sheet).render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return true
    }
}

private func heading(_ text: String) -> some View {
    Text(text).font(.system(size: 15, weight: .semibold))
}

private func para(_ text: String) -> some View {
    Text(text).font(.system(size: 11.5)).foregroundColor(Color(white: 0.3))
        .fixedSize(horizontal: false, vertical: true)
}

private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
        Text("\(number)").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
            .frame(width: 22, height: 22).background(Circle().fill(Color.blue))
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold))
            para(detail)
        }
    }
}

private struct InstallPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Usage Meter").font(.system(size: 30, weight: .bold))
                Text("Start here. Installing takes about a minute.")
                    .font(.system(size: 13)).foregroundColor(Color(white: 0.4))
            }
            step(1, "Drag the app into Applications",
                 "In the window that opened, drag Usage Meter onto the Applications folder.")
            step(2, "Open it from Applications",
                 "The first time, macOS says it cannot check the app. Click Done. This happens because "
                 + "the app is shared directly and is not registered with Apple.")
            step(3, "Allow it once",
                 "Open System Settings → Privacy & Security, scroll down, and click Open Anyway next to "
                 + "Usage Meter. On macOS 13 or 14 you can instead right-click the app and choose Open.")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("“Usage Meter” was blocked to protect your Mac.").font(.system(size: 11.5))
                    Spacer()
                    Text("Open Anyway").font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.87)))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.95)))
                Text("Illustration of the line to look for in Privacy & Security.")
                    .font(.system(size: 9.5)).foregroundColor(Color(white: 0.5))
            }
            .padding(.leading, 34)
            step(4, "Choose how you want it",
                 "A welcome screen opens. Pick the floating bar, the Dock icon, or both, and switch on "
                 + "Open at login.")
            Divider()
            heading("What you need")
            para("A Mac with macOS 13 or newer (Apple silicon or Intel), and at least one of these, signed in "
                 + "with your own subscription:\n"
                 + "•  Claude Code: the command line tool, or the Claude desktop app\n"
                 + "•  Codex: the command line tool, or the ChatGPT / Codex desktop app")
            heading("Privacy")
            para("The app has no server, no account and no tracking of its own. It reads the session files "
                 + "Claude Code and Codex keep on your Mac, and asks those programs for your limits using "
                 + "the sign-in you already have. It never reads your password or sign-in token.")
            heading("Settings")
            para("Open them from the gear in the details, from the gauge icon in the menu bar at the top of the "
                 + "screen, or by right-clicking the floating bar. You can choose Claude, Codex or both, which "
                 + "limits to show, sounds, notifications and open at login. All percentages show how much "
                 + "you have used.")
            para("Covers coding sessions only, not ordinary chats or cloud tasks. A future update to Claude "
                 + "or Codex may require a newer version of this app.")
        }
    }
}

private struct UsingPage: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Floating bar")
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 12) {
                    FloatingPicture(store: store)
                    Text("Small").font(.system(size: 9.5)).foregroundColor(Color(white: 0.5))
                }
                VStack(spacing: 8) {
                    FloatingPicture(store: store, expanded: true)
                    Text("Clicked open").font(.system(size: 9.5)).foregroundColor(Color(white: 0.5))
                }
            }
            para("Stays above every app. Drag it anywhere. Click to open the details and click again to close. "
                 + "The two figures are the current session, then the week.")
            heading("Dock icon")
            DockPreview(size: 46)
            para("One large figure for each: how much of the current session you have used (or of the week, "
                 + "if you choose that in Settings). Click for details. To keep it in the Dock, right-click "
                 + "the icon and choose Options → Keep in Dock.")
            heading("Status on each logo")
            StatusLegend()
            para("You are told once when a job is done or needs you, never for the steps in between. "
                 + "Choose a sound, a notification, both or neither.")
        }
    }
}
