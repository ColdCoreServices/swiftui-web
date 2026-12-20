// Trees hosted in another framework's scene (App/UIKitHostedTree.swift): what the host hears.
import Testing
@testable import UIKitWebCore
#if os(WASI)
import WebFoundation
#else
import Foundation
#endif

// Serialized: every test drives the one shared `UIKitScene`.
@Suite(.serialized) @MainActor struct HostedTreeTests {
    /// The host lays the tree out again only for a change inside it. A change to a view in no
    /// window or in a window of the scene, a timer that waits, and an animation of a view
    /// elsewhere each made every hosted tree's host measure its whole SwiftUI tree again (a
    /// waiting timer did it on every frame).
    @Test func theHostLaysOutAgainOnlyForAChangeInsideTheTree() {
        let scene = UIKitScene.shared
        let tree = UIKitHostedTree()
        defer { tree.dismantle() }
        let content = UIView()
        tree.setRootView(content)
        tree.layout(size: CGSize(width: 100, height: 100))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let inScene = UIView()
        window.addSubview(inScene)
        window.makeKeyAndVisible()
        defer { scene.remove(window) }
        var layouts = 0
        tree.onNeedsFrame = { layouts += 1 }
        tree.onNeedsRepaint = {}

        let alone = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        alone.setNeedsLayout()
        alone.layer.setNeedsDisplay()
        inScene.setNeedsLayout()
        inScene.layer.setNeedsDisplay()
        let timer = scene.schedule(after: 5) {}
        defer { timer.cancel() }
        UIView.animate(withDuration: 0.1) { alone.alpha = 0 }
        _ = tree.advanceFrame(elapsed: 0.05, key: 1)
        _ = tree.advanceFrame(elapsed: 0.1, key: 2)
        #expect(layouts == 0)

        content.setNeedsLayout()
        #expect(layouts == 1)
    }
}
