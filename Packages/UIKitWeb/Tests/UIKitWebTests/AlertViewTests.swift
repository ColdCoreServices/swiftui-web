// UIAlertView (Containers/UIAlertView.swift): the iOS 2 alert that swift-2048 shows when a game is
// won or lost. show() presents an alert controller with its title, message and buttons from a
// window of its own; a tap on a button tells the delegate the button's index and dismisses the card.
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
        #expect(root.presentedViewController == nil)
        let card = try #require(shownCard())
        #expect(card.title == "Defeat")
        #expect(card.message == "You lost...")
        #expect(card.actions.map(\.title) == ["Cancel", "Again"])
        #expect(card.actions.map(\.style) == [.cancel, .default])
        let labels = UIKitScene.shared.semanticsTree().map(\.label)
        #expect(labels.contains("Cancel") && labels.contains("Again"), "\(labels)")
    }

    /// The card on screen: the alert controller its own window's root presents.
    private func shownCard() -> UIAlertController? {
        UIKitScene.shared.windows.last?.rootViewController?.presentedViewController as? UIAlertController
    }

    private func tap(_ label: String) throws {
        let scene = UIKitScene.shared
        let button = try #require(scene.semanticsTree().first { $0.label == label })
        scene.pointerDown(at: CGPoint(x: button.frame.midX, y: button.frame.midY), type: .touch, time: 1)
        scene.pointerUp(at: CGPoint(x: button.frame.midX, y: button.frame.midY), time: 1.1)
    }

    /// Shows swift-2048's alert as swift-2048 does, keeping no reference to it: no initializer
    /// arguments, one button, no cancel index.
    private func showVictory(delegate: AlertViewRecorder) {
        let alert = UIAlertView()
        alert.title = "Victory"
        alert.message = "You won!"
        alert.addButton(withTitle: "Cancel")
        alert.delegate = delegate
        alert.show()
    }

    /// Nothing but the card holds the alert view, yet a tap reaches its delegate; the card's window
    /// then leaves and the app's window is key again.
    @Test func aTapTellsTheDelegateTheIndexAndDismisses() throws {
        let root = window()
        let scene = UIKitScene.shared
        let recorder = AlertViewRecorder()
        showVictory(delegate: recorder)
        scene.layout(in: CGSize(width: 320, height: 500))
        #expect(scene.windows.count == 2)
        #expect(shownCard()?.actions.map(\.style) == [.default])
        try tap("Cancel")
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(recorder.clicked == [0])
        #expect(scene.windows.count == 1)
        #expect(UIApplication.shared.keyWindow?.rootViewController === root)
    }

    /// The card sits in its own window, as on iOS: the app presents and dismisses its own
    /// controllers while it shows, and the card stays.
    @Test func theAppPresentsAndDismissesWhileTheCardShows() throws {
        let root = window()
        let scene = UIKitScene.shared
        let alert = UIAlertView(title: "Saving", message: nil, delegate: nil, cancelButtonTitle: "OK")
        alert.show()
        let sheet = UIViewController()
        root.present(sheet, animated: false)
        scene.layout(in: CGSize(width: 320, height: 500))
        #expect(root.presentedViewController === sheet)
        root.dismiss(animated: false)
        scene.layout(in: CGSize(width: 320, height: 500))
        #expect(root.presentedViewController == nil)
        #expect(alert.isVisible)
        #expect(shownCard()?.title == "Saving")
    }

    /// Of two alert views on screen, dismissing the first takes only its card: the second keeps its
    /// button, and no delegate hears of a tap.
    @Test func dismissingOneOfTwoCardsLeavesTheOther() throws {
        _ = window()
        let scene = UIKitScene.shared
        let recorder = AlertViewRecorder()
        let loading = UIAlertView(title: "Loading", message: nil, delegate: recorder, cancelButtonTitle: nil)
        loading.show()
        let error = UIAlertView(title: "Error", message: nil, delegate: recorder, cancelButtonTitle: "OK")
        error.show()
        scene.layout(in: CGSize(width: 320, height: 500))
        #expect(scene.semanticsTree().map(\.label).contains("Loading"))
        loading.dismiss(withClickedButtonIndex: 0, animated: false)
        scene.layout(in: CGSize(width: 320, height: 500))
        #expect(!loading.isVisible && error.isVisible)
        #expect(shownCard()?.title == "Error")
        let labels = scene.semanticsTree().map(\.label)
        #expect(labels.contains("OK") && !labels.contains("Loading"), "\(labels)")
        #expect(recorder.clicked.isEmpty)
        try tap("OK")
        _ = scene.advanceFrame(elapsed: 0.5)
        #expect(recorder.clicked == [0])
        #expect(scene.windows.count == 1)
    }
}
