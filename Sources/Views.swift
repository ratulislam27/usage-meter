import SwiftUI

extension AgentState {
    var color: Color {
        switch self {
        case .idle: return .secondary
        case .done: return .green
        case .working: return .blue
        case .needsInput: return .orange
        }
    }
}

private func levelColor(_ percent: Double) -> Color {
    percent >= 90 ? .red : percent >= 70 ? .orange : .accentColor
}

/// A blinking dot drawn by Core Animation, so the app itself does no work while it pulses.
struct PulsingDot: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DotView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DotView: NSView {
        private let dot = CALayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            dot.frame = CGRect(x: 0, y: 0, width: 8, height: 8)
            dot.cornerRadius = 4
            layer?.addSublayer(dot)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            effectiveAppearance.performAsCurrentDrawingAppearance {
                dot.backgroundColor = NSColor.systemBlue.cgColor
            }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.25
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.isRemovedOnCompletion = false
            dot.add(pulse, forKey: "pulse")
        }
    }
}

/// The provider's own mark, falling back to its initial if the artwork is missing.
struct Logo: View {
    let provider: Provider
    var size: CGFloat = 16

    private static let art: [Provider: NSImage] = Dictionary(uniqueKeysWithValues: Provider.allCases.compactMap { p in
        Bundle.main.url(forResource: p.rawValue, withExtension: "png")
            .flatMap(NSImage.init(contentsOf:)).map { (p, $0) }
    })

    var body: some View {
        Group {
            if let image = Self.art[provider] {
                Image(nsImage: image)
                    // Claude's spark is a one-colour template; the Codex mark keeps its own colours.
                    .renderingMode(provider == .claude ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundColor(Color(red: 0.85, green: 0.47, blue: 0.34))
            } else {
                Text(String(provider.title.prefix(2))).font(.system(size: size * 0.6, weight: .bold))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(provider.title)
    }
}

/// Logo with a small status mark on its corner. Idle shows the logo alone.
struct BadgedLogo: View {
    let provider: Provider
    let state: AgentState

    var body: some View {
        Logo(provider: provider, size: 17)
            .opacity(state == .idle ? 0.85 : 1)
            .overlay(alignment: .bottomTrailing) {
                if state != .idle {
                    StateIcon(state: state)
                        .frame(width: 11, height: 11)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                        .offset(x: 4, y: 3)
                }
            }
            .help("\(provider.title): \(state.label)")
    }
}

struct StateIcon: View {
    let state: AgentState
    @Environment(\.staticDots) private var staticDots

    var body: some View {
        Group {
            switch state {
            case .idle:
                Circle().fill(Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            case .working:
                if staticDots {
                    Circle().fill(Color.blue).frame(width: 8, height: 8)
                } else {
                    PulsingDot().frame(width: 8, height: 8)
                }
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            case .needsInput:
                Image(systemName: "exclamationmark.bubble.fill").foregroundColor(.orange)
            }
        }
        .font(.system(size: 11))
        .frame(width: 14, height: 14)
        .help(state.label)
    }
}

/// Fills with how much has been used.
struct Bar: View {
    let percent: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(levelColor(percent))
                    .frame(width: geo.size.width * min(max(percent, 0), 100) / 100)
            }
        }
        .frame(height: height)
    }
}

/// The small always-visible form: one line per provider.
struct CompactRow: View {
    let provider: Provider
    @ObservedObject var store: Store

    var body: some View {
        let state = store.state(of: provider)
        let all = store.usage[provider]?.windows ?? []
        let windows = Array(all.filter(store.settings.shows).prefix(2))
        HStack(spacing: 10) {
            BadgedLogo(provider: provider, state: state)
            if all.isEmpty {
                Text(store.usage[provider]?.error == nil ? "Checking…" : "No data")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                    .frame(width: 92, alignment: .leading)
            } else if !windows.isEmpty {
                HStack(spacing: 6) {
                    ForEach(windows) { w in
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(Int(w.percent.rounded()))%")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                            Bar(percent: w.percent, height: 3)
                        }
                        .frame(width: 43)
                        .help("\(w.label): \(Int(w.percent.rounded()))% used" + (w.resets.map { ", resets \($0)" } ?? ""))
                    }
                }
            }
        }
        .frame(height: 20)
    }
}

