import AppKit
import SwiftUI

/// Where the camera notch is, on the screen that has one.
struct NotchGeometry {
    let screen: NSScreen
    /// The notch itself, in screen coordinates.
    let rect: NSRect

    static var current: NotchGeometry? {
        // For trying the notch view on a Mac or display without one.
        if CommandLine.arguments.contains("--fake-notch"), let s = NSScreen.main {
            return NotchGeometry(screen: s, rect: NSRect(x: s.frame.midX - 92, y: s.frame.maxY - 32,
                                                         width: 185, height: 32))
        }
        for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
            guard let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { continue }
            let height = s.safeAreaInsets.top
            return NotchGeometry(screen: s, rect: NSRect(x: left.maxX, y: s.frame.maxY - height,
                                                         width: right.minX - left.maxX, height: height))
        }
        return nil
    }
}

extension Settings {
    /// The meter sits around the notch: chosen, and there is a notch to sit around.
    var showsNotch: Bool { showWidget && widgetStyle == .notch && NotchGeometry.current != nil }
    /// The meter is the small floating bar, which is also where the notch style falls back to.
    var showsFloating: Bool { showWidget && !showsNotch }
}

/// What the notch shows right now.
final class NotchModel: ObservableObject {
    @Published var expanded = false
    /// A job that just finished or needs the user, shown for a few seconds.
    @Published var pulse: AgentSession?
    @Published var notchSize = CGSize(width: 185, height: 32)
    /// The black shape, in the window's own coordinates with the origin at the top left.
    var shape: CGRect = .zero
    var onTap: () -> Void = {}
}

/// The notch's outline: square at the top, with small outward curves that meet the screen edge,
/// and rounded at the bottom like the notch itself.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let radius = min(radius, (r.height - flare) / 2, (r.width - flare * 2) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare, y: r.minY + flare),
                       control: CGPoint(x: r.minX + flare, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + flare, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare + radius, y: r.maxY),
                       control: CGPoint(x: r.minX + flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - flare, y: r.maxY - radius),
                       control: CGPoint(x: r.maxX - flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - flare, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// One limit, as a figure over a thin bar, for the space beside the notch.
/// The figure lines up with the bar's outer end, so the two sides of the notch mirror each other.
struct NotchFigure: View {
    let window: UsageWindow
    /// Which side of the notch this sits on.
    var alignment: HorizontalAlignment = .leading

    static let width: CGFloat = 36

    var body: some View {
        let wait = window.wait()
        VStack(alignment: alignment, spacing: 3) {
            Text(wait?.text ?? "\(Int(window.percent.rounded()))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(wait == nil ? .white : spentColor)
                .lineLimit(1)
                .fixedSize()
            Bar(percent: window.percent, height: 3, color: wait == nil ? nil : spentColor)
                .frame(width: Self.width)
        }
        .help("\(window.label): \(Int(window.percent.rounded()))% used" + (window.resets.map { ", resets \($0)" } ?? ""))
    }
}

/// Names a limit, such as "7D", in the place a logo would take, when one provider shows two limits.
struct WindowTag: View {
    let window: UsageWindow

    var body: some View {
        Text(window.shortLabel)
            .font(.system(size: 8, weight: .bold, design: .rounded))
            .foregroundColor(.white.opacity(0.7))
            .fixedSize()
            .frame(width: 17, height: 17)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.white.opacity(0.12)))
            .help(window.label)
    }
}

/// The meter drawn around the camera notch: figures on both sides, details below on hover.
struct NotchView: View {
    @ObservedObject var store: Store
    @ObservedObject var model: NotchModel
    var openSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room on each side of the notch.
    static let ear: CGFloat = 72
    /// How far the top corners curve out to meet the screen edge.
    static let flare: CGFloat = 6

    private var collapsedWidth: CGFloat { model.notchSize.width + Self.ear * 2 }

    private var width: CGFloat {
        if model.expanded { return max(collapsedWidth, 320) }
        if model.pulse != nil { return max(collapsedWidth, 340) }
        return collapsedWidth
    }

