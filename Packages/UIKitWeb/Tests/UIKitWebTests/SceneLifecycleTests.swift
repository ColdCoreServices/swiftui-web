// Scenes and the app lifecycle (uk-scenes): the host's visibility and focus drive the
// application and scene states, the delegates' callbacks and the notifications; a registered
// scene delegate connects with its window; UIWindow(windowScene:) joins the scene; feedback
// generators do nothing.
import Testing
import UIKitWebCore
#if os(WASI)
import WebFoundation
#else
import Foundation
#endif

// The lifecycle notification names are nonisolated, as UIKit's are: a global initialized off
// the main actor reads them (the Composable Architecture keeps two such globals).
let foregroundNoteOffMain: Notification.Name? = { UIApplication.willEnterForegroundNotification }()
let terminateNoteOffMain: Notification.Name? = { UIApplication.willTerminateNotification }()
let sceneForegroundNoteOffMain: Notification.Name? = { UIScene.willEnterForegroundNotification }()

@MainActor final class LifecycleLog {
    var events: [String] = []
    static let current = LifecycleLog()
}

final class TestSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    override init() { super.init() }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIViewController()
        self.window = window
        LifecycleLog.current.events.append("connect")
    }
    func sceneDidBecomeActive(_ scene: UIScene) { LifecycleLog.current.events.append("active") }
    func sceneWillResignActive(_ scene: UIScene) { LifecycleLog.current.events.append("resign") }
    func sceneWillEnterForeground(_ scene: UIScene) { LifecycleLog.current.events.append("foreground") }
    func sceneDidEnterBackground(_ scene: UIScene) { LifecycleLog.current.events.append("background") }
}

