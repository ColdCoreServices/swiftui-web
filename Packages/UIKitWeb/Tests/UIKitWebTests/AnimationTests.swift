// UIView.animate (Layers/LayerAnimation.swift): the model changes at once, painting follows the
// eased interpolation as the scene's clock advances, completions run at the end, and
// performWithoutAnimation applies changes directly.
import Testing
import UIKit
@testable import UIKitWebCore

@Suite @MainActor struct AnimationTests {
    private func window() -> UIWindow {
        UIKitScene.shared.removeAllWindows()
        UIKitScene.shared.configureScreen(size: CGSize(width: 200, height: 200), scale: 2)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.makeKeyAndVisible()
        return window
    }

    private func fills(_ window: UIWindow) -> [String] {
        UIKitScene.shared.layout(in: CGSize(width: 200, height: 200))
        return UIKitScene.shared.render(scale: 2, background: false).commands.map(\.description).filter { $0.hasPrefix("fillRect") || $0.hasPrefix("beginGroup") }
    }

    @Test func framesInterpolateAndComplete() {
        let window = window()
        let box = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        box.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        window.addSubview(box)
        var completed = false
        UIView.animate(withDuration: 1, delay: 0, options: .curveLinear, animations: {
            box.frame = CGRect(x: 100, y: 0, width: 20, height: 20)
        }, completion: { _ in completed = true })
        // The model moved at once; painting still shows the start.
        #expect(box.frame.minX == 100)
        #expect(UIKitScene.shared.isAnimating)
        #expect(fills(window).contains("fillRect(0, 0, 20, 20) #FF0000"))
        // Half way: the box is half way.
        #expect(UIKitScene.shared.advanceFrame(elapsed: 0.5))
        #expect(fills(window).contains("fillRect(50, 0, 20, 20) #FF0000"))
        #expect(!completed)
        // The end: the model's frame, the completion, no more frames.
        #expect(!UIKitScene.shared.advanceFrame(elapsed: 0.6))
        #expect(fills(window).contains("fillRect(100, 0, 20, 20) #FF0000"))
        #expect(completed)
        #expect(!UIKitScene.shared.isAnimating)
    }

    /// The canvas host paints only when the scene asks for a frame: every step of a running
    /// animation asks, the finishing one included (swift-2048's page sheet stopped half way up
    /// until the next touch painted it).
    @Test func eachAnimationStepAsksForAFrame() {
        let window = window()
        let box = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        box.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        window.addSubview(box)
        UIView.animate(withDuration: 1, delay: 0, options: .curveLinear, animations: {
            box.frame = CGRect(x: 100, y: 0, width: 20, height: 20)
        })
        _ = fills(window)
        #expect(!UIKitScene.shared.needsFrame)
        #expect(UIKitScene.shared.advanceFrame(elapsed: 0.5))
        #expect(UIKitScene.shared.needsFrame)
        #expect(fills(window).contains("fillRect(50, 0, 20, 20) #FF0000"))
        #expect(!UIKitScene.shared.advanceFrame(elapsed: 0.6))
        #expect(UIKitScene.shared.needsFrame)
        #expect(fills(window).contains("fillRect(100, 0, 20, 20) #FF0000"))
        #expect(!UIKitScene.shared.advanceFrame(elapsed: 1.0 / 60))
        #expect(!UIKitScene.shared.needsFrame)
    }

    /// Inside its delay an animation shows its start values: the clock runs but no frame is asked
    /// for until the values move (a toast faded out after two seconds repainted an unchanged screen).
    @Test func aDelayedAnimationAsksForFramesOnceItMoves() {
        let window = window()
        let box = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        box.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        window.addSubview(box)
        UIView.animate(withDuration: 1, delay: 1, options: .curveLinear, animations: {
            box.frame = CGRect(x: 100, y: 0, width: 20, height: 20)
        })
        _ = fills(window)
        #expect(UIKitScene.shared.advanceFrame(elapsed: 0.5))
        #expect(!UIKitScene.shared.needsFrame)
        #expect(UIKitScene.shared.advanceFrame(elapsed: 0.75))
        #expect(UIKitScene.shared.needsFrame)
        #expect(fills(window).contains("fillRect(25, 0, 20, 20) #FF0000"))
        #expect(!UIKitScene.shared.advanceFrame(elapsed: 1))
    }

