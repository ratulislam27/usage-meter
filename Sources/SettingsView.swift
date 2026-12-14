import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var settings: Settings
    var resetPosition: () -> Void
    var showWelcome: () -> Void

    var body: some View {
        Form {
            Section("Show") {
                Toggle(isOn: $settings.showClaude) { label(.claude) }
                Toggle(isOn: $settings.showCodex) { label(.codex) }
                Toggle("Session list in details", isOn: $settings.showSessions)
            }
            Section("Floating bar") {
                Toggle("Floating bar", isOn: $settings.showWidget)
                if settings.showWidget {
                    Toggle("Current session", isOn: $settings.showShortLimit)
                    Toggle("Weekly", isOn: $settings.showWeeklyLimit)
                    LabeledContent("Position") {
                        Button("Move to Top Right", action: resetPosition)
                    }
                }
            }
            Section("Dock") {
                Toggle("Dock icon", isOn: $settings.showDock)
                if settings.showDock {
                    Picker("Icon shows", selection: $settings.dockLimit) {
                        Text("Current session").tag(DockLimit.session)
                        Text("Weekly").tag(DockLimit.weekly)
                    }
                    Toggle("Bounce for alerts", isOn: $settings.bounceDock)
                    note("To keep it there: right-click the icon in the Dock and choose Options → Keep in Dock.")
                }
            }
            Section("Alerts when finished or waiting for you") {
                Toggle("Sounds", isOn: $settings.sound)
                if settings.sound {
                    HStack {
                        Button("Hear “done”") { Chime.done.play() }
                        Button("Hear “needs you”") { Chime.input.play() }
                    }
                }
                Toggle("Notifications", isOn: Binding(
                    get: { settings.notifications }, set: { settings.setNotifications($0) }))
                if settings.notificationsRefused {
                    note("Allow Usage Meter in System Settings → Notifications first.")
                }
            }
            Section("Startup") {
                Toggle("Open at login", isOn: Binding(
                    get: { settings.opensAtLogin }, set: { settings.setOpensAtLogin($0) }))
                if !Settings.isInstalled {
                    note("Move Usage Meter to the Applications folder so it can start with your Mac.")
                }
                if settings.loginStatus == .requiresApproval {
                    note("macOS is waiting for your approval.")
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let error = settings.loginError { note(error) }
                Button("Show Welcome Guide", action: showWelcome)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380, height: 700)
    }

    private func label(_ provider: Provider) -> some View {
        HStack(spacing: 8) {
            Logo(provider: provider, size: 16)
            Text(provider.title)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary)
    }
}
