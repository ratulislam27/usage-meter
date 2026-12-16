import AppKit
import Combine
import SwiftUI

/// A borderless panel that floats above everything and never takes focus from the app in use.
final class FloatingPanel: NSPanel {
    var onDragStart: () -> Void = {}
    var onRightClick: (NSEvent) -> Void = { _ in }
    private var downAt: NSPoint?
    private var dragging = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 140, height: 52),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Must come after isFloatingPanel, which would otherwise lower the level again.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Dragging anywhere moves the panel. A click without movement reaches the views as usual.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown:
            onRightClick(event)
            return
        case .leftMouseDown:
            downAt = event.locationInWindow
            dragging = false
        case .leftMouseDragged:
            if dragging { return }
            if let start = downAt,
               hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 {
                dragging = true
                cancelPress(event)
                onDragStart()
                performDrag(with: event)
                return
            }
        case .leftMouseUp:
            downAt = nil
            if dragging {
                dragging = false
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    /// Releases the press far outside the window, so a drag never counts as a click.
    private func cancelPress(_ event: NSEvent) {
        if let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [],
            timestamp: event.timestamp, windowNumber: windowNumber, context: nil,
            eventNumber: event.eventNumber, clickCount: 1, pressure: 0) {
            super.sendEvent(up)
        }
    }
}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Which corner the content hangs from while the window changes size.
final class WidgetLayout: ObservableObject {
    @Published var alignment: Alignment = .topLeading
}

/// Places, sizes and animates the panel, both as the floating widget and as the pop-up for the Dock icon.
final class WidgetController: NSObject {
    let panel = FloatingPanel()
    private let store: Store
    private let layout = WidgetLayout()
    /// Top-left corner of the small widget. Only dragging changes it, so closing always returns here.
    private var home = NSPoint.zero
    private var compactSize = NSSize(width: 140, height: 52)
    private var wasExpanded = false
    /// Where the panel is heading while it is being animated.
    private var goal: NSRect?
    /// Set while the Dock pop-up is fading away.
    private var closing = false
    private var userMoved = false
    /// Set while the panel is open as the pop-up for the Dock icon.
    private var peekPoint: NSPoint?
    private var peekClosedAt = Date.distantPast
    private var outsideClicks: Any?
    private var watch: AnyCancellable?

    private var peeking: Bool { peekPoint != nil }

    init(store: Store, openSettings: @escaping () -> Void) {
        self.store = store
        super.init()

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 13)

        let content = FirstClickHostingView(
            rootView: WidgetView(store: store, layout: layout, openSettings: openSettings))
        content.sizingOptions = []
        content.autoresizingMask = [.width, .height]
        content.frame = background.bounds
        background.addSubview(content)
        panel.contentView = background

        restoreHome()
        panel.onDragStart = { [weak self] in self?.userMoved = true }
        NotificationCenter.default.addObserver(
            self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: panel)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // The notice arrives before the value changes, so act on the next turn of the run loop.
        watch = store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
        update()
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Showing

