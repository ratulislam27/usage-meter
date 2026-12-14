import AppKit
import SwiftUI

/// The choices made on the welcome screen. Nothing is applied until the last button.
final class WelcomeModel: ObservableObject {
    enum Check: Equatable {
        case checking
        case ready
        case problem(String)
    }

    @Published var page = 0
    @Published var floating: Bool
    @Published var dock: Bool
    @Published var dockLimit: DockLimit
    @Published var openAtLogin = true
    @Published var sound: Bool
    @Published var notify: Bool
    @Published var install = true
    @Published var error: String?
    @Published private(set) var checks: [Provider: Check] = [.claude: .checking, .codex: .checking]

    init(settings: Settings) {
        // On first launch nothing is picked for the user. Later visits show what they have.
        floating = settings.welcomed && settings.showWidget
        dock = settings.welcomed && settings.showDock
        dockLimit = settings.dockLimit
        sound = settings.sound
        notify = settings.notifications
    }

    /// Asks each tool for its limits, which also proves the user is signed in.
    func checkTools() {
        for provider in Provider.allCases {
            checks[provider] = .checking
            DispatchQueue.global(qos: .userInitiated).async {
                let usage = provider == .claude ? ClaudeSource.usage() : CodexSource.usage()
                DispatchQueue.main.async {
                    self.checks[provider] = usage.windows.isEmpty ? .problem(usage.error ?? "Not available") : .ready
                }
            }
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    var finish: () -> Void

    private let pages = 3

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.page {
                case 0: welcome
                case 1: choose
                default: finishing
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 36)
            .padding(.top, 34)

            Divider()
            footer.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 700, height: 620)
    }

