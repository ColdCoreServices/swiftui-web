// The host's safe area (UIKitScene.hostSafeArea): a device frame around the page names the strips
// it covers, and the screen, the windows and their views read them as UIKit's safe area.
import Testing
import UIKit
import WebGraphics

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
}