    @Test func easingAndOpacity() {
        let window = window()
        let box = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        box.backgroundColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        window.addSubview(box)
        UIView.animate(withDuration: 2) {
            box.alpha = 0
            box.frame.origin.x = 100
        }
        _ = UIKitScene.shared.advanceFrame(elapsed: 0.5)
        // Ease in-out at a quarter of the way is behind linear (0.129 of the distance).
        let commands = fills(window)
        let group = commands.first { $0.hasPrefix("beginGroup") }
        #expect(group != nil && group!.contains("0.87"), "\(commands)")
        #expect(commands.contains { $0.hasPrefix("fillRect(12.5, 0, 20, 20)") || $0.hasPrefix("fillRect(13, 0, 20, 20)") }, "\(commands)")
    }

    @Test func withoutAnimationAppliesAtOnce() {
        let window = window()
        let box = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        box.backgroundColor = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        window.addSubview(box)
        UIView.animate(withDuration: 1) {
            UIView.performWithoutAnimation { box.frame.origin.x = 60 }
        }
        #expect(fills(window).contains("fillRect(60, 0, 20, 20) #00FF00"))
        #expect(!UIKitScene.shared.isAnimating)
    }

    @Test func curves() {
        #expect(abs(AnimationCurve.easeInOut.value(at: 0.5) - 0.5) < 1e-6)
        #expect(AnimationCurve.easeIn.value(at: 0.25) < 0.25)
        #expect(AnimationCurve.easeOut.value(at: 0.25) > 0.25)
        #expect(abs(AnimationCurve.spring(damping: 1, velocity: 0).value(at: 1) - 1) < 0.01)
        #expect(AnimationCurve.spring(damping: 0.5, velocity: 0).value(at: 0.3) > 1)   // an underdamped spring overshoots
    }
}

/// Core Animation (Layers/CAAnimation.swift): explicit animations drive the presented value and
/// leave the model, removed on completion unless the fill mode keeps them; key paths reach
/// components; transactions animate standalone layers implicitly and run completions.
@Suite @MainActor struct CoreAnimationTests {
    final class Stops: CAAnimationDelegate {
        var stops: [Bool] = []
        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { stops.append(flag) }
    }

    private func setUp() -> (UIKitScene, UIView) {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.configureScreen(size: CGSize(width: 200, height: 200), scale: 2)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let box = UIView(frame: CGRect(x: 20, y: 20, width: 40, height: 40))
        box.backgroundColor = .systemBlue
        window.addSubview(box)
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 200, height: 200))
        return (scene, box)
    }

    @Test func basicAnimationDrivesThePresentedValueAndIsRemoved() {
        let (scene, box) = setUp()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.5
        fade.timingFunction = CAMediaTimingFunction(name: .linear)
        let stops = Stops()
        fade.delegate = stops
        box.layer.add(fade, forKey: "fade")
        #expect(box.layer.animationKeys() == ["fade"])
        #expect(scene.isAnimating)
        _ = scene.advanceFrame(elapsed: 0.25)
        #expect(box.alpha == 1)   // the model stays
        #expect(abs(box.layer.presented(.opacity, model: .scalar(1)).scalar - 0.5) < 0.01)
        _ = scene.advanceFrame(elapsed: 0.3)
        #expect(box.layer.presented(.opacity, model: .scalar(1)).scalar == 1)   // removed on completion: back to the model
        #expect(box.layer.animationKeys() == nil)
        #expect(stops.stops == [true])
    }

    @Test func fillModeForwardsKeepsTheFinalValueUntilRemoved() {
        let (scene, box) = setUp()
        let move = CABasicAnimation(keyPath: "position.x")
        move.toValue = 150.0
        move.duration = 0.2
        move.fillMode = .forwards
        move.isRemovedOnCompletion = false
        box.layer.add(move, forKey: "move")
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(box.layer.presented(.position, model: .point(box.layer.position)).point.x == 150)
        #expect(box.layer.position.x == 40)
        #expect(box.layer.animationKeys() == ["move"])
        box.layer.removeAnimation(forKey: "move")
        #expect(box.layer.presented(.position, model: .point(box.layer.position)).point.x == 40)
    }

    @Test func repeatingAndAutoreversingRunsTwiceAsLong() {
        let (scene, box) = setUp()
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 2.0
        pulse.duration = 0.2
        pulse.autoreverses = true
        pulse.repeatCount = 2
        pulse.timingFunction = CAMediaTimingFunction(name: .linear)
        box.layer.add(pulse, forKey: "pulse")
        _ = scene.advanceFrame(elapsed: 0.3)   // second half-cycle, reversing: 0.5 of the way back
        let mid = box.layer.presented(.transform, model: .transform(.identity)).transform.a
        #expect(abs(mid - 1.5) < 0.05)
        _ = scene.advanceFrame(elapsed: 0.3)   // 0.6 s: still running (0.8 total)
        #expect(scene.isAnimating)
        _ = scene.advanceFrame(elapsed: 0.3)
        #expect(!scene.isAnimating)
    }

    @Test func transactionsAnimateStandaloneLayers() {
        let (scene, box) = setUp()
        let shape = CAShapeLayer()
        shape.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        box.layer.addSublayer(shape)
        _ = scene.render(scale: 2)   // the first commit: a layer configured before it shows its values at once
        var completed = false
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.4)
        CATransaction.setCompletionBlock { completed = true }
        shape.opacity = 0
        CATransaction.commit()
        #expect(shape.opacity == 0)
        #expect(scene.isAnimating)
        _ = scene.advanceFrame(elapsed: 0.2)
        #expect(shape.presented(.opacity, model: .scalar(0)).scalar > 0.05)
        #expect(!completed)
        _ = scene.advanceFrame(elapsed: 0.3)
        #expect(completed)
        // Disabled actions apply at once; a view's backing layer never animates implicitly.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.opacity = 1
        box.layer.opacity = 0.5
        CATransaction.commit()
        #expect(!scene.isAnimating)
        // Outside a transaction a standalone layer's change animates over 0.25 s from the next frame.
        shape.opacity = 0.2
        _ = scene.advanceFrame(elapsed: 0.1)
        #expect(scene.isAnimating)
        #expect(shape.presented(.opacity, model: .scalar(0.2)).scalar > 0.3)
        _ = scene.advanceFrame(elapsed: 0.3)
        #expect(!scene.isAnimating)
    }
}