struct DetailSection: View {
    let provider: Provider
    @ObservedObject var store: Store

    var body: some View {
        let state = store.state(of: provider)
        let usage = store.usage[provider]
        let sessions = store.settings.showSessions
            ? Array(store.sessions.filter { $0.provider == provider }.prefix(4)) : []
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Logo(provider: provider, size: 15)
                Text(provider.title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(state.label).font(.system(size: 11)).foregroundColor(state.color)
            }
            ForEach(usage?.windows ?? []) { w in
                VStack(spacing: 2) {
                    HStack {
                        Text(w.label)
                        Spacer()
                        Text("\(Int(w.percent.rounded()))% used").monospacedDigit()
                    }
                    Bar(percent: w.percent)
                    if let resets = w.resets {
                        Text("Resets \(resets)")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.system(size: 10))
            }
            if let error = usage?.error {
                Text(error).font(.system(size: 10)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(sessions) { s in
                HStack(spacing: 6) {
                    StateIcon(state: s.state)
                    Text(s.title.isEmpty ? "Session" : s.title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(s.state.label).foregroundColor(.secondary)
                }
                .font(.system(size: 10))
                .help(s.folder)
            }
        }
    }
}

/// An icon button with a comfortably large target.
struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hovering ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The widget at its natural size, in either form. The window is sized to match it.
struct WidgetContent: View {
    @ObservedObject var store: Store
    let expanded: Bool
    var openSettings: () -> Void = {}

    var body: some View {
        Group {
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.providers) { p in
                        DetailSection(provider: p, store: store)
                        Divider()
                    }
                    if store.providers.isEmpty {
                        Text("Nothing selected. Turn on Claude or Codex in Settings.")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    HStack(spacing: 4) {
                        Text(updatedText).font(.system(size: 10)).foregroundColor(.secondary)
                        Spacer()
                        IconButton(symbol: "arrow.clockwise", help: "Refresh usage", action: store.refreshUsage)
                            .disabled(!store.refreshing.isEmpty)
                        IconButton(symbol: "gearshape", help: "Settings", action: openSettings)
                        IconButton(symbol: "chevron.up", help: "Collapse") { store.expanded = false }
                    }
                }
                .frame(width: 240)
                .padding(12)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.providers) { CompactRow(provider: $0, store: store) }
                    if store.providers.isEmpty {
                        Image(systemName: "gauge.medium").help("Nothing selected. Open Settings.")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }
        .fixedSize()
    }

    private var updatedText: String {
        if !store.refreshing.isEmpty { return "Updating…" }
        guard let oldest = store.usage.values.compactMap(\.updated).min() else { return "" }
        let f = DateFormatter()
        f.timeStyle = .short
        return "Updated \(f.string(from: oldest))"
    }
}

/// Fills the window. A click anywhere that is not a button opens or closes the details.
struct WidgetView: View {
    @ObservedObject var store: Store
    @ObservedObject var layout: WidgetLayout
    var openSettings: () -> Void = {}

    private var attention: Bool { store.providers.contains { store.state(of: $0) == .needsInput } }

    var body: some View {
        WidgetContent(store: store, expanded: store.expanded, openSettings: openSettings)
            .id(store.expanded)
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
            .animation(.easeOut(duration: 0.18), value: store.expanded)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                   alignment: layout.alignment)
            .contentShape(Rectangle())
            .onTapGesture { store.expanded.toggle() }
            .overlay(RoundedRectangle(cornerRadius: 13)
                .strokeBorder(attention ? Color.orange : Color.primary.opacity(0.12),
                              lineWidth: attention ? 1.5 : 0.5)
                .allowsHitTesting(false))
            .clipped()
    }
}