    private var footer: some View {
        HStack {
            Button("Back") { model.page -= 1 }
                .opacity(model.page == 0 ? 0 : 1)
                .disabled(model.page == 0)
            Spacer()
            HStack(spacing: 7) {
                ForEach(0..<pages, id: \.self) { index in
                    Circle().fill(index == model.page ? Color.accentColor : Color.primary.opacity(0.18))
                        .frame(width: 7, height: 7)
                }
            }
            Spacer()
            if model.page < pages - 1 {
                Button("Continue") { model.page += 1 }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.page == 1 && !model.floating && !model.dock)
            } else {
                Button(!Settings.isInstalled && !Settings.isTranslocated && model.install
                       ? "Install and Start" : "Start Using Usage Meter", action: finish)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private func title(_ text: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(text).font(.system(size: 25, weight: .bold))
            Text(subtitle).font(.system(size: 13)).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Page 1

    private var welcome: some View {
        VStack(spacing: 22) {
            if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) {
                Image(nsImage: icon).resizable().frame(width: 84, height: 84)
            }
            if Settings.isTranslocated { installFirst }
            title("Welcome to Usage Meter",
                  "See how much of your Claude and Codex limits you have used,\nand know the moment they need you.")
            StatusLegend().padding(.vertical, 4)
            VStack(spacing: 0) {
                toolRow(.claude, install: "Install Claude Code or the Claude desktop app, then sign in.")
                Divider()
                toolRow(.codex, install: "Install Codex or the ChatGPT desktop app, then sign in.")
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            Button("Check Again") { model.checkTools() }.buttonStyle(.link).font(.system(size: 12))
        }
    }

    /// macOS runs an app opened straight from the disk image from a temporary place.
    private var installFirst: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.app").font(.system(size: 20)).foregroundColor(.orange)
            Text("Install first: quit, drag Usage Meter onto Applications, then open it from there.")
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }

    private func toolRow(_ provider: Provider, install: String) -> some View {
        let check = model.checks[provider] ?? .checking
        return HStack(spacing: 10) {
            Logo(provider: provider, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(provider.title).font(.system(size: 13, weight: .medium))
                if case .problem(let message) = check {
                    Text(message.contains("not found") ? install : message)
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            Spacer()
            switch check {
            case .checking:
                ProgressView().controlSize(.small)
            case .ready:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12)).foregroundColor(.green)
            case .problem:
                Label("Not connected", systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundColor(.orange)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    // MARK: Page 2

    private var choose: some View {
        VStack(spacing: 22) {
            title("Where would you like to see it?", "Pick one or both. You can change this at any time in Settings.")
            HStack(alignment: .top, spacing: 16) {
                card(isOn: $model.floating, name: "Floating Bar",
                     points: ["Stays on top of every app, even full screen",
                              "Shows current session and weekly use",
                              "Drag it anywhere. Click for details"]) {
                    FloatingPreview().scaleEffect(1.15)
                }
                card(isOn: $model.dock, name: "Dock Icon",
                     points: ["Sits in the Dock like any other app",
                              "One large figure each, easy to read",
                              "Click for details. Right-click for a summary"]) {
                    DockPreview(size: 40)
                }
            }
            if !model.floating && !model.dock {
                Text("Click a card to select it. Choose at least one to continue.")
                    .font(.system(size: 12)).foregroundColor(.secondary)
            }
        }
    }

    private func card<Preview: View>(isOn: Binding<Bool>, name: String, points: [String],
                                     @ViewBuilder preview: () -> Preview) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            preview()
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .background(RoundedRectangle(cornerRadius: 9).fill(LinearGradient(
                    colors: [Color.blue.opacity(0.22), Color.purple.opacity(0.18)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)))
            HStack {
                Text(name).font(.system(size: 15, weight: .semibold))
                Spacer()
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundColor(isOn.wrappedValue ? .accentColor : .secondary)
            }
            ForEach(points, id: \.self) { point in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                    Text(point).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5)).foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(width: 306)
        .background(shape.fill(Color.primary.opacity(0.04)))
        .overlay(shape.strokeBorder(isOn.wrappedValue ? Color.accentColor : Color.primary.opacity(0.12),
                                    lineWidth: isOn.wrappedValue ? 2 : 1))
        .contentShape(shape)
        .onTapGesture { isOn.wrappedValue.toggle() }
        .accessibilityAddTraits(isOn.wrappedValue ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Page 3

    private var finishing: some View {
        VStack(spacing: 22) {
            title("Almost done", "A few last choices.")
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 8) {
                    FloatingPreview(expanded: true)
                    Text(model.floating ? "Click the bar to see this" : "Click the Dock icon to see this").font(.system(size: 11)).foregroundColor(.secondary)
                }
                VStack(alignment: .leading, spacing: 16) {
                    option($model.openAtLogin, "Open at login", "Starts by itself when you turn on your Mac.")
                        .disabled(!Settings.isInstalled && (!model.install || Settings.isTranslocated))
                    option($model.sound, "Sounds", "When a job is done or needs you.")
                    HStack(spacing: 14) {
                        Button("Hear “done”") { Chime.done.play() }
                        Button("Hear “needs you”") { Chime.input.play() }
                    }
                    .buttonStyle(.link).font(.system(size: 11)).padding(.top, -10)
                    option($model.notify, "Notifications", "A banner at the top of the screen.")
                    if !Settings.isInstalled && !Settings.isTranslocated {
                        option($model.install, "Install in Applications", "Recommended. Needed for open at login.")
                    }
                    if model.dock {
                        Picker("Dock icon shows", selection: $model.dockLimit) {
                            Text("Current session").tag(DockLimit.session)
                            Text("Weekly").tag(DockLimit.weekly)
                        }
                        Text("To keep the icon in your Dock after quitting: right-click it, then Options → Keep in Dock.")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = model.error {
                        Text(error).font(.system(size: 11)).foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: 300, alignment: .leading)
            }
        }
    }

    private func option(_ value: Binding<Bool>, _ name: String, _ detail: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            Toggle(name, isOn: value).toggleStyle(.switch).labelsHidden()
        }
    }
}
