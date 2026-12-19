// UIAlertView (Containers/UIAlertView.swift): the iOS 2 alert that swift-2048 shows when a game is
// won or lost. show() presents an alert controller with its title, message and buttons; a tap on a
// button tells the delegate the button's index and dismisses the card.
import Testing
import UIKit

final class AlertViewRecorder: UIAlertViewDelegate {
    var clicked: [Int] = []
    func alertView(_ alertView: UIAlertView, clickedButtonAt buttonIndex: Int) { clicked.append(buttonIndex) }
}

@Suite @MainActor struct AlertViewTests {
    private func window() -> UIViewController {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.configureScreen(size: CGSize(width: 320, height: 500), scale: 2)
        let root = UIViewController()
        root.view.backgroundColor = .white
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        window.rootViewController = root
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 320, height: 500))
        return root
    }

    @Test func showPresentsTheCardWithItsButtons() throws {
        let root = window()
        let alert = UIAlertView(title: "Defeat", message: "You lost...", delegate: nil, cancelButtonTitle: "Cancel")
        #expect(alert.addButton(withTitle: "Again") == 1)
        #expect(alert.numberOfButtons == 2)
        #expect(alert.cancelButtonIndex == 0)
        #expect(alert.buttonTitle(at: 1) == "Again")
        #expect(!alert.isVisible)
        alert.show()
        UIKitScene.shared.layout(in: CGSize(width: 320, height: 500))
        #expect(alert.isVisible)
        let card = try #require(root.presentedViewController as? UIAlertController)
        #expect(card.title == "Defeat")
        #expect(card.message == "You lost...")
        #expect(card.actions.map(\.title) == ["Cancel", "Again"])
        #expect(card.actions.map(\.style) == [.cancel, .default])
        let labels = UIKitScene.shared.semanticsTree().map(\.label)
        #expect(labels.contains("Cancel") && labels.contains("Again"), "\(labels)")
    }

    /// swift-2048's own shape: no initializer arguments, one button, no cancel index.
    @Test func aTapTellsTheDelegateTheIndexAndDismisses() throws {
        let root = window()
        let scene = UIKitScene.shared
        let recorder = AlertViewRecorder()
        let alert = UIAlertView()
        alert.title = "Victory"
        alert.message = "You won!"
        alert.addButton(withTitle: "Cancel")
        alert.delegate = recorder
        #expect(alert.cancelButtonIndex == -1)
        alert.show()
        scene.layout(in: CGSize(width: 320, height: 500))
        let card = try #require(root.presentedViewController as? UIAlertController)
        #expect(card.actions.map(\.style) == [.default])
        let button = try #require(scene.semanticsTree().first { $0.label == "Cancel" })
        scene.pointerDown(at: CGPoint(x: button.frame.midX, y: button.frame.midY), type: .touch, time: 1)
        scene.pointerUp(at: CGPoint(x: button.frame.midX, y: button.frame.midY), time: 1.1)
        #expect(root.presentedViewController == nil)
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(recorder.clicked == [0])
        #expect(!alert.isVisible)
    }
}
