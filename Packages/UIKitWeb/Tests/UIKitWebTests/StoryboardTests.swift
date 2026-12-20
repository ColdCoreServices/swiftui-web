// Storyboards (App/StoryboardBuilder.swift): scripts/assets.py turns each .storyboard and the
// string keys of Info.plist into the manifest, and UIStoryboard builds its scenes from that tree.
// The fixture app in Tests/StoryboardApp starts from the shape of swift-2048's Main.storyboard and
// adds a custom button and view class, an SF Symbol button, size, relation and priority
// constraints, a design-time placeholder constraint, and constraints to the safe area and to the
// top and bottom layout guides. It lives outside Fixtures/, whose whole tree the Gallery build and
// the golden manifest read.
import Foundation
import Testing
import UIKit
import WebGraphics
import WebGraphicsHeadless

final class StartViewController: UIViewController {
    var taps = 0
    var awakes = 0
    #if canImport(ObjectiveC)
    @objc func tapped(_ sender: UIButton) { taps += 1 }
    #endif
    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated { awakes += 1 }
    }
}

final class RoundedButton: UIButton {
    var madeFromCoder = false
    var targetsAtAwake = -1
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        madeFromCoder = true
    }
    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated { targetsAtAwake = allTargets.count }
    }
}

final class AwakeCountingView: UIView {
    var awakes = 0
    var inItsSuperviewAtAwake = false
    var constraintsAtAwake = -1
    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated {
            awakes += 1
            inItsSuperviewAtAwake = superview != nil
            constraintsAtAwake = constraints.count
        }
    }
}

final class StoryboardAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    var windowAtWillFinish: UIWindow?
    var windowAtLaunch: UIWindow?
    func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        windowAtWillFinish = window
        return true
    }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        windowAtLaunch = window
        return true
    }
}

final class AppOwnWindow: UIWindow {}

final class OwnWindowAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow? = AppOwnWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
}

