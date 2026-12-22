// Layer commits (Layers/LayerTreeCommit.swift): a still screen crosses once, an animation crosses
// once with its layers before it, a reset carries a running group's clock, and a scrubbed or paused
// group is sent again only when its clock stops matching the scene's.
import Foundation
import Testing
import UIKit
@testable import UIKitWebCore

@MainActor private final class CountingLayer: CALayer {
    var displays = 0
    override func displayIfNeeded() {
        displays += 1
        super.displayIfNeeded()
    }
}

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
        // Scrolled origin 10.25 is 20.5 device pixels at 2 a point: the phase is the half pixel above pixel 20.
        #expect((sent?["phase"] as? [String: Double])?["x"] == 0.25)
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

    @Test func groupIDsRiseInTheOrderTheGroupsWereMadeWhateverTheTreeOrder() throws {
        let (scene, root) = scene()
        let early = square(in: root)
        let late = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) { late.alpha = 0.5 }
        UIView.animate(withDuration: 1) { early.alpha = 0.5 }
        scene.layout(in: CGSize(width: 320, height: 400))
        let sent = groups(commit(scene))
        func id(animating view: UIView) -> Int? {
            sent.first { (($0["entries"] as? [[String: Any]])?.first?["layer"] as? Int) == view.layer.sceneID }?["id"] as? Int
        }
        // Don't animate `early` before `late`: then group ids taken in walk order would pass this test too.
        #expect(try #require(id(animating: late)) < #require(id(animating: early)))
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

    @Test func aFinishedGroupEndsWithoutSendingItsLayerAgain() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 0.2) { view.alpha = 0.5 }
        let id = try #require(groups(commit(scene)).first?["id"] as? Int)
        _ = scene.advanceFrame(elapsed: 0.3)
        let ended = commit(scene)
        #expect(ended?["ended"] as? [Int] == [id])
        #expect(layers(ended).isEmpty)
    }

    @Test func aNestedBlocksOuterGroupIsRankedAfterTheInnerOneUntilTheInnerOneEnds() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) {
            // Don't drop this record: without one before the nested block, a dedup that keeps first places sends the same list.
            view.alpha = 0.8
            UIView.animate(withDuration: 0.3) { view.alpha = 0.5 }
            view.alpha = 0
        }
        scene.layout(in: CGSize(width: 320, height: 400))
        let started = commit(scene)
        func id(lasting duration: Double) -> Int? { groups(started).first { $0["duration"] as? Double == duration }?["id"] as? Int }
        let outer = try #require(id(lasting: 1))
        let inner = try #require(id(lasting: 0.3))
        #expect(outer < inner)
        let sent = layers(started).first { $0["id"] as? Int == view.layer.sceneID }
        #expect(sent?["rankedGroups"] as? [Int] == [inner, outer])
        _ = scene.advanceFrame(elapsed: 0.35)
        let later = commit(scene)
        #expect(later?["ended"] as? [Int] == [inner])
        let resent = try #require(layers(later).first { $0["id"] as? Int == view.layer.sceneID })
        #expect(resent["rankedGroups"] == nil)
    }

    @Test func aGroupStartedWhileAnotherRunsIsRankedAfterIt() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) { view.alpha = 0.5 }
        UIView.animate(withDuration: 0.5) { view.alpha = 0 }
        scene.layout(in: CGSize(width: 320, height: 400))
        let started = commit(scene)
        func id(lasting duration: Double) -> Int? { groups(started).first { $0["duration"] as? Double == duration }?["id"] as? Int }
        let first = try #require(id(lasting: 1))
        let second = try #require(id(lasting: 0.5))
        let sent = layers(started).first { $0["id"] as? Int == view.layer.sceneID }
        #expect(sent?["rankedGroups"] as? [Int] == [first, second])
    }

    @Test func aHiddenMaskIsSentHiddenSoItHidesWhatItMasks() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        let mask = CALayer()
        mask.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        mask.backgroundColor = UIColor.black.cgColor
        mask.isHidden = true
        view.layer.mask = mask
        scene.layout(in: CGSize(width: 320, height: 400))
        let sent = try #require(layers(commit(scene, reset: true)).first { $0["id"] as? Int == mask.sceneID })
        #expect(sent["maskOf"] as? Int == view.layer.sceneID)
        #expect(sent["hidden"] as? Bool == true)
    }

    @Test func aLayerWithNoFinitePlaceIsNotSent() {
        let (scene, root) = scene()
        let view = square(in: root)
        view.layer.position = CGPoint(x: CGFloat.nan, y: 10)
        scene.layout(in: CGSize(width: 320, height: 400))
        #expect(!layers(commit(scene, reset: true)).contains { $0["id"] as? Int == view.layer.sceneID })
    }

    @Test func theFocusRingCrossesAsARootAfterTheWindows() throws {
        let (scene, root) = scene()
        let button = UIButton(type: .system, primaryAction: UIAction(title: "Go") { _ in })
        button.frame = CGRect(x: 20, y: 20, width: 100, height: 32)
        root.addSubview(button)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        #expect(scene.keyDown(KeyEvent(key: .tab, characters: "", modifiers: [])))
        scene.layout(in: CGSize(width: 320, height: 400))
        let overlay = try #require(layers(commit(scene)).first { $0["id"] as? Int == LayerTreeCommitter.overlayID })
        #expect(overlay["parent"] is NSNull)
        #expect(overlay["index"] as? Int == 1)
        #expect(((overlay["content"] as? [String: Any])?["ops"] as? [Double])?.isEmpty == false)
        button.removeFromSuperview()
        scene.layout(in: CGSize(width: 320, height: 400))
        #expect((commit(scene)?["remove"] as? [Int])?.contains(LayerTreeCommitter.overlayID) == true)
    }

    @Test func aCappedStepReanchorsTheViewersClock() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) { view.alpha = 0 }
        scene.layout(in: CGSize(width: 320, height: 400))
        let start = try #require(scene.layerCommit(scale: 2, wall: 1000, reset: false))
        let startAt = try #require((try JSONSerialization.jsonObject(with: Data(start.utf8)) as? [String: Any])?["at"] as? Double)
        _ = scene.advanceFrame(elapsed: 0.016)
        #expect(scene.layerCommit(scale: 2, wall: 1016, reset: false) == nil)
        // A 250 ms frame is capped at 100 ms: the clock falls behind the wall, and a commit with no changes re-anchors it.
        _ = scene.advanceFrame(elapsed: 0.1)
        let json = try #require(scene.layerCommit(scale: 2, wall: 1266, reset: false))
        let anchor = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(abs((anchor["at"] as? Double ?? 0) - (startAt + 0.116)) < 1e-9)
        #expect(anchor["wall"] as? Double == 1266)
        #expect(anchor["layers"] == nil && anchor["groups"] == nil)
    }

    @Test func aFrameThatOnlyMovesTheClockDoesNotWalkTheTree() throws {
        let (scene, root) = scene()
        let counted = CountingLayer()
        counted.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        root.layer.addSublayer(counted)
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) { view.alpha = 0 }
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = scene.layerCommit(scale: 2, wall: 0, reset: false)
        let visits = counted.displays
        _ = scene.advanceFrame(elapsed: 0.016)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = scene.layerCommit(scale: 2, wall: 16, reset: false)
        #expect(counted.displays == visits)
        counted.backgroundColor = UIColor.blue.cgColor
        _ = scene.advanceFrame(elapsed: 0.016)
        scene.layout(in: CGSize(width: 320, height: 400))
        let sent = layers(commit(scene)).first { $0["id"] as? Int == counted.sceneID }
        #expect(sent?["background"] as? [Double] == [0, 0, 1, 1])
    }

    @Test func aPinnedFaceIsEveryFamily() {
        for family in ["system", "system-rounded", "system-serif", "system-monospaced", "HelveticaNeue-Bold"] {
            let font = DisplayFont(ResolvedFont(family: family, size: 17, weight: .regular, italic: false, textStyle: nil, profile: "iOS"))
            #expect(DisplayListEncoder.cssFont(font, pinned: "Inter, sans-serif") == "400 17px Inter, sans-serif")
            #expect(!DisplayListEncoder.cssFont(font, pinned: nil).contains("Inter"))
        }
    }

    @Test func anAnimatorPausedWithNoOtherChangeIsSentAgainStopped() throws {
        let (scene, root) = scene()
        let view = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        let animator = UIViewPropertyAnimator(duration: 2, curve: .linear) { view.alpha = 0 }
        animator.startAnimation()
        #expect(groups(commit(scene)).first?["running"] as? Bool == true)
        _ = scene.advanceFrame(elapsed: 0.5)
        _ = commit(scene)
        animator.pauseAnimation()
        let paused = try #require(groups(commit(scene)).first)
        #expect(paused["running"] as? Bool == false)
        #expect(paused["elapsed"] as? Double == 0.5)
    }

    @Test func aZPositionChangeWhileAGroupRunsReordersTheSiblings() throws {
        let (scene, root) = scene()
        let below = square(in: root)
        _ = square(in: root)
        let pulse = square(in: root)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        UIView.animate(withDuration: 1) { pulse.alpha = 0.2 }
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene)
        _ = scene.advanceFrame(elapsed: 0.016)
        _ = commit(scene)
        below.layer.zPosition = 1
        let sent = layers(commit(scene)).first { $0["id"] as? Int == below.layer.sceneID }
        #expect(sent?["index"] as? Int == 2)
    }

    @Test func aResetForANewScaleCarriesTheFocusRing() throws {
        let (scene, root) = scene()
        let button = UIButton(type: .system, primaryAction: UIAction(title: "Go") { _ in })
        button.frame = CGRect(x: 20, y: 20, width: 100, height: 32)
        root.addSubview(button)
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene, reset: true)
        #expect(scene.keyDown(KeyEvent(key: .tab, characters: "", modifiers: [])))
        scene.layout(in: CGSize(width: 320, height: 400))
        _ = commit(scene)
        let json = try #require(scene.layerCommit(scale: 3, wall: 0, reset: false))
        let rescaled = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        #expect(rescaled?["reset"] as? Bool == true)
        #expect(layers(rescaled).contains { $0["id"] as? Int == LayerTreeCommitter.overlayID })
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
