// Touches (Events/TouchRouter.swift): which view hears each phase of a press.
import Testing
@testable import UIKitWebCore
#if os(WASI)
import WebFoundation
#else
import Foundation
#endif

@MainActor final class TouchPhaseLog: UIView {
    var phases: [String] = []
    var leavesOnBegan = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        phases.append("began")
        if leavesOnBegan { removeFromSuperview() }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { phases.append("moved") }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { phases.append("ended") }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { phases.append("cancelled") }
}

// Serialized: every test drives the one shared `UIKitScene`.
@Suite(.serialized) @MainActor struct TouchRouterTests {
    private func window(with views: UIView...) -> UIWindow {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        for view in views { window.addSubview(view) }
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 320, height: 200))
        return window
    }

    private func leavingView() -> TouchPhaseLog {
        let view = TouchPhaseLog(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.leavesOnBegan = true
        return view
    }

    /// Measured on iOS with simflow's ControlsApp: a view that removes itself in `touchesBegan`
    /// hears neither `touchesEnded` nor `touchesCancelled` when the finger lifts.
    @Test func aViewThatLeftItsWindowHearsNoEndOfItsTouch() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let leaving = leavingView()
        let staying = TouchPhaseLog(frame: CGRect(x: 200, y: 0, width: 100, height: 100))
        _ = window(with: leaving, staying)

        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 0)
        scene.pointerUp(at: CGPoint(x: 50, y: 50), time: 0.1)
        #expect(leaving.superview == nil)
        #expect(leaving.phases == ["began"])

        scene.pointerDown(at: CGPoint(x: 250, y: 50), type: .touch, time: 1)
        scene.pointerUp(at: CGPoint(x: 250, y: 50), time: 1.1)
        #expect(staying.phases == ["began", "ended"])
    }

    /// Unmeasured on iOS, so these keep what the fork did before: a cancel still reaches a view
    /// that left its window when the host takes the press, or a recognizer takes it at the lift
    /// or mid-drag.
    @Test func aViewThatLeftItsWindowStillHearsACancel() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }

        let byHost = leavingView()
        _ = window(with: byHost)
        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 0)
        scene.pointerUp(at: CGPoint(x: -1, y: -1), time: 0.1)
        #expect(byHost.phases == ["began", "cancelled"])

        let byTap = leavingView()
        let tapWindow = window(with: byTap)
        tapWindow.addGestureRecognizer(UITapGestureRecognizer())
        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 1)
        scene.pointerUp(at: CGPoint(x: 50, y: 50), time: 1.1)
        #expect(byTap.phases == ["began", "cancelled"])

        let byPan = leavingView()
        let panWindow = window(with: byPan)
        panWindow.addGestureRecognizer(UIPanGestureRecognizer())
        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 2)
        scene.pointerMoved(to: CGPoint(x: 90, y: 50), time: 2.1)
        scene.pointerUp(at: CGPoint(x: 90, y: 50), time: 2.2)
        #expect(byPan.phases.contains("cancelled") && !byPan.phases.contains("ended"), "\(byPan.phases)")
    }

    /// A control that left its window still stops its press when the finger lifts: a stepper
    /// that removes itself on its first step steps no more, and draws unpressed.
    @Test func aControlThatLeftItsWindowStopsItsPress() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let stepper = UIStepper()
        stepper.frame.origin = CGPoint(x: 16, y: 16)
        stepper.addAction(UIAction { _ in stepper.removeFromSuperview() }, for: .valueChanged)
        var ends: [String] = []
        stepper.addAction(UIAction { _ in ends.append("up inside") }, for: .touchUpInside)
        stepper.addAction(UIAction { _ in ends.append("up outside") }, for: .touchUpOutside)
        stepper.addAction(UIAction { _ in ends.append("cancel") }, for: .touchCancel)
        _ = window(with: stepper)

        scene.pointerDown(at: CGPoint(x: 16 + 70, y: 32), type: .touch, time: 0)
        #expect(stepper.value == 1 && stepper.superview == nil)
        scene.pointerUp(at: CGPoint(x: 16 + 70, y: 32), time: 0.1)
        _ = scene.advanceFrame(elapsed: 1)
        #expect(stepper.value == 1)
        #expect(!stepper.isHighlighted && !stepper.isTracking)
        #expect(ends.isEmpty, "\(ends)")
    }

    /// The end reaches a control above the hit view, as `touchesEnded` would have: a button whose
    /// own subview took the hit stops its press.
    @Test func aControlStopsItsPressWhenItsSubviewTookTheHit() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let button = UIButton(frame: CGRect(x: 0, y: 0, width: 100, height: 44))
        button.addSubview(UIView(frame: button.bounds))
        button.addAction(UIAction { _ in button.removeFromSuperview() }, for: .touchDown)
        _ = window(with: button)

        scene.pointerDown(at: CGPoint(x: 50, y: 22), type: .touch, time: 0)
        #expect(button.superview == nil && button.isTracking)
        scene.pointerUp(at: CGPoint(x: 50, y: 22), time: 0.1)
        #expect(!button.isTracking && !button.isHighlighted)
    }

    final class HighlightLog: UIControl {
        var highlightWrites = 0
        override var isHighlighted: Bool { didSet { highlightWrites += 1 } }
    }

    final class PressTaker: UIView {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { superview?.removeFromSuperview() }
    }

    /// A control whose subview took `touchesBegan` itself never tracked the press, so the end
    /// leaves its state alone, as `touchesEnded` would.
    @Test func aControlThatNeverTookThePressKeepsItsState() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let control = HighlightLog(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        control.addSubview(PressTaker(frame: control.bounds))
        _ = window(with: control)

        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 0)
        #expect(control.superview == nil && !control.isTracking)
        scene.pointerUp(at: CGPoint(x: 50, y: 50), time: 0.1)
        #expect(control.highlightWrites == 0)
    }

    final class TrackingLog: UIControl {
        var calls: [String] = []
        override func endTracking(_ touch: UITouch?, with event: UIEvent?) { calls.append("end") }
        override func cancelTracking(with event: UIEvent?) { calls.append(event == nil ? "cancel, no event" : "cancel") }
    }

    /// A control that left its window hears its tracking end through `cancelTracking(with: nil)`,
    /// Apple's documented call for a view removed from its window.
    @Test func aControlThatLeftItsWindowCancelsItsTracking() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let control = TrackingLog(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        control.addAction(UIAction { _ in control.removeFromSuperview() }, for: .touchDown)
        _ = window(with: control)

        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 0)
        scene.pointerUp(at: CGPoint(x: 50, y: 50), time: 0.1)
        #expect(control.calls == ["cancel, no event"])
    }

    /// Unmeasured on iOS, so this keeps what the fork did before: a view that leaves its window
    /// after its `touchesBegan`, here when a tap that cancels no touches removes its container at
    /// the lift, still hears `touchesEnded`.
    @Test func aControlRemovedAtTheLiftStillEndsItsPress() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let dismiss = UITapGestureRecognizer { [weak container] _ in container?.removeFromSuperview() }
        dismiss.cancelsTouchesInView = false
        container.addGestureRecognizer(dismiss)
        let button = UIButton(frame: CGRect(x: 16, y: 16, width: 100, height: 44))
        var ends: [String] = []
        button.addAction(UIAction { _ in ends.append("up inside") }, for: .touchUpInside)
        container.addSubview(button)
        _ = window(with: container)

        scene.pointerDown(at: CGPoint(x: 40, y: 30), type: .touch, time: 0)
        scene.pointerUp(at: CGPoint(x: 40, y: 30), time: 0.1)
        #expect(container.superview == nil)
        #expect(ends == ["up inside"])
    }
}
