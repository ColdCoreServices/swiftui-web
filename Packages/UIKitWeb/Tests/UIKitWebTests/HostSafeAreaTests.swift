// The host's safe area (UIKitScene.hostSafeArea): a device frame around the page names the strips
// it covers, and the screen, the windows and their views read them as UIKit's safe area.
import Testing
import UIKit
import WebGraphics

/// A view that keeps a bar at its safe area's top, placed on every layout.
@MainActor private final class SafeAreaBarView: UIView {
    let bar = UIView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(bar)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: 0, y: safeAreaInsets.top, width: bounds.width, height: 10)
    }
}

/// A controller that counts its safe-area callbacks.
@MainActor private final class SafeAreaController: UIViewController {
    var changes = 0
    override func loadView() { view = SafeAreaBarView(frame: UIScreen.main.bounds) }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        changes += 1
    }
}

@Suite(.serialized) @MainActor struct HostSafeAreaTests {
    @Test func theScreenAndAWindowsViewsFollowTheHostSafeArea() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.configureScreen(size: CGSize(width: 393, height: 852), scale: 3)
        defer { scene.hostSafeArea = EdgeInsets() }
        let root = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = root
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 393, height: 852))
        #expect(root.view.safeAreaInsets == .zero)
        scene.hostSafeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        scene.layout(in: CGSize(width: 393, height: 852))
        #expect(UIScreen.main.safeAreaInsets == UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
        #expect(root.view.safeAreaInsets == UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
    }

    /// A change while the app runs (the page rewrites `data-safe-area`) asks the host for a frame,
    /// tells every controller on screen, and lays out again: a view placed at its safe area's top
    /// and a page sheet already up both move under the new status bar.
    @Test func aChangeWhileRunningAsksForAFrameAndLaysOutAgain() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.configureScreen(size: CGSize(width: 393, height: 852), scale: 3)
        defer { scene.hostSafeArea = EdgeInsets() }
        let root = SafeAreaController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = root
        window.makeKeyAndVisible()
        let sheet = SafeAreaController()
        root.present(sheet, animated: false)
        // The first frame after the presentation asks for one more while the sheet settles.
        for _ in 0..<2 {
            scene.layout(in: CGSize(width: 393, height: 852))
            _ = scene.render(scale: 3)
        }
        let bar = (root.view as? SafeAreaBarView)?.bar
        #expect(bar?.frame.minY == 0)
        #expect(!scene.needsFrame)
        scene.hostSafeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        #expect(scene.needsFrame)
        #expect(root.changes == 1 && sheet.changes == 1)
        scene.layout(in: CGSize(width: 393, height: 852))
        #expect(bar?.frame.minY == 59)
        #expect(sheet.view.convert(sheet.view.bounds, to: window).minY == 59)
    }
}
