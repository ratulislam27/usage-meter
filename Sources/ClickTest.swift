import AppKit

/// `--clicktest` drives the widget with real mouse events and reports what happened.
/// It does not move the pointer and needs no special permissions.
final class ClickTest {
    private let store: Store
    private let panel: FloatingPanel
    private let settingsShown: () -> Bool
    private let peek: (NSPoint) -> Void
    private let notch: NotchController
    private var steps: [() -> Void] = []
    private var failures = 0

    init(store: Store, panel: FloatingPanel, notch: NotchController, settingsShown: @escaping () -> Bool,
         peek: @escaping (NSPoint) -> Void) {
        self.notch = notch
        self.store = store
        self.panel = panel
        self.settingsShown = settingsShown
        self.peek = peek
    }

    private func click(_ point: NSPoint, in window: NSPanel? = nil) {
        let target = window ?? panel
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                target.sendEvent(event)
            }
        }
    }

    /// The middle of the notch's ears row, in the notch window.
    private var notchEars: NSPoint {
        let shape = notch.model.shape
        return NSPoint(x: shape.minX + 30, y: notch.panel.frame.height - shape.minY - 14)
    }

    private func check(_ name: String, _ passed: Bool) {
        if !passed { failures += 1 }
        print("\(passed ? "PASS" : "FAIL")  \(name)  frame=\(panel.frame)")
        fflush(stdout)
    }

    /// Footer buttons, counted from the right edge: 0 collapse, 1 settings, 2 refresh, 3 hide.
    private func button(_ index: Int) -> NSPoint {
        NSPoint(x: panel.frame.width - 12 - 11 - CGFloat(index) * 26, y: 12 + 11)
    }

    private var centre: NSPoint { NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2) }

    func run() {
        let saved = (store.settings.showWidget, UserDefaults.standard.double(forKey: "x"),
                     UserDefaults.standard.double(forKey: "top"))
        let savedStyle = store.settings.widgetStyle
        var collapsedShape = CGRect.zero
        var start = NSRect.zero
        var heights: [CGFloat] = []
        // An animated change passes through sizes between the two ends.
        func sample() {
            heights = []
            for i in 1...14 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.035) {
                    heights.append(self.panel.frame.height)
                }
            }
        }
        func passedThrough(_ other: NSRect) -> Bool {
            let low = min(other.height, self.panel.frame.height), high = max(other.height, self.panel.frame.height)
            return heights.contains { $0 > low && $0 < high }
        }
        var open = NSRect.zero
        steps = [
            { start = self.panel.frame; self.click(self.centre); sample() },
            { self.check("click opens details", self.store.expanded && self.panel.frame.height > start.height + 50)
              self.check("opening is animated", passedThrough(start))
              open = self.panel.frame
              self.click(self.button(0)); sample() },
            { self.check("arrow closes", !self.store.expanded)
              self.check("closing is animated", passedThrough(open))
              self.check("returns to the same place", self.panel.frame == start)
              self.click(self.centre) },
            { self.check("opens again", self.store.expanded)
              self.click(NSPoint(x: 60, y: self.panel.frame.height - 20)) },
            { self.check("click on details closes", !self.store.expanded && self.panel.frame == start)
              self.click(self.centre) },
            { self.click(self.button(1)) },
            { self.check("gear opens Settings and details stay open", self.settingsShown() && self.store.expanded)
              self.click(self.button(0)) },
            { self.check("closes after Settings", !self.store.expanded && self.panel.frame == start)
              self.click(self.centre) },
            { self.click(self.button(3)) },
            { self.check("eye button hides the floating bar", !self.panel.isVisible && !self.store.expanded
                         && !self.store.settings.showWidget)
              self.store.settings.showWidget = true },
            { self.check("bar comes back small in the same place",
                         self.panel.isVisible && self.panel.frame == start)
              self.store.settings.showWidget = false },
            { self.check("floating widget hides", !self.panel.isVisible)
              self.peek(NSPoint(x: NSScreen.main!.visibleFrame.midX, y: 4)) },
            { let area = NSScreen.main!.visibleFrame
              self.check("Dock pop-up opens on screen", self.panel.isVisible && self.store.expanded
                         && area.contains(self.panel.frame))
              self.click(self.button(0)) },
            { self.check("Dock pop-up closes", !self.panel.isVisible && !self.store.expanded)
              self.store.settings.showWidget = true },
            { self.check("floating widget returns to the same place",
                         self.panel.isVisible && self.panel.frame == start)
              self.store.settings.widgetStyle = .notch },
            { if let geometry = NotchGeometry.current {
                  self.check("notch style hides the floating bar", !self.panel.isVisible)
                  self.check("notch sits on the notch", self.notch.panel.isVisible
                             && abs(self.notch.panel.frame.midX - geometry.rect.midX) < 1
                             && self.notch.panel.frame.maxY == geometry.screen.frame.maxY)
                  self.check("notch lets clicks through", self.notch.panel.ignoresMouseEvents)
                  collapsedShape = self.notch.model.shape
                  self.check("ears are wider than the notch", collapsedShape.width > geometry.rect.width + 100
                             && abs(collapsedShape.height - geometry.rect.height) < 1)
                  self.click(self.notchEars, in: self.notch.panel)
                  self.check("click on the notch opens details", self.notch.model.expanded)
              } else {
                  self.check("no notch: floating bar stays", self.panel.isVisible && !self.notch.panel.isVisible)
              } },
            { if NotchGeometry.current != nil {
                  self.check("details close once the pointer is away", !self.notch.model.expanded)
                  self.notch.pulse(AgentSession(id: "t", provider: .claude, title: "Test", folder: "",
                                                state: .needsInput, since: Date()))
              } },
            { if NotchGeometry.current != nil {
                  self.check("pulse widens the notch", self.notch.model.pulse != nil
                             && self.notch.model.shape.height > collapsedShape.height)
                  self.store.settings.showWidget = false
              } },
            { self.check("hiding hides the notch", !self.notch.panel.isVisible)
              self.store.settings.showWidget = true
              self.store.settings.widgetStyle = savedStyle },
            { self.check("floating bar back after notch", self.panel.isVisible && self.panel.frame == start) },
            { self.store.settings.showWidget = saved.0
              UserDefaults.standard.set(saved.1, forKey: "x")
              UserDefaults.standard.set(saved.2, forKey: "top")
              print(self.failures == 0 ? "ALL PASSED" : "\(self.failures) FAILED")
              NSApp.terminate(nil) },
        ]
        // Let usage figures arrive first, so the size does not change mid-test.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.next() }
    }

    private func next() {
        guard !steps.isEmpty else { return }
        steps.removeFirst()()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self.next() }
    }
}
