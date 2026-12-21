// Turning a host's pointer into UIKit touches for one window: hit test, the gesture
// recognizers on the hit view and its ancestors first, then the responder chain. The scene
// routes the pointer over its windows through one router; a tree hosted inside another
// framework's scene (SwiftUIWeb's representables, decision 0014) owns its own.

@preconcurrency @MainActor
final class TouchRouter {
    private var activeTouch: UITouch?
    /// Whether a press is in progress (a pointer move then drags rather than hovers).
    var isPressing: Bool { activeTouch != nil }

    /// Forgets a press in flight (the windows went away under it: `UIKitScene.removeAllWindows`).
    func dropActiveTouch() {
        activeTouch = nil
        activeEvent = nil
        leftWindowInBegan = false
    }
    private var activeEvent: UIEvent?
    private var leftWindowInBegan = false
    private var lastTapTime: Double = 0
    private var lastTapLocation = CGPoint.zero

    /// Whether a touch is in progress.
    var isTracking: Bool { activeTouch != nil }
    /// The view the touch in progress landed on.
    var hitView: UIView? { activeTouch?.view }

    /// A press at `point` (in `window`'s coordinates).
    func pointerDown(at point: CGPoint, in window: UIWindow, type: PointerType, time: Double) {
        UIKitScene.shared.focusSystem.showsFocusRing = false   // a touch hides the keyboard's focus ring
        let hit = window.hitTest(window.convert(point, from: nil), with: nil)
        let touch = UITouch(at: point, in: window, view: hit, type: type == .touch ? .direct : .indirectPointer, timestamp: time)
        if time - lastTapTime < 0.35, abs(point.x - lastTapLocation.x) < 20, abs(point.y - lastTapLocation.y) < 20 { touch.tapCount = 2 }
        lastTapTime = time
        lastTapLocation = point
        let event = UIEvent(type: .touches, timestamp: time)
        event.touches = [touch]
        activeTouch = touch
        activeEvent = event
        // Gesture recognizers on the hit view and its ancestors see the touch first.
        var recognizers: [UIGestureRecognizer] = []
        var view: UIView? = hit
        while let v = view {
            recognizers += (v.gestureRecognizers ?? []).filter { $0.isEnabled && ($0.delegate?.gestureRecognizer($0, shouldReceive: touch) ?? true) }
            view = v.superview
        }
        touch.gestureRecognizers = recognizers
        MenuPresenter.touchBegan(touch, hit: hit)
        for recognizer in recognizers { recognizer.outcomeThisTouch = nil; recognizer.deferredState = nil }
        for recognizer in recognizers { recognizer.touchesBegan([touch], with: event) }
        Self.arbitrate(recognizers)
        leftWindowInBegan = false
        if !recognizers.contains(where: { $0.hasRecognized && $0.cancelsTouchesInView }) {
            let wasInWindow = hit?.window != nil
            hit?.touchesBegan([touch], with: event)
            leftWindowInBegan = wasInWindow && hit?.window == nil
        }
        // A press outside the first responder ends its editing (one on its input accessory,
        // the toolbar above the keyboard, does not).
        let scene = UIKitScene.shared
        let onAccessory = hit.map { view in scene.dockedInputAccessory.map { view.isDescendant(of: $0) } ?? false } ?? false
        if let responder = scene.firstResponder as? UIView, responder.window === window, !onAccessory,
           hit !== responder, !(hit?.isDescendant(of: responder) ?? false) {
            _ = responder.resignFirstResponder()
        }
        scene.setNeedsFrame()
    }

    func pointerMoved(to point: CGPoint, time: Double) {
        guard let touch = activeTouch, let event = activeEvent else { return }
        touch.previousWindowLocation = touch.windowLocation
        touch.windowLocation = point
        touch.timestamp = time
        event.timestamp = time
        touch.phase = .moved
        MenuPresenter.touchMoved(touch)
        let wasRecognized = touch.gestureRecognizers?.contains { $0.hasRecognized && $0.cancelsTouchesInView } ?? false
        for recognizer in touch.gestureRecognizers ?? [] { recognizer.touchesMoved([touch], with: event) }
        Self.arbitrate(touch.gestureRecognizers ?? [])
        let recognized = touch.gestureRecognizers?.contains { $0.hasRecognized && $0.cancelsTouchesInView } ?? false
        if recognized, !wasRecognized {
            touch.phase = .cancelled
            touch.view?.touchesCancelled([touch], with: event)
            touch.phase = .moved
        } else if !recognized {
            touch.view?.touchesMoved([touch], with: event)
        }
        UIKitScene.shared.setNeedsFrame()
    }

