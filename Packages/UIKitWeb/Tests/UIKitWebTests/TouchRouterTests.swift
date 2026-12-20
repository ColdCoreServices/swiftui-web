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
    /// Measured on iOS with simflow's ControlsApp: a view that removes itself in `touchesBegan`
    /// hears neither `touchesEnded` nor `touchesCancelled` when the finger lifts.
    @Test func aViewThatLeftItsWindowHearsNoEndOfItsTouch() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        defer { scene.removeAllWindows() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let leaving = TouchPhaseLog(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        leaving.leavesOnBegan = true
        let staying = TouchPhaseLog(frame: CGRect(x: 200, y: 0, width: 100, height: 100))
        window.addSubview(leaving)
        window.addSubview(staying)
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 320, height: 200))

        scene.pointerDown(at: CGPoint(x: 50, y: 50), type: .touch, time: 0)
        scene.pointerUp(at: CGPoint(x: 50, y: 50), time: 0.1)
        #expect(leaving.superview == nil)
        #expect(leaving.phases == ["began"])

        scene.pointerDown(at: CGPoint(x: 250, y: 50), type: .touch, time: 1)
        scene.pointerUp(at: CGPoint(x: 250, y: 50), time: 1.1)
        #expect(staying.phases == ["began", "ended"])
    }
}