// Serialized: every test drives the one shared `UIKitScene`, and the async test yields mid-way.
@Suite(.serialized) @MainActor struct SceneLifecycleTests {
    @Test func visibilityAndFocusDriveTheStates() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.hostIsVisible = true; scene.hostIsFocused = true
        let log = LifecycleLog.current
        log.events = []
        let application = UIApplication.shared
        #expect(application.applicationState == .active && scene.windowScene.activationState == .foregroundActive)
        #expect(application.connectedScenes.contains(scene.windowScene))
        var notes: [String] = []
        let tokens = [
            NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { notes.append("app resign") } },
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { notes.append("app background") } },
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { notes.append("app foreground") } },
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { notes.append("app active") } },
            NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { notes.append("scene active") } },
        ]
        defer { for token in tokens { NotificationCenter.default.removeObserver(token) } }
        // The scene delegate connects: its window joins the scene, the scene activates.
        scene.sceneDelegateType = TestSceneDelegate.self
        defer { scene.sceneDelegateType = nil; scene.disconnectWindowScene() }
        scene.connectWindowScene()
        #expect(log.events == ["connect", "active"])
        #expect(scene.windows.count == 1 && scene.windowScene.windows.count == 1 && scene.windowScene.keyWindow === scene.windows.first)
        #expect(scene.windows.first?.windowScene === scene.windowScene)
        // Losing focus: inactive; hiding the page: background; back: foreground then active.
        scene.hostIsFocused = false
        #expect(application.applicationState == .inactive && scene.windowScene.activationState == .foregroundInactive)
        #expect(log.events.last == "resign" && notes.last == "app resign")
        scene.hostIsVisible = false
        #expect(application.applicationState == .background && scene.windowScene.activationState == .background)
        #expect(log.events.last == "background" && notes.last == "app background")
        scene.hostIsVisible = true
        #expect(application.applicationState == .inactive && log.events.last == "foreground" && notes.last == "app foreground")
        scene.hostIsFocused = true
        #expect(application.applicationState == .active && log.events.last == "active")
        #expect(notes.suffix(2) == ["scene active", "app active"])
        // Feedback generators are no-ops that can be called.
        let impact = UIImpactFeedbackGenerator(style: .light)
        impact.prepare(); impact.impactOccurred(); impact.impactOccurred(intensity: 0.5)
        UISelectionFeedbackGenerator().selectionChanged()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        scene.removeAllWindows()
    }

    /// The Countries app's shape (decision 0021): an app delegate whose
    /// `configurationForConnecting` names the scene delegate class, launched with an instance
    /// the caller made (`launchApplication`, what `@UIApplicationDelegateAdaptor` does): the
    /// launch callbacks, the scene connected to a `SceneDelegate` instance, activation through
    /// it, the window scene delegate's default `window`, and remote-notification registration
    /// failing through the delegate.
    final class CountriesLikeDelegate: UIResponder, UIApplicationDelegate {
        var launched: [String] = []
        var registrationError: Error?
        func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
            launched.append("didFinish"); return true
        }
        func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
            launched.append("configure")
            let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
            config.delegateClass = TestSceneDelegate.self
            return config
        }
        func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) { registrationError = error }
    }
    final class WindowlessSceneDelegate: UIResponder, UIWindowSceneDelegate {
        override init() { super.init() }
        func sceneDidBecomeActive(_ scene: UIScene) { LifecycleLog.current.events.append("windowless active") }
    }

    /// The app's delegate and a window scene's at once, with no `window` of its own (Mlem's).
    final class BothRolesDelegate: UIResponder, UIApplicationDelegate, UIWindowSceneDelegate {
        override init() { super.init() }
    }

    @Test func anAppDelegateLaunchesAndConfiguresItsSceneDelegate() async {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.hostIsVisible = true; scene.hostIsFocused = true
        scene.sceneDelegateType = nil; scene.disconnectWindowScene()
        LifecycleLog.current.events = []
        defer { scene.sceneDelegateType = nil; scene.disconnectWindowScene(); UIApplication.shared.delegate = nil }
        let delegate = CountriesLikeDelegate()
        scene.launchApplication(delegate: delegate)
        #expect(delegate.launched == ["didFinish", "configure"])
        #expect(UIApplication.shared.delegate === delegate)
        #expect(scene.sceneDelegate is TestSceneDelegate && scene.windowScene.delegate is TestSceneDelegate)
        // The scene connected and, the page being visible and focused, became active through its delegate.
        #expect(LifecycleLog.current.events.first == "connect" && LifecycleLog.current.events.contains("active"), "\(LifecycleLog.current.events)")
        // Push registration has no service in a page: the delegate hears the failure.
        UIApplication.shared.registerForRemoteNotifications()
        await Task.yield(); await Task.yield()
        #expect(delegate.registrationError != nil && !UIApplication.shared.isRegisteredForRemoteNotifications)
        // The settings URL opens nothing.
        var opened: Bool?
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) { opened = $0 }
        #expect(opened == false && !UIApplication.shared.canOpenURL(URL(string: UIApplication.openSettingsURLString)!))
        // A universal-links-only open has no installed app to open into (Clendar falls back).
        opened = nil
        UIApplication.shared.open(URL(string: "https://example.com/event")!, options: [.universalLinksOnly: true]) { opened = $0 }
        #expect(opened == false)
        #expect(UIApplication.OpenExternalURLOptionsKey.universalLinksOnly.rawValue == "UIApplicationOpenURLOptionUniversalLinksOnly")
    }

    #if canImport(ObjectiveC)
    /// A non-final `NSObject` subclass, as IceCubes declares its scene delegate: the launch
    /// instantiates it through `NSObject`'s initializer.
    class OpenSceneDelegate: NSObject, UIWindowSceneDelegate {
        var window: UIWindow?
        func sceneDidBecomeActive(_ scene: UIScene) { LifecycleLog.current.events.append("open active") }
    }

    @Test func aNonFinalNSObjectSceneDelegateConnects() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.hostIsVisible = true; scene.hostIsFocused = true
        scene.sceneDelegateType = nil; scene.disconnectWindowScene()
        LifecycleLog.current.events = []
        defer { scene.sceneDelegateType = nil; scene.disconnectWindowScene(); scene.removeAllWindows() }
        scene.sceneDelegateType = OpenSceneDelegate.self
        scene.connectWindowScene()
        #expect(scene.sceneDelegate is OpenSceneDelegate && scene.windowScene.delegate is OpenSceneDelegate)
        #expect(LifecycleLog.current.events.contains("open active"), "\(LifecycleLog.current.events)")
    }
    #endif

    @Test func aSceneDelegateWithoutAWindowPropertyKeepsItOnTheScene() {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        scene.sceneDelegateType = nil; scene.disconnectWindowScene()
        LifecycleLog.current.events = []
        defer { scene.sceneDelegateType = nil; scene.disconnectWindowScene(); scene.removeAllWindows() }
        scene.sceneDelegateType = WindowlessSceneDelegate.self
        scene.connectWindowScene()
        let delegate = scene.sceneDelegate as? WindowlessSceneDelegate
        #expect(delegate != nil && delegate?.window == nil)
        let window = UIWindow(frame: UIScreen.main.bounds)
        delegate?.window = window
        #expect(delegate?.window === window && scene.sceneDelegateWindow === window)
    }

    @Test func aDelegateInBothRolesKeepsOneWindow() {
        let delegate = BothRolesDelegate()
        defer { delegate.window = nil }
        let window = UIWindow(frame: UIScreen.main.bounds)
        delegate.window = window
        let asApp: any UIApplicationDelegate = delegate
        let asScene: any UIWindowSceneDelegate = delegate
        #expect(asApp.window === window && asScene.window === window)
        #expect(UIKitScene.shared.sceneDelegateWindow === window)
    }

    /// The keyboard notifications a host drives through `keyboardFrame` (the Countries app
    /// reads the end frame from `keyboardFrameEndUserInfoKey`).
    @Test func keyboardFrameChangesPostTheNotifications() {
        let scene = UIKitScene.shared
        scene.keyboardFrame = nil
        var seen: [(Notification.Name, CGRect)] = []
        let center = NotificationCenter.default
        let tokens = [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification, UIApplication.keyboardWillChangeFrameNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { note in
                let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .null
                let posted = note.name
                MainActor.assumeIsolated { seen.append((posted, end)) }
            }
        }
        defer { for token in tokens { center.removeObserver(token) }; scene.keyboardFrame = nil }
        let screen = UIScreen.main.bounds
        let keyboard = CGRect(x: 0, y: screen.height - 300, width: screen.width, height: 300)
        scene.keyboardFrame = keyboard
        scene.keyboardFrame = keyboard   // unchanged: nothing posted
        scene.keyboardFrame = nil
        #expect(seen.map(\.0) == [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillShowNotification,
                                  UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification], "\(seen.map(\.0))")
        #expect(seen[1].1 == keyboard && seen[3].1 == CGRect(x: 0, y: screen.maxY, width: screen.width, height: 300))
    }

    class AppearanceRecorder: UIViewController {
        var events: [String] = []
        override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); events.append("will appear") }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); events.append("did appear") }
    }

    final class ForwardingRoot: AppearanceRecorder {
        let successor = AppearanceRecorder()
        weak var target: UIWindow?
        var wrapsItselfInANavigationController = false
        var presentsOnAppearing: UIViewController?
        private var forwarded = false
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard !forwarded else { return }
            forwarded = true
            target?.rootViewController = wrapsItselfInANavigationController ? UINavigationController(rootViewController: self) : successor
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let presented = presentsOnAppearing { present(presented, animated: false) }
        }
    }

    private func visibleWindow() -> UIWindow {
        let scene = UIKitScene.shared
        scene.removeAllWindows()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        scene.layout(in: CGSize(width: 320, height: 480))
        return window
    }

    /// Measured on iOS with simflow's ControlsApp and on iOS 26.5: a root controller that makes
    /// another the window's root from its own `viewWillAppear` still gets `viewDidAppear`, and so
    /// does the new root; the replaced root's view stays in the window behind the new root's, so a
    /// touch reaches the new root.
    @Test func aRootThatForwardsAsItAppearsStillFinishesAppearing() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let window = visibleWindow()
        let forwarding = ForwardingRoot()
        forwarding.target = window
        window.rootViewController = forwarding
        scene.layout(in: CGSize(width: 320, height: 480))
        #expect(window.rootViewController === forwarding.successor)
        #expect(forwarding.successor.events == ["will appear", "did appear"])
        #expect(forwarding.events == ["will appear", "did appear"])
        #expect(forwarding.viewIfLoaded?.window === window)
        scene.layout(in: CGSize(width: 320, height: 480))
        #expect(forwarding.viewIfLoaded?.window === window)
        #expect(window.subviews.last === forwarding.successor.view)
        #expect(window.hitTest(CGPoint(x: 160, y: 240), with: nil) === forwarding.successor.view)
    }

    final class LoadingForwardingRoot: AppearanceRecorder {
        let successor = AppearanceRecorder()
        weak var target: UIWindow?
        override func viewDidLoad() {
            super.viewDidLoad()
            target?.rootViewController = successor
        }
    }

    /// Unmeasured on iOS, so this keeps what the fork did before: a root that makes another the
    /// root from its `viewDidLoad`, before its appearance begins, hears no `viewDidAppear`.
    @Test func aRootThatForwardsAsItLoadsGetsNoAppearanceWalk() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let window = visibleWindow()
        let loading = LoadingForwardingRoot()
        loading.target = window
        window.rootViewController = loading
        scene.layout(in: CGSize(width: 320, height: 480))
        #expect(window.rootViewController === loading.successor)
        #expect(loading.successor.events == ["will appear", "did appear"])
        #expect(loading.events == ["will appear"], "\(loading.events)")
    }

    /// What the replaced root presents from its `viewDidAppear` appears too, and a replaced root
    /// that a navigation controller adopts appears once.
    @Test func aRootThatForwardsKeepsItsAppearanceWalk() {
        let scene = UIKitScene.shared
        defer { scene.removeAllWindows() }
        let window = visibleWindow()
        let presenting = ForwardingRoot()
        let presented = AppearanceRecorder()
        presenting.target = window
        presenting.presentsOnAppearing = presented
        window.rootViewController = presenting
        scene.layout(in: CGSize(width: 320, height: 480))
        #expect(presented.events == ["will appear", "did appear"])

        let wrapped = ForwardingRoot()
        wrapped.target = window
        wrapped.wrapsItselfInANavigationController = true
        window.rootViewController = wrapped
        scene.layout(in: CGSize(width: 320, height: 480))
        scene.layout(in: CGSize(width: 320, height: 480))
        #expect(window.rootViewController is UINavigationController)
        #expect(wrapped.events.filter { $0 == "did appear" }.count == 1, "\(wrapped.events)")
    }

    @Test func lifecycleNotificationNamesReadOffTheMainActor() {
        #expect(foregroundNoteOffMain?.rawValue == "UIApplicationWillEnterForegroundNotification")
        #expect(terminateNoteOffMain?.rawValue == "UIApplicationWillTerminateNotification")
        #expect(sceneForegroundNoteOffMain?.rawValue == "UISceneWillEnterForegroundNotification")
    }
}