    /// The press ended at `point`; `cancelled` delivers a cancellation instead (the host's scroll
    /// view took the touch).
    func pointerUp(at point: CGPoint, time: Double, cancelled: Bool = false) {
        guard let touch = activeTouch, let event = activeEvent else { return }
        let cancelled = cancelled || MenuPresenter.touchEnded(touch)
        touch.previousWindowLocation = touch.windowLocation
        touch.windowLocation = point
        touch.timestamp = time
        event.timestamp = time
        let recognized = touch.gestureRecognizers?.contains { $0.hasRecognized && $0.cancelsTouchesInView } ?? false
        touch.phase = cancelled ? .cancelled : .ended
        if touch.phase == .cancelled {
            for recognizer in touch.gestureRecognizers ?? [] { recognizer.touchesCancelled([touch], with: event) }
            if !recognized { touch.view?.touchesCancelled([touch], with: event) }
        } else {
            for recognizer in touch.gestureRecognizers ?? [] { recognizer.touchesEnded([touch], with: event) }
            Self.arbitrate(touch.gestureRecognizers ?? [], touchEnded: true)
            let nowRecognized = touch.gestureRecognizers?.contains { $0.cancelsTouchesInView && $0.hasRecognizedThisFrame } ?? false
            if !recognized {
                if nowRecognized {
                    touch.view?.touchesCancelled([touch], with: event)
                } else if leftWindowInBegan, let view = touch.view, view.window == nil {
                    // iOS sends a view that left its window during its touchesBegan no touchesEnded when the finger
                    // lifts (measured with simflow's ControlsApp). A view that leaves later is unmeasured and still
                    // hears touchesEnded below.
                    view._pressDidEndOutsideWindow([touch], with: event)
                } else {
                    touch.view?.touchesEnded([touch], with: event)
                }
            }
        }
        for recognizer in touch.gestureRecognizers ?? [] { recognizer.hasRecognizedThisFrame = false; recognizer.outcomeThisTouch = nil; recognizer.deferredState = nil }
        activeTouch = nil
        activeEvent = nil
        leftWindowInBegan = false
        UIKitScene.shared.setNeedsFrame()
    }
}

extension TouchRouter {
    /// Decides between the recognizers sharing a touch after an event pass: a transition held
    /// back by a failure requirement goes through once the required recognizers failed (or
    /// fails when one of them recognized; at the touch's end an undecided requirement counts as
    /// failed); then, as only one recognizer recognizes at a time, the recognizers still
    /// possible fail when another has begun or recognized, unless a delegate lets the two
    /// recognize simultaneously.
    static func arbitrate(_ recognizers: [UIGestureRecognizer], touchEnded: Bool = false) {
        var changed = true
        var passes = 0
        while changed, passes < 8 {
            changed = false
            passes += 1
            for recognizer in recognizers where recognizer.deferredState != nil {
                let required = recognizer.requiredToFail(among: recognizers)
                if required.contains(where: { $0.outcomeThisTouch == .recognized || $0.hasRecognized }) {
                    recognizer.applyTransition(to: .failed)
                    changed = true
                } else if touchEnded || required.allSatisfy({ $0.outcomeThisTouch == .failed }) {
                    recognizer.applyTransition(to: recognizer.deferredState ?? .failed)
                    changed = true
                }
            }
        }
        let winners = recognizers.filter { $0.hasRecognized || $0.hasRecognizedThisFrame }
        guard !winners.isEmpty else { return }
        for recognizer in recognizers where recognizer.state == .possible && recognizer.outcomeThisTouch == nil && !recognizer.hasRecognizedThisFrame {
            if winners.contains(where: { !$0.canRecognizeSimultaneously(with: recognizer) }) {
                recognizer.applyTransition(to: .failed)
            }
        }
    }
}

extension UIView {
    /// Appends the semantics nodes of this view's subtree, in paint order: an accessibility
    /// element contributes itself and (unless it is a control) its descendants' elements.
    func collectSemantics(into nodes: inout [SemanticsNode]) {
        guard !isHidden, alpha > 0.01, !accessibilityElementsHidden else { return }
        if let hosted = _hostedSemantics() {
            // A hosting view's elements come in its coordinates: move them to the window's.
            let origin = convert(CGPoint.zero, to: nil)
            for var element in hosted {
                element.frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
                if var input = element.textInput {
                    input.textRect = input.textRect.offsetBy(dx: origin.x, dy: origin.y)
                    element.textInput = input
                }
                nodes.append(element)
            }
            return
        }
        if let node = semanticsNode() {
            nodes.append(node)
            if !(self is UIControl) { collectChildSemantics(into: &nodes) }
            return
        }
        collectChildSemantics(into: &nodes)
    }

    /// The children's elements: `accessibilityElements` in its order when set (views only),
    /// else the subviews in paint order; a modal subview hides its siblings.
    private func collectChildSemantics(into nodes: inout [SemanticsNode]) {
        if let elements = accessibilityElements {
            for case let view as UIView in elements { view.collectSemantics(into: &nodes) }
            return
        }
        if let modal = subviews.last(where: { $0.accessibilityViewIsModal && !$0.isHidden }) {
            modal.collectSemantics(into: &nodes)
            return
        }
        for subview in subviews { subview.collectSemantics(into: &nodes) }
    }

    /// The view in this subtree reported under `identifier` in the semantics tree.
    func descendant(withSemanticsIdentifier identifier: Int) -> UIView? {
        if semanticsIdentifier == identifier { return self }
        for subview in subviews {
            if let found = subview.descendant(withSemanticsIdentifier: identifier) { return found }
        }
        return nil
    }

    /// The nearest scroll view at or above this view that scrolls, with the axes it moves on.
    var enclosingScrollAxes: (horizontal: Bool, vertical: Bool) {
        var view: UIView? = self
        while let v = view {
            if let scroll = v as? UIScrollView, scroll.isScrollEnabled {
                let content = scroll.contentSize
                return (content.width > scroll.bounds.width + 0.5, content.height > scroll.bounds.height + 0.5)
            }
            view = v.superview
        }
        return (false, false)
    }
}