/// UIViewPropertyAnimator (Layers/PropertyAnimator.swift): starting, pausing, scrubbing,
/// reversing, stopping and finishing over the animation groups.
@Suite @MainActor struct PropertyAnimatorTests {
    private func setUp() -> (UIKitScene, UIView) {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.configureScreen(size: CGSize(width: 200, height: 200), scale: 2)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let box = UIView(frame: CGRect(x: 0, y: 20, width: 40, height: 40))
        window.addSubview(box)
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 200, height: 200))
        return (scene, box)
    }

    private func presentedX(_ box: UIView) -> CGFloat {
        box.layer.presented(.position, model: .point(box.layer.position)).point.x
    }

    @Test func startPauseScrubAndFinish() {
        let (scene, box) = setUp()
        var ended: UIViewAnimatingPosition?
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { box.frame.origin.x = 100 }
        animator.addCompletion { ended = $0 }
        #expect(animator.state == .inactive)
        animator.startAnimation()
        #expect(animator.state == .active && animator.isRunning)
        #expect(box.frame.origin.x == 100)   // the model moved at once; painting interpolates
        _ = scene.advanceFrame(elapsed: 0.25)
        #expect(abs(presentedX(box) - 45) < 0.5)   // centre from 20 to 120, a quarter of the way
        animator.pauseAnimation()
        #expect(!animator.isRunning)
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(abs(presentedX(box) - 45) < 0.5)   // paused: still there
        animator.fractionComplete = 0.75
        #expect(abs(presentedX(box) - 95) < 0.5)
        animator.startAnimation()
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(ended == .end)
        #expect(animator.state == .inactive)
        #expect(presentedX(box) == 120)
    }

    @Test func reversingPlaysBackAndStoppingHolds() {
        let (scene, box) = setUp()
        var ended: UIViewAnimatingPosition?
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { box.frame.origin.x = 100 }
        animator.addCompletion { ended = $0 }
        animator.startAnimation()
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(abs(presentedX(box) - 70) < 0.5)
        animator.isReversed = true
        _ = scene.advanceFrame(elapsed: 0.25)
        #expect(abs(presentedX(box) - 45) < 0.5)   // heading back to 20
        animator.stopAnimation(true)
        #expect(animator.state == .stopped)
        #expect(abs(box.layer.position.x - 45) < 0.5)   // the model holds the presented value
        animator.finishAnimation(at: .current)
        #expect(ended == .current)
        #expect(animator.state == .inactive)

        let second = UIViewPropertyAnimator(duration: 0.5, curve: .easeInOut) { box.frame.origin.x = 0 }
        var secondEnd: UIViewAnimatingPosition?
        second.addCompletion { secondEnd = $0 }
        second.startAnimation()
        second.stopAnimation(false)
        #expect(secondEnd == .current)
        #expect(second.state == .inactive)
    }
}