@Suite(.serialized) @MainActor struct StoryboardTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The manifest of `source` (the fixture app unless given), made by the script the build runs.
    /// The script runs on a thread of its own: `waitUntilExit()` on the main actor spins the main
    /// run loop, which starts other tests' main-actor work in the middle of this one.
    private func catalog(of source: URL = repository.appendingPathComponent("Packages/UIKitWeb/Tests/StoryboardApp")) async throws -> AssetCatalog {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("storyboard-\(UUID().uuidString).json")
        let arguments = ["python3", Self.repository.appendingPathComponent("scripts/assets.py").path, source.path, "--json", json.path]
        let status = try await Task.detached { () throws -> Int32 in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
        #expect(status == 0)
        return try AssetCatalog(contentsOf: json)
    }

    private func screen() {
        UIKitScene.shared.removeAllWindows()
        UIKitScene.shared.configureScreen(size: CGSize(width: 393, height: 852), scale: 3)
    }

    @Test func buildsTheInitialSceneFromTheManifest() async throws {
        let catalog = try await catalog()
        #expect(catalog.infoPlist["UIMainStoryboardFile"] == "Start")
        #expect(catalog.infoPlist["CFBundleShortVersionString"] == "1.0")
        #expect(catalog.infoPlist["CFBundleName"] == nil)
        #expect(catalog.storyboards["Start"]?.tag == "document")
        screen()
        UIKitScene.shared.hostSafeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty; UIKitScene.shared.hostSafeArea = EdgeInsets() }
        let controller = try #require(UIStoryboard(name: "Start", bundle: nil).instantiateInitialViewController() as? StartViewController)
        #expect(controller.awakes == 1)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        #expect(controller.view.backgroundColor == .white)
        let button = try #require(controller.view.subviews.first as? RoundedButton)
        #expect(button.madeFromCoder && button.buttonType == .system)
        #expect(button.title(for: .normal) == "Tap")
        // The button's own width constraint names no firstItem, so it holds the button: 120, not the file's 78. Its
        // height is at least a twentieth of the 852-point root at priority 999, above its 30-point content, on the
        // 3x pixel grid: 42.6 rounds to 128/3. The 50-point placeholder constraint exists only in Interface Builder.
        #expect(abs(button.frame.width - 120) < 1e-9)
        #expect(abs(button.frame.height - (852.0 / 20 * 3).rounded() / 3) < 1e-9)
        #expect(abs(button.frame.midX - 196.5) <= 0.25 && abs(button.frame.midY - 426) <= 0.25)
        let height = try #require(controller.view.constraints.first { $0.firstItem === button && $0.firstAttribute == .height })
        #expect(height.relation == .greaterThanOrEqual && height.priority == UILayoutPriority(999))
        #expect(abs(height.multiplier - 0.05) < 1e-9)
        #expect(!button.constraints.contains { $0.firstAttribute == .height && $0.constant == 50 })
        #if canImport(ObjectiveC)
        #expect(button.targetsAtAwake == 1)
        button.sendActions(for: .touchUpInside)
        #expect(controller.taps == 1)
        #endif
        // Pinned 8 below the safe area's top (59), 20 below the top layout guide (the safe area's top again),
        // and 10 above the bottom layout guide (the safe area's bottom, 852 - 34).
        let safe = try #require(controller.view.viewWithTag(1) as? AwakeCountingView)
        #expect(safe.frame == CGRect(x: 0, y: 67, width: 100, height: 20))
        #expect(controller.view.viewWithTag(2)?.frame == CGRect(x: 0, y: 79, width: 100, height: 20))
        #expect(controller.view.viewWithTag(3)?.frame == CGRect(x: 0, y: 788, width: 100, height: 20))
        // The view hears awakeFromNib with its own two constraints in place, not before.
        #expect(safe.awakes == 1 && safe.inItsSuperviewAtAwake && safe.constraintsAtAwake == 2)
        // An SF Symbol state image (`catalog="system"`) is the symbol, not an asset-catalog lookup.
        let close = try #require(controller.view.viewWithTag(4) as? UIButton)
        #expect(close.image(for: .normal) != nil)
        #expect(controller.awakes == 1)
        #expect(UIStoryboard(name: "Start", bundle: nil).instantiateViewController(withIdentifier: "Start") is StartViewController)
    }

    #if !canImport(ObjectiveC)
    /// Without the Objective-C runtime a storyboard's actions cannot reach their selectors: the
    /// build says so once and leaves the button without a target.
    @Test func reportsActionsItCannotConnect() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty }
        var lines: [String] = []
        let report = UIStoryboard.reportSkipped
        UIStoryboard.reportSkipped = { lines.append($0) }
        defer { UIStoryboard.reportSkipped = report }
        let controller = try #require(UIStoryboard(name: "Start", bundle: nil).instantiateInitialViewController())
        #expect(lines.contains("UIStoryboard: actions need the Objective-C runtime; they are not connected"))
        #expect((controller.view.subviews.first as? RoundedButton)?.targetsAtAwake == 0)
    }
    #endif

    /// The creator block makes the controller from the scene's coder; when it gives nil, the
    /// scene's class is made with its own `init(coder:)`.
    @Test func aCreatorBlockMakesTheController() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty }
        var calls = 0
        let made = UIStoryboard(name: "Start", bundle: nil).instantiateViewController(identifier: "Start") { (coder: NSCoder) -> StartViewController? in
            calls += 1
            let controller = StartViewController(coder: coder)
            controller?.taps = 7
            return controller
        }
        #expect(calls == 1 && made.taps == 7 && made.awakes == 1)
        let fallback = UIStoryboard(name: "Start", bundle: nil).instantiateInitialViewController { (_: NSCoder) -> StartViewController? in nil }
        #expect(fallback?.awakes == 1 && fallback?.taps == 0)
    }

    @Test func launchesFromTheMainStoryboardInTheInfoPlist() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty; UIApplication.shared.delegate = nil }
        let delegate = StoryboardAppDelegate()
        UIKitScene.shared.launchApplication(delegate: delegate)
        let window = try #require(delegate.window)
        #expect(delegate.windowAtWillFinish === window && delegate.windowAtLaunch === window)
        #expect(window.rootViewController is StartViewController)
        #expect(UIApplication.shared.keyWindow === window)
        #expect(window.frame == CGRect(x: 0, y: 0, width: 393, height: 852))
    }

    /// An app delegate that provides its own window gets the main storyboard's initial controller
    /// in that window, as UIKit uses the delegate's getter.
    @Test func launchesIntoTheDelegatesOwnWindow() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty; UIApplication.shared.delegate = nil }
        let delegate = OwnWindowAppDelegate()
        let own = try #require(delegate.window as? AppOwnWindow)
        UIKitScene.shared.launchApplication(delegate: delegate)
        #expect(delegate.window === own)
        #expect(own.rootViewController is StartViewController)
        #expect(UIApplication.shared.keyWindow === own)
    }

    @Test func standsInAnEmptyViewForAnElementItDoesNotBuild() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty }
        var lines: [String] = []
        let report = UIStoryboard.reportSkipped
        UIStoryboard.reportSkipped = { lines.append($0) }
        defer { UIStoryboard.reportSkipped = report }
        let controller = try #require(UIStoryboard(name: "Unknown", bundle: nil).instantiateInitialViewController())
        let standIns = controller.view.subviews.filter { !($0 is UIButton) }
        #expect(standIns.count == 3)
        #expect(standIns.allSatisfy { type(of: $0) == UIView.self })
        #expect(standIns.first?.frame == CGRect(x: 10, y: 20, width: 300, height: 200))
        // Each kind the builder skips is reported once: the elements it does not build, then what it leaves off the
        // elements it does build (a font, a segue, runtime attributes), then the controller's outlet.
        #expect(lines == ["UIStoryboard: datePicker is not built yet; an empty view stands in",
                          "UIStoryboard: textView is not built yet; an empty view stands in",
                          "UIStoryboard: fontDescription is not applied yet",
                          "UIStoryboard: segues are not built yet",
                          "UIStoryboard: userDefinedRuntimeAttributes is not applied yet",
                          "UIStoryboard: outlets are not connected yet"])
        let textView = catalog.storyboards["Unknown"]?.children.first { $0.tag == "scenes" }?.children.first?
            .children.first?.children.first?.children.first { $0.attributes["key"] == "view" }?
            .children.first { $0.tag == "subviews" }?.children.first { $0.tag == "textView" }
        #expect(textView?.children.first { $0.tag == "mutableString" }?.text == "Lorem ipsum")
    }

    /// A tree with the app beside another target (SwiftUI-2048's `SwiftUI2048` and `SwiftUI2048-mac`): the
    /// manifest keeps the iOS storyboard in the app's folder. A macOS document, a localized copy and another
    /// target's copy of the same name are left out, and a first Info.plist that does not read is passed over.
    @Test func keepsTheAppsOwnStoryboardOfAName() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storyboard-tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func document(runtime: String, marker: String) -> String {
            "<?xml version=\"1.0\"?><document type=\"com.apple.InterfaceBuilder3.Storyboard.XIB\" targetRuntime=\"\(runtime)\"><\(marker)/></document>"
        }
        let plist = "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>UIMainStoryboardFile</key><string>Main</string></dict></plist>"
        try write("A-vendored/Info.plist", "<plist><dict><key>broken</key>")
        try write("App/Info.plist", plist)
        try write("App/Base.lproj/Main.storyboard", document(runtime: "iOS.CocoaTouch", marker: "app"))
        try write("App/fr.lproj/Main.storyboard", document(runtime: "iOS.CocoaTouch", marker: "french"))
        try write("App-mac/Info.plist", plist)
        try write("App-mac/Base.lproj/Main.storyboard", document(runtime: "MacOSX.Cocoa", marker: "mac"))
        try write("Widget/Base.lproj/Main.storyboard", document(runtime: "iOS.CocoaTouch", marker: "widget"))
        let catalog = try await catalog(of: root)
        #expect(catalog.infoPlist["UIMainStoryboardFile"] == "Main")
        let main = try #require(catalog.storyboards["Main"])
        #expect(main.attributes["targetRuntime"] == "iOS.CocoaTouch")
        #expect(main.children.map(\.tag) == ["app"])
    }
}
