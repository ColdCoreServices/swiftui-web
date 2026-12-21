// Layer commits (Layers/LayerTreeCommit.swift): a still screen crosses once, an animation crosses
// once with its layers before it, a reset carries a running group's clock, and a scrubbed or paused
// group is sent again only when its clock stops matching the scene's.
import Foundation
import Testing
import UIKit
@testable import UIKitWebCore

@Suite @MainActor struct LayerTreeCommitTests {
    private func scene() -> (UIKitScene, UIView) {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.textEngine = try! Goldens.textEngine()
        scene.configureScreen(size: CGSize(width: 320, height: 400), scale: 2)
        let root = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.rootViewController = root
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 320, height: 400))
        return (scene, root.view)
    }

    private func commit(_ scene: UIKitScene, reset: Bool = false) -> [String: Any]? {
        guard let json = scene.layerCommit(scale: 2, wall: 0, reset: reset) else { return nil }
        return try! JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    }

    private func layers(_ commit: [String: Any]?) -> [[String: Any]] { commit?["layers"] as? [[String: Any]] ?? [] }
    private func groups(_ commit: [String: Any]?) -> [[String: Any]] { commit?["groups"] as? [[String: Any]] ?? [] }

    private func square(in root: UIView) -> UIView {
        let view = UIView(frame: CGRect(x: 10.25, y: 20, width: 100, height: 50))
        view.backgroundColor = .red
        root.addSubview(view)
        return view
    }

    @Test func aStillScreenCrossesOnceThenNothing() {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        let first = commit(scene, reset: true)
        #expect(first?["reset"] as? Bool == true)
        #expect((first?["size"] as? [String: Double]) == ["width": 320, "height": 400])
        let sent = layers(first).first { $0["id"] as? Int == view.layer.sceneID }
        #expect(sent?["background"] as? [Double] == [1, 0, 0, 1])
        #expect(sent?["parent"] as? Int == root.layer.sceneID)
        // Scrolled origin 10.25 rounds to 10.5 at 2 pixels a point: the phase is the quarter point left over.
        #expect((sent?["phase"] as? [String: Double])?["x"] == -0.25)
        #expect(commit(scene) == nil)
    }

    @Test func aRemovedViewIsRemoved() {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        let id = view.layer.sceneID
        view.removeFromSuperview()
        scene.layout(in: CGSize(width: 320, height: 400))
        #expect(commit(scene)?["remove"] as? [Int] == [id])
    }

    @Test func anAnimationCrossesOnceWithItsLayerBeforeIt() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 0.5) { view.alpha = 0.25 }
        scene.layout(in: CGSize(width: 320, height: 400))
        let json = try #require(scene.layerCommit(scale: 2, wall: 16, reset: false))
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        // The model opacity changed at once; the group carries the move from 1.
        #expect(layers(parsed).first { $0["id"] as? Int == view.layer.sceneID }?["opacity"] as? Double == 0.25)
        let group = try #require(groups(parsed).first)
        let entry = try #require((group["entries"] as? [[String: Any]])?.first)
        #expect(entry["property"] as? String == "opacity")
        #expect(entry["from"] as? Double == 1)
        #expect(entry["to"] as? Double == 0.25)
        #expect(group["duration"] as? Double == 0.5)
        #expect(group["running"] as? Bool == true)
        #expect(json.range(of: "\"layers\"")!.lowerBound < json.range(of: "\"groups\"")!.lowerBound)
        // The scene's clock moves the group as the viewer will: nothing to send.
        _ = scene.advanceFrame(elapsed: 0.1)
        scene.layout(in: CGSize(width: 320, height: 400))
        #expect(groups(commit(scene)).isEmpty)
    }

    @Test func aResetCarriesARunningGroupsClock() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        UIView.animate(withDuration: 1) { view.alpha = 0 }
        _ = commit(scene, reset: true)
        _ = scene.advanceFrame(elapsed: 0.25)
        let group = try #require(groups(commit(scene, reset: true)).first)
        #expect(group["elapsed"] as? Double == 0.25)
    }

    @Test func aFinishedGroupEnds() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 0.2) { view.alpha = 0.5 }
        let id = try #require(groups(commit(scene)).first?["id"] as? Int)
        _ = scene.advanceFrame(elapsed: 0.3)
        #expect(commit(scene)?["ended"] as? [Int] == [id])
    }

    @Test func aScrubbedAnimatorIsSentAgainStopped() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        let animator = UIViewPropertyAnimator(duration: 2, curve: .linear) { view.alpha = 0 }
        animator.fractionComplete = 0.25
        let scrubbed = try #require(groups(commit(scene)).first)
        #expect(scrubbed["running"] as? Bool == false)
        #expect(scrubbed["elapsed"] as? Double == 0.5)
        // A frame passes: a stopped group's clock stands still, as the viewer's does.
        _ = scene.advanceFrame(elapsed: 0.1)
        #expect(groups(commit(scene)).isEmpty)
        animator.fractionComplete = 0.75
        #expect(groups(commit(scene)).first?["elapsed"] as? Double == 1.5)
    }
}
