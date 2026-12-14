import AppKit
import SwiftUI

/// What the Dock icon draws. Compared before drawing, so unchanged data costs nothing.
struct DockEntry: Equatable {
    let provider: Provider
    let state: AgentState
    let used: Double?
    /// Set while a limit is used up. The countdown then takes the figure's place.
    var wait: Wait?
}

private func usedColor(_ used: Double) -> Color {
    used >= 90 ? Color(red: 1.0, green: 0.27, blue: 0.23)
        : used >= 70 ? Color(red: 1.0, green: 0.62, blue: 0.04) : .white
}

/// Two large figures on black: how much of the chosen limit each provider has used.
private struct DockTile: View {
    let entries: [DockEntry]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.04)],
                                      startPoint: .top, endPoint: .bottom))
            if entries.isEmpty {
                Image(systemName: "gauge.medium").font(.system(size: 52)).foregroundColor(.white)
            } else if entries.count == 1 {
                VStack(spacing: 6) {
                    mark(entries[0], size: 32)
                    figure(entries[0], size: 40)
                }
            } else {
                VStack(spacing: 4) {
                    line(entries[0])
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 80, height: 1)
                    line(entries[1])
                }
            }
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.04), .white.opacity(0.14)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
        }
        .frame(width: 106, height: 106)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.28), radius: 4, y: 3)
        .frame(width: 128, height: 128)
    }

    private func line(_ entry: DockEntry) -> some View {
        HStack(spacing: 0) {
            mark(entry, size: 22)
            Spacer(minLength: 2)
            figure(entry, size: 28)
        }
        .frame(width: 86, height: 40)
    }

    private func mark(_ entry: DockEntry, size: CGFloat) -> some View {
        Logo(provider: entry.provider, size: size, spent: entry.wait != nil)
            // Beside a countdown the dot moves to the far side, clear of the text,
            // and appears only when the job is waiting for an answer.
            .overlay(alignment: entry.wait == nil ? .topTrailing : .topLeading) {
                if entry.wait == nil ? entry.state != .idle : entry.state == .needsInput {
                    Circle().fill(entry.state.color.gradient)
                        .frame(width: 11, height: 11)
                        .offset(x: entry.wait == nil ? 5 : -5, y: -4)
                }
            }
    }

    @ViewBuilder
    private func figure(_ entry: DockEntry, size: CGFloat) -> some View {
        if let wait = entry.wait {
            countdown(wait, size: size)
        } else {
            percentage(entry, size: size)
        }
    }

    private func countdown(_ wait: Wait, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(wait.major).font(.system(size: size * 0.89, weight: .medium).monospacedDigit())
            if let minor = wait.minor {
                Text(minor).font(.system(size: size * 0.46, weight: .semibold).monospacedDigit()).opacity(0.8)
            }
        }
        .foregroundColor(spentColor)
        .fixedSize()
    }

    private func percentage(_ entry: DockEntry, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(entry.used.map { "\(Int($0.rounded()))" } ?? "–")
                .font(.system(size: size, weight: .medium).monospacedDigit())
                // "100" has to fit beside the logo.
                .tracking((entry.used ?? 0) >= 99.5 ? -1 : 0)
            Text("%").font(.system(size: size * 0.43, weight: .semibold)).opacity(0.45)
        }
        .foregroundColor(usedColor(entry.used ?? 0))
        .fixedSize()
    }
}

@MainActor
final class DockIcon {
    private let store: Store
    private var drawn: [DockEntry]?

    init(store: Store) { self.store = store }

    static let sampleImage: NSImage? = render([
        DockEntry(provider: .claude, state: .working, used: 32),
        DockEntry(provider: .codex, state: .idle, used: 12),
    ])

    private static func render(_ entries: [DockEntry]) -> NSImage? {
        let renderer = ImageRenderer(content: DockTile(entries: entries)
            .environment(\.colorScheme, .dark)
            .environment(\.staticDots, true))
        renderer.scale = 2
        return renderer.nsImage
    }

    private var entries: [DockEntry] {
        store.providers.map { provider in
            let weekly = store.settings.dockLimit == .weekly
            let window = store.usage[provider]?.windows.first { $0.isWeekly == weekly }
            return DockEntry(provider: provider, state: store.state(of: provider), used: window?.percent,
                             wait: store.usage[provider]?.wait())
        }
    }

    func image() -> NSImage? { Self.render(entries) }

    /// Redraws the Dock icon when something on it has changed.
    func update() {
        let now = entries
        if now != drawn, let image = image() {
            drawn = now
            NSApp.applicationIconImage = image
        }
        NSApp.dockTile.badgeLabel = now.contains { $0.state == .needsInput } ? "!" : nil
    }

    /// Forgets the last drawing, for when the Dock icon appears again.
    func reset() { drawn = nil }
}