    func applyVisibility() {
        if peeking || closing { return }
        if store.settings.showsFloating {
            update()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    /// Opens or closes the details next to the pointer, for clicks on the Dock icon.
    func togglePeek(at point: NSPoint) {
        if peeking { return endPeek() }
        // The click that closed the pop-up must not reopen it.
        if Date().timeIntervalSince(peekClosedAt) < 0.8 { return }
        peekPoint = point
        store.expanded = true
        update(animated: false)
        // Rises out of the Dock.
        let shown = panel.frame
        panel.alphaValue = 0
        panel.setFrame(shown.offsetBy(dx: 0, dy: -Self.slide), display: true)
        panel.orderFrontRegardless()
        goal = shown
        animate({ $0.alphaValue = 1; $0.setFrame(shown, display: true) }) { [weak self] in
            guard let self, self.goal == shown else { return }
            self.goal = nil
            self.panel.invalidateShadow()
        }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in self?.endPeek()
        }
    }

    private func endPeek() {
        guard peeking else { return }
        peekPoint = nil
        peekClosedAt = Date()
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        closing = true
        goal = nil
        let lower = panel.frame.offsetBy(dx: 0, dy: -Self.slide)
        animate({ $0.alphaValue = 0; $0.setFrame(lower, display: true) }) { [weak self] in
            guard let self else { return }
            self.panel.orderOut(nil)
            self.closing = false
            self.store.expanded = false
            self.wasExpanded = false
            // Back to the small bar at its own place, without flying across the screen.
            self.update(animated: false)
            self.panel.alphaValue = 1
            self.applyVisibility()
        }
    }

    // MARK: Animation

    /// How far the Dock pop-up travels as it appears and goes.
    private static let slide: CGFloat = 14

    private func animate(_ changes: (FloatingPanel) -> Void, then done: @escaping () -> Void = {}) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = still ? 0 : Motion.duration
            let c = Motion.curve
            context.timingFunction = CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
            changes(panel.animator())
        }, completionHandler: done)
    }

    // MARK: Size and position

    private func size(expanded: Bool) -> NSSize {
        let size = NSHostingView(rootView: WidgetContent(store: store, expanded: expanded)).fittingSize
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    private func update(animated: Bool? = nil) {
        if closing { return }
        if peeking && !store.expanded { return endPeek() }
        compactSize = size(expanded: false)
        let wanted = target(for: store.expanded ? size(expanded: true) : compactSize)
        // A change that arrives mid-animation must not cut the animation short.
        let moving = animated ?? (store.expanded != wasExpanded || goal != nil)
        wasExpanded = store.expanded
        guard wanted != goal ?? panel.frame else { return }

        userMoved = false
        if moving && panel.isVisible {
            goal = wanted
            animate({ $0.setFrame(wanted, display: true) }) { [weak self] in
                guard let self, self.goal == wanted else { return }
                self.goal = nil
                self.panel.invalidateShadow()
            }
        } else {
            goal = nil
            panel.setFrame(wanted, display: true)
            panel.invalidateShadow()
        }
    }

    private func area(around point: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func clamp(_ frame: NSRect, to area: NSRect) -> NSRect {
        var f = frame
        f.origin.x = max(min(f.origin.x, area.maxX - f.width), area.minX)
        f.origin.y = max(min(f.origin.y, area.maxY - f.height), area.minY)
        return f
    }

    private var compactFrame: NSRect {
        NSRect(x: home.x, y: home.y - compactSize.height, width: compactSize.width, height: compactSize.height)
    }

    /// The widget opens away from the nearest screen edges.
    private func corner() -> (right: Bool, bottom: Bool) {
        let compact = compactFrame
        let area = area(around: NSPoint(x: compact.midX, y: compact.midY))
        return (compact.midX > area.midX, compact.midY < area.midY)
    }

    private func target(for size: NSSize) -> NSRect {
        if let point = peekPoint {
            align(.bottom)
            let frame = NSRect(x: point.x - size.width / 2, y: point.y + 24, width: size.width, height: size.height)
            return clamp(frame, to: area(around: point).insetBy(dx: 8, dy: 8))
        }
        let compact = compactFrame
        let (right, bottom) = corner()
        align(Alignment(horizontal: right ? .trailing : .leading, vertical: bottom ? .bottom : .top))
        let frame = NSRect(x: right ? compact.maxX - size.width : compact.minX,
                           y: bottom ? compact.minY : compact.maxY - size.height,
                           width: size.width, height: size.height)
        return clamp(frame, to: area(around: NSPoint(x: compact.midX, y: compact.midY)))
    }

    private func align(_ alignment: Alignment) {
        if layout.alignment != alignment { layout.alignment = alignment }
    }

    private func restoreHome() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "x") != nil {
            home = NSPoint(x: defaults.double(forKey: "x"), y: defaults.double(forKey: "top"))
            if NSScreen.screens.contains(where: { $0.frame.intersects(compactFrame) }) { return }
        }
        moveHomeToTopRight()
    }

    private func moveHomeToTopRight() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        home = NSPoint(x: area.maxX - compactSize.width - 12, y: area.maxY - 8)
    }

    func resetPosition() {
        moveHomeToTopRight()
        saveHome()
        update(animated: true)
    }

    private func saveHome() {
        UserDefaults.standard.set(Double(home.x), forKey: "x")
        UserDefaults.standard.set(Double(home.y), forKey: "top")
    }

    @objc private func moved() {
        guard userMoved, !peeking else { return }
        let frame = panel.frame
        if store.expanded {
            let (right, bottom) = corner()
            home = NSPoint(x: right ? frame.maxX - compactSize.width : frame.minX,
                           y: bottom ? frame.minY + compactSize.height : frame.maxY)
            // Dragging to the other half of the screen changes which way the details close.
            let now = corner()
            align(Alignment(horizontal: now.right ? .trailing : .leading, vertical: now.bottom ? .bottom : .top))
        } else {
            home = NSPoint(x: frame.minX, y: frame.maxY)
        }
        saveHome()
    }

    @objc private func screensChanged() {
        update(animated: false)
        // A notch may have come or gone, which decides between the notch and this bar.
        applyVisibility()
    }
}