    private var motion: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ears.frame(height: model.notchSize.height)
                if model.expanded {
                    details.transition(.opacity)
                } else if let pulse = model.pulse {
                    pulseRow(pulse).transition(.opacity)
                }
            }
            .frame(width: width)
            .padding(.horizontal, Self.flare)
            .background(NotchShape(flare: Self.flare, radius: model.expanded ? 18 : 11).fill(Color.black))
            .shadow(color: .black.opacity(model.expanded ? 0.35 : 0), radius: 10, y: 4)
            .background(GeometryReader { g in
                let frame = g.frame(in: .named("notch"))
                Color.clear
                    .onAppear { model.shape = frame }
                    .onChange(of: frame) { model.shape = $0 }
            })
            .contentShape(Rectangle())
            .onTapGesture { model.onTap() }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: "notch")
        .environment(\.colorScheme, .dark)
        .animation(motion, value: model.expanded)
        .animation(motion, value: model.pulse?.id)
    }

    /// The limits the user chose to see, plus any used-up one, which explains a stopped job.
    private func windows(_ provider: Provider) -> [UsageWindow] {
        let all = store.usage[provider]?.windows ?? []
        return Array(all.filter { store.settings.shows($0) || ($0.isFull && !$0.isScoped) }.prefix(2))
    }

    private var ears: some View {
        let shown = store.providers
        return HStack(spacing: 0) {
            if let first = shown.first {
                HStack(spacing: 7) {
                    BadgedLogo(provider: first, state: store.state(of: first), wait: store.usage[first]?.wait())
                    figure(first, windows(first).first, alignment: .leading)
                }
            } else {
                Image(systemName: "gauge.medium").foregroundColor(.secondary)
            }
            Spacer(minLength: model.notchSize.width + 8)
            if shown.count > 1 {
                HStack(spacing: 7) {
                    figure(shown[1], windows(shown[1]).first, alignment: .trailing)
                    BadgedLogo(provider: shown[1], state: store.state(of: shown[1]),
                               wait: store.usage[shown[1]]?.wait())
                }
            } else if let only = shown.first, windows(only).count > 1 {
                let second = windows(only)[1]
                HStack(spacing: 7) {
                    figure(only, second, alignment: .trailing)
                    WindowTag(window: second)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder
    private func figure(_ provider: Provider, _ window: UsageWindow?, alignment: HorizontalAlignment) -> some View {
        if let window {
            NotchFigure(window: window, alignment: alignment)
        } else {
            Text(store.usage[provider]?.error == nil ? "…" : "–")
                .font(.system(size: 11)).foregroundColor(.secondary)
                .frame(width: NotchFigure.width, alignment: Alignment(horizontal: alignment, vertical: .center))
        }
    }

    private var details: some View {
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
                IconButton(symbol: "eye.slash", help: "Hide (bring it back from the menu bar)") { store.hideWidget() }
                IconButton(symbol: "arrow.clockwise", help: "Refresh usage", action: store.refreshUsage)
                    .disabled(!store.refreshing.isEmpty)
                IconButton(symbol: "gearshape", help: "Settings", action: openSettings)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private func pulseRow(_ session: AgentSession) -> some View {
        HStack(spacing: 7) {
            StateIcon(state: session.state).frame(width: 11, height: 11)
            Text(session.state == .needsInput ? "\(session.provider.title) needs you"
                                              : "\(session.provider.title) finished")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(session.state == .needsInput ? .orange : .white)
            Text(session.title.isEmpty ? session.folder : session.title)
                .font(.system(size: 11)).foregroundColor(.secondary)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 24)
        .padding(.bottom, 6)
    }
}

/// A window that may cover the menu bar and never takes focus.
final class NotchPanel: NSPanel {
    var onRightClick: (NSEvent) -> Void = { _ in }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar and its icons, below menus that open from it.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Ordinary windows are kept below the menu bar. This one belongs in it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown { return onRightClick(event) }
        super.sendEvent(event)
    }
}

/// Shows the meter around the notch, opens the details on hover or on click as the user chose,
/// and lights up for a few seconds when a job finishes or needs the user.
final class NotchController: NSObject {
    let panel = NotchPanel()
    let model = NotchModel()
    private let store: Store
    private var monitors: [Any] = []
    /// Checks the pointer while the details are open, in case a move event is missed.
    private var watch: Timer?
    private var opening: DispatchWorkItem?
    private var closing: DispatchWorkItem?
    private var pulseEnd: DispatchWorkItem?
    /// False after a click closes the details, until the pointer leaves, so they do not reopen at once.
    private var armed = true

    /// Big enough for the open details. Only the black shape takes clicks.
    private static let size = NSSize(width: 480, height: 640)
    private static let openDelay = 0.18
    private static let closeDelay = 0.3

    init(store: Store, openSettings: @escaping () -> Void) {
        self.store = store
        super.init()
        let content = FirstClickHostingView(
            rootView: NotchView(store: store, model: model, openSettings: openSettings))
        content.sizingOptions = []
        content.appearance = NSAppearance(named: .darkAqua)
        content.autoresizingMask = [.width, .height]
        panel.contentView = content
        model.onTap = { [weak self] in self?.tapped() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applyVisibility() {
        guard store.settings.showsNotch, let notch = NotchGeometry.current else {
            panel.orderOut(nil)
            stopTracking()
            setExpanded(false)
            model.pulse = nil
            return
        }
        model.notchSize = notch.rect.size
        let size = Self.size
        panel.setFrame(NSRect(x: notch.rect.midX - size.width / 2, y: notch.screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        startTracking()
    }

    @objc private func screensChanged() {
        applyVisibility()
    }

    /// Lights up the notch with a job that just finished or needs the user.
    func pulse(_ session: AgentSession) {
        guard panel.isVisible, !model.expanded else { return }
        model.pulse = session
        pulseEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.model.pulse = nil }
        pulseEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + (session.state == .needsInput ? 8 : 5), execute: end)
    }

    // MARK: Pointer

    private func startTracking() {
        guard monitors.isEmpty else { return }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in self?.track() }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            self?.track()
            return event
        }) {
            monitors.append(local)
        }
    }

    private func stopTracking() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        watch?.invalidate()
        watch = nil
    }

    /// The black shape on screen.
    private var shapeOnScreen: NSRect {
        let s = model.shape, f = panel.frame
        return NSRect(x: f.minX + s.minX, y: f.maxY - s.maxY, width: s.width, height: s.height)
    }

    private func track() {
        guard panel.isVisible else { return }
        // A little extra at the top, where the pointer stops against the screen edge.
        var area = shapeOnScreen.insetBy(dx: -1, dy: 0)
        area.size.height += 2
        let inside = area.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        if inside {
            closing?.cancel()
            closing = nil
            guard store.settings.notchOpening == .hover, !model.expanded, armed, opening == nil else { return }
            let open = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.opening = nil
                if self.shapeOnScreen.insetBy(dx: -1, dy: -2).contains(NSEvent.mouseLocation) {
                    self.setExpanded(true)
                }
            }
            opening = open
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.openDelay, execute: open)
        } else {
            armed = true
            opening?.cancel()
            opening = nil
            guard model.expanded, closing == nil else { return }
            let close = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.closing = nil
                self.setExpanded(false)
            }
            closing = close
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDelay, execute: close)
        }
    }

    private func tapped() {
        opening?.cancel()
        opening = nil
        if model.expanded {
            armed = false
            setExpanded(false)
        } else {
            setExpanded(true)
        }
    }

    private func setExpanded(_ open: Bool) {
        guard model.expanded != open else { return }
        model.expanded = open
        if open {
            pulseEnd?.cancel()
            model.pulse = nil
            store.detailsShown()
            watch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.track() }
        } else {
            watch?.invalidate()
            watch = nil
            store.acknowledge()
        }
    }

    // MARK: Pictures

    /// The notch in one of its states, drawn against a stand-in menu bar, for `--snapshot`.
    static func picture(store: Store, expanded: Bool, pulse: AgentSession?) -> NSBitmapImageRep? {
        let model = NotchModel()
        model.expanded = expanded
        model.pulse = pulse
        let height: CGFloat = expanded ? 460 : 90
        let root = ZStack(alignment: .top) {
            Color(white: 0.85)
            Color(white: 0.93).frame(height: 32).frame(maxHeight: .infinity, alignment: .top)
            NotchView(store: store, model: model)
        }
        let view = NSHostingView(rootView: root.frame(width: 460, height: height))
        view.appearance = NSAppearance(named: .darkAqua)
        view.frame = NSRect(x: 0, y: 0, width: 460, height: height)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
