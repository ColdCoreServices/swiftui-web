// UIAlertView: the alert of iOS 2 to 8, which older apps still show (swift-2048 when a game is won
// or lost). It is a thin view over UIAlertController: show() presents one with the same title,
// message and buttons from a window of its own above the app's, as iOS's shim presenter does, and
// a tap on a button tells the delegate the button's index once the card is dismissed.
import WebFoundation   // NSCoder, for init?(coder:)

@preconcurrency @MainActor
public protocol UIAlertViewDelegate: AnyObject {
    func alertView(_ alertView: UIAlertView, clickedButtonAt buttonIndex: Int)
}

extension UIAlertViewDelegate {
    public func alertView(_ alertView: UIAlertView, clickedButtonAt buttonIndex: Int) {}
}

@preconcurrency @MainActor
open class UIAlertView: UIView {
    open var title: String = ""
    open var message: String?
    open weak var delegate: AnyObject?
    /// The cancel button's index, or -1 when the alert has none.
    open var cancelButtonIndex: Int = -1
    open var numberOfButtons: Int { buttonTitles.count }
    open var isVisible: Bool { presented != nil }

    private var buttonTitles: [String] = []
    private var presented: UIAlertController?
    private var alertWindow: UIWindow?
    private weak var previousKeyWindow: UIWindow?

    public override init(frame: CGRect) {
        super.init(frame: frame)
    }

    public required init?(coder: NSCoder) { return nil }

    /// An alert whose cancel button, when given, is its first button.
    public convenience init(title: String?, message: String?, delegate: Any?, cancelButtonTitle: String?) {
        self.init(frame: .zero)
        self.title = title ?? ""
        self.message = message
        self.delegate = delegate.map { $0 as AnyObject }
        if let cancelButtonTitle { cancelButtonIndex = addButton(withTitle: cancelButtonTitle) }
    }

    public convenience init(title: String?, message: String?, delegate: Any?, cancelButtonTitle: String?,
                            otherButtonTitles firstButtonTitle: String, _ moreButtonTitles: String...) {
        self.init(title: title, message: message, delegate: delegate, cancelButtonTitle: cancelButtonTitle)
        for buttonTitle in [firstButtonTitle] + moreButtonTitles { addButton(withTitle: buttonTitle) }
    }

    @discardableResult
    open func addButton(withTitle title: String?) -> Int {
        buttonTitles.append(title ?? "")
        return buttonTitles.count - 1
    }

    open func buttonTitle(at buttonIndex: Int) -> String? {
        buttonTitles.indices.contains(buttonIndex) ? buttonTitles[buttonIndex] : nil
    }

    open func show() {
        guard presented == nil else { return }
        let alert = UIAlertController(title: title.isEmpty ? nil : title, message: message, preferredStyle: .alert)
        for (index, buttonTitle) in buttonTitles.enumerated() {
            // The action holds the alert view strongly: an app that shows a local UIAlertView
            // (swift-2048) keeps no reference, and a weak one would never reach the delegate.
            alert.addAction(UIAlertAction(title: buttonTitle, style: index == cancelButtonIndex ? .cancel : .default) { _ in
                self.presented = nil
                self.closeWindow()
                (self.delegate as? UIAlertViewDelegate)?.alertView(self, clickedButtonAt: index)
            })
        }
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.windowLevel = .alert
        window.rootViewController = UIViewController()
        previousKeyWindow = UIApplication.shared.keyWindow
        alertWindow = window
        window.makeKeyAndVisible()
        presented = alert
        window.rootViewController?.present(alert, animated: true)
    }

    /// Dismisses the card without telling the delegate of a tap, as UIKit does.
    open func dismiss(withClickedButtonIndex buttonIndex: Int, animated: Bool) {
        guard let alert = presented else { return }
        presented = nil
        alert.dismiss(animated: animated) { self.closeWindow() }
    }

    /// Takes the card's window away; the window that was key before is key again unless
    /// another window took the key meanwhile (a second alert view's).
    private func closeWindow() {
        guard let window = alertWindow else { return }
        alertWindow = nil
        let wasKey = window.isKeyWindow
        UIKitScene.shared.remove(window)
        guard wasKey else { return }
        let remaining = UIKitScene.shared.windows
        let previous = previousKeyWindow.flatMap { previous in remaining.contains { $0 === previous } ? previous : nil }
        (previous ?? remaining.last)?.makeKey()
    }
}
