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
                    Picker("Style", selection: $settings.widgetStyle) {
                        Text("Floating").tag(WidgetStyle.floating)
                        Text("Around the notch").tag(WidgetStyle.notch)
                    }
                    if settings.widgetStyle == .notch {
                        if NotchGeometry.current == nil {
                            note("This display has no notch, so the floating bar shows instead.")
                        } else {
                            Picker("Open details", selection: $settings.notchOpening) {
                                Text("On hover").tag(NotchOpening.hover)
                                Text("On click").tag(NotchOpening.click)
                            }
                            note((settings.notchOpening == .hover
                                  ? "Point at the meter around the notch for details."
                                  : "Click the meter around the notch for details. Click again or move away to close.")
                                 + " It also lights up when a job finishes or needs you.")
                        }
                    }
                    Toggle("Current session", isOn: $settings.showShortLimit)
                    Toggle("Weekly", isOn: $settings.showWeeklyLimit)
                    if settings.showsFloating {
                        LabeledContent("Position") {
                            Button("Move to Top Right", action: resetPosition)
                        }
                    }
                }
            }
            Section("Updates") {
                LabeledContent("Check usage every") {
                    HStack(spacing: 6) {
                        TextField("", value: $settings.refreshAmount, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 44)
                        Stepper("", value: $settings.refreshAmount,
                                in: settings.refreshUnit.range, step: settings.refreshUnit.step)
                            .labelsHidden()
                        Picker("", selection: $settings.refreshUnit) {
                            Text("seconds").tag(RefreshUnit.seconds)
                            Text("minutes").tag(RefreshUnit.minutes)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                note("Also checks right away when a job starts or finishes and when you open the details. "
                     + "Shortest: 15 seconds.")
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
