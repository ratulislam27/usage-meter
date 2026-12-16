import CoreImage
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

/// The colour of a used-up limit: its countdown, bar and ring.
let spentColor = Color(red: 1.0, green: 0.38, blue: 0.35)

/// How much of the circle the spinner's arc covers.
private let spinnerArc: CGFloat = 0.7

/// A spinning arc drawn by Core Animation, so the app itself does no work while it turns.
struct Spinner: NSViewRepresentable {
    var lineWidth: CGFloat = 1.75

    func makeNSView(context: Context) -> NSView { SpinnerView(lineWidth: lineWidth) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class SpinnerView: NSView {
        private let track = CAShapeLayer()
        private let arc = CAShapeLayer()
        private let lineWidth: CGFloat

        init(lineWidth: CGFloat) {
            self.lineWidth = lineWidth
            super.init(frame: .zero)
            wantsLayer = true
            for shape in [track, arc] {
                shape.fillColor = nil
                shape.lineWidth = lineWidth
                shape.lineCap = .round
                layer?.addSublayer(shape)
            }
            arc.strokeEnd = spinnerArc
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            let inset = lineWidth / 2
            let path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
            for shape in [track, arc] {
                shape.frame = bounds
                shape.path = path
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            effectiveAppearance.performAsCurrentDrawingAppearance {
                track.strokeColor = NSColor.systemBlue.withAlphaComponent(0.25).cgColor
                arc.strokeColor = NSColor.systemBlue.cgColor
            }
            guard window != nil, arc.animation(forKey: "spin") == nil else { return }
            // Clockwise, as the system's own progress spinners turn.
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 0.9
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            arc.add(spin, forKey: "spin")
        }
    }
}

/// The spinner as it looks at rest, for printing into a PDF.
struct StillSpinner: View {
    var lineWidth: CGFloat = 1.75

    var body: some View {
        ZStack {
            Circle().stroke(Color.blue.opacity(0.25), lineWidth: lineWidth)
            Circle().trim(from: 0, to: spinnerArc)
                .stroke(Color.blue, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}

/// The provider's own mark, falling back to its initial if the artwork is missing.
struct Logo: View {
    let provider: Provider
    var size: CGFloat = 16
    /// Loses its colour while the limit is used up.
    var spent = false
    @Environment(\.colorScheme) private var scheme

    private static let art: [Provider: NSImage] = Dictionary(uniqueKeysWithValues: Provider.allCases.compactMap { p in
        Bundle.main.url(forResource: p.rawValue, withExtension: "png")
            .flatMap(NSImage.init(contentsOf:)).map { (p, $0) }
    })

    /// The Codex mark without its colours, made once. A live filter does not reach the floating bar.
    private static let greyLight = art[.codex].flatMap { grey($0, lift: 0) }
    private static let greyDark = art[.codex].flatMap { grey($0, lift: 0.3) }

    private static func grey(_ image: NSImage, lift: Double) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let result = CIImage(cgImage: source).applyingFilter(
            "CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputBrightnessKey: lift])
        return CIContext().createCGImage(result, from: result.extent)
            .map { NSImage(cgImage: $0, size: image.size) }
    }

    private var picture: NSImage? {
        guard spent && provider == .codex else { return Self.art[provider] }
        return (scheme == .dark ? Self.greyDark : Self.greyLight) ?? Self.art[provider]
    }

    var body: some View {
        Group {
            if let image = picture {
                Image(nsImage: image)
                    // Claude's spark is a one-colour template; the Codex mark keeps its own colours.
                    .renderingMode(provider == .claude ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundColor(!spent ? Color(red: 0.85, green: 0.47, blue: 0.34) : scheme == .dark ? .white : .black)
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
    var wait: Wait?

    var body: some View {
        ZStack {
            if let wait {
                // Empties as the reset gets closer. Drawn slightly outside the logo's own space.
                ZStack {
                    Circle().stroke(spentColor.opacity(0.25), lineWidth: 1.5)
                    Circle().trim(from: 0, to: wait.fraction)
                        .stroke(spentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 19.5, height: 19.5)
                Logo(provider: provider, size: 11, spent: true)
            } else {
                Logo(provider: provider, size: 17)
                    .opacity(state == .idle ? 0.85 : 1)
            }
        }
        .frame(width: 17, height: 17)
            .overlay(alignment: .bottomTrailing) {
                // Over the ring only a question for the user is worth the clutter.
                if wait == nil ? state != .idle : state == .needsInput {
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
                    StillSpinner().frame(width: 9, height: 9)
                } else {
                    Spinner().frame(width: 9, height: 9)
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
    var color: Color?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color ?? levelColor(percent))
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
        // A used-up limit shows even when it is turned off, to explain the ring.
        let windows = Array(all.filter { store.settings.shows($0) || ($0.isFull && !$0.isScoped) }.prefix(2))
        HStack(spacing: 10) {
            BadgedLogo(provider: provider, state: state, wait: store.usage[provider]?.wait())
            if all.isEmpty {
                Text(store.usage[provider]?.error == nil ? "Checking…" : "No data")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                    .frame(width: 92, alignment: .leading)
            } else if !windows.isEmpty {
                HStack(spacing: 6) {
                    ForEach(windows) { w in
                        let wait = w.wait()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(wait?.text ?? "\(Int(w.percent.rounded()))%")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundColor(wait == nil ? .primary : spentColor)
                                .fixedSize()
                            Bar(percent: w.percent, height: 3, color: wait == nil ? nil : spentColor)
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
        let all = store.settings.showSessions ? store.sessions.filter { $0.provider == provider } : []
        let sessions = Array(all.prefix(4))
        // Jobs still going that the list has no room for.
        let unlisted = all.dropFirst(4).filter { $0.state >= .working }.count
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
            if unlisted > 0 {
                Text("+\(unlisted) more in progress")
                    .font(.system(size: 10)).foregroundColor(.secondary)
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

/// The small round close button that appears over the bar's corner on hover, like a notification's.
struct HideButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundColor(.primary.opacity(hovering ? 0.9 : 0.6))
                .frame(width: 14, height: 14)
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                .contentShape(Circle().inset(by: -3))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Hide floating bar (bring it back from the menu bar)")
        .accessibilityLabel("Hide floating bar")
    }
}

/// The widget at its natural size, in either form. The window is sized to match it.
struct WidgetContent: View {
    @ObservedObject var store: Store
    let expanded: Bool
    /// True when the details open upwards, so closing them moves down.
    var opensUpward = false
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
                        Text(store.updatedText).font(.system(size: 10)).foregroundColor(.secondary)
                        Spacer()
                        if store.settings.showsFloating {
                            IconButton(symbol: "eye.slash", help: "Hide floating bar (bring it back from the menu bar)") {
                                store.hideWidget()
                            }
                        }
                        IconButton(symbol: "arrow.clockwise", help: "Refresh usage", action: store.refreshUsage)
                            .disabled(!store.refreshing.isEmpty)
                        IconButton(symbol: "gearshape", help: "Settings", action: openSettings)
                        IconButton(symbol: opensUpward ? "chevron.down" : "chevron.up", help: "Collapse") { store.expanded = false }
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
}

/// One timing for the window and what is inside it, so they move together.
enum Motion {
    static let duration = 0.28
    /// Quick to leave, gentle to settle, like the system's own panels.
    static let curve: (Float, Float, Float, Float) = (0.2, 0.9, 0.25, 1)

    static var animation: Animation {
        .timingCurve(Double(curve.0), Double(curve.1), Double(curve.2), Double(curve.3), duration: duration)
    }
}

/// Fills the window. A click anywhere that is not a button opens or closes the details.
struct WidgetView: View {
    @ObservedObject var store: Store
    @ObservedObject var layout: WidgetLayout
    var openSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    /// The corner that stays put while the window changes size.
    private var anchor: UnitPoint {
        let a = layout.alignment
        return UnitPoint(x: a.horizontal == .leading ? 0 : a.horizontal == .trailing ? 1 : 0.5,
                         y: a.vertical == .bottom ? 1 : 0)
    }

    private var attention: Bool { store.providers.contains { store.state(of: $0) == .needsInput } }

    var body: some View {
        ZStack(alignment: layout.alignment) {
            WidgetContent(store: store, expanded: store.expanded,
                          opensUpward: layout.alignment.vertical == .bottom, openSettings: openSettings)
                .id(store.expanded)
                // The details grow out of the small bar and shrink back into it.
                .transition(store.expanded && !reduceMotion
                    ? .scale(scale: 0.5, anchor: anchor).combined(with: .opacity) : .opacity)
        }
            .animation(Motion.animation, value: store.expanded)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                   alignment: layout.alignment)
            .contentShape(Rectangle())
            .onTapGesture { store.expanded.toggle() }
            .overlay(RoundedRectangle(cornerRadius: 13)
                .strokeBorder(attention ? Color.orange : Color.primary.opacity(0.12),
                              lineWidth: attention ? 1.5 : 0.5)
                .allowsHitTesting(false))
            .overlay(alignment: .topLeading) {
                if hovering && !store.expanded && store.settings.showsFloating {
                    HideButton { hovering = false; store.hideWidget() }
                        .padding(3)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .clipped()
    }
}
