// Storyboards (App/StoryboardBuilder.swift): scripts/assets.py turns each .storyboard and the
// string keys of Info.plist into the manifest, and UIStoryboard builds its scenes from that tree.
// The fixture app in Tests/StoryboardApp starts from the shape of swift-2048's Main.storyboard and
// adds a custom button and view class, size, relation and priority constraints, and constraints
// to the safe area and to the top and bottom layout guides. It lives outside Fixtures/, whose
// whole tree the Gallery build and the golden manifest read.
import Foundation
import Testing
import UIKit
import WebGraphics
import WebGraphicsHeadless

final class StartViewController: UIViewController {
    var taps = 0
    var awakes = 0
    @objc func tapped(_ sender: UIButton) { taps += 1 }
    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated { awakes += 1 }
    }
}

final class RoundedButton: UIButton {
    var madeFromCoder = false
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        madeFromCoder = true
    }
}

final class AwakeCountingView: UIView {
    var awakes = 0
    var inItsSuperviewAtAwake = false
    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated {
            awakes += 1
            inItsSuperviewAtAwake = superview != nil
        }
    }
}

final class StoryboardAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    var windowAtLaunch: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        windowAtLaunch = window
        return true
    }
}

@Suite(.serialized) @MainActor struct StoryboardTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The fixture's manifest, made by the script the build runs. The script runs on a thread of
    /// its own: `waitUntilExit()` on the main actor spins the main run loop, which starts other
    /// tests' main-actor work in the middle of this one.
    private func catalog() async throws -> AssetCatalog {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("storyboard-\(UUID().uuidString).json")
        let arguments = ["python3", Self.repository.appendingPathComponent("scripts/assets.py").path,
                         Self.repository.appendingPathComponent("Packages/UIKitWeb/Tests/StoryboardApp").path, "--json", json.path]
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
        let button = try #require(controller.view.subviews.first as? UIButton)
        #expect((button as? RoundedButton)?.madeFromCoder == true && button.buttonType == .system)
        #expect(button.title(for: .normal) == "Tap")
        // The button's own width constraint names no firstItem, so it holds the button: 120, not the file's 78. Its
        // height is at least a twentieth of the 852-point root at priority 999, above its 30-point content, on the
        // 3x pixel grid: 42.6 rounds to 128/3.
        #expect(abs(button.frame.width - 120) < 1e-9)
        #expect(abs(button.frame.height - (852.0 / 20 * 3).rounded() / 3) < 1e-9)
        #expect(abs(button.frame.midX - 196.5) <= 0.25 && abs(button.frame.midY - 426) <= 0.25)
        button.sendActions(for: .touchUpInside)
        #expect(controller.taps == 1)
        // Pinned 8 below the safe area's top (59), 20 below the top layout guide (the safe area's top again),
        // and 10 above the bottom layout guide (the safe area's bottom, 852 - 34).
        let safe = try #require(controller.view.viewWithTag(1) as? AwakeCountingView)
        #expect(safe.frame == CGRect(x: 0, y: 67, width: 100, height: 20))
        #expect(controller.view.viewWithTag(2)?.frame == CGRect(x: 0, y: 79, width: 100, height: 20))
        #expect(controller.view.viewWithTag(3)?.frame == CGRect(x: 0, y: 788, width: 100, height: 20))
        #expect(safe.awakes == 1 && safe.inItsSuperviewAtAwake)
        #expect(controller.awakes == 1)
        #expect(UIStoryboard(name: "Start", bundle: nil).instantiateViewController(withIdentifier: "Start") is StartViewController)
    }

    @Test func launchesFromTheMainStoryboardInTheInfoPlist() async throws {
        let catalog = try await catalog()
        screen()
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty; UIApplication.shared.delegate = nil }
        let delegate = StoryboardAppDelegate()
        UIKitScene.shared.launchApplication(delegate: delegate)
        let window = try #require(delegate.window)
        #expect(delegate.windowAtLaunch === window)
        #expect(window.rootViewController is StartViewController)
        #expect(UIApplication.shared.keyWindow === window)
        #expect(window.frame == CGRect(x: 0, y: 0, width: 393, height: 852))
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
        let standIns = controller.view.subviews
        #expect(standIns.count == 3)
        #expect(standIns.allSatisfy { type(of: $0) == UIView.self })
        #expect(standIns.first?.frame == CGRect(x: 10, y: 20, width: 300, height: 200))
        #expect(lines == ["UIStoryboard: datePicker is not built yet; an empty view stands in",
                          "UIStoryboard: textView is not built yet; an empty view stands in"])
        let textView = catalog.storyboards["Unknown"]?.children.first { $0.tag == "scenes" }?.children.first?
            .children.first?.children.first?.children.first { $0.attributes["key"] == "view" }?
            .children.first { $0.tag == "subviews" }?.children.first { $0.tag == "textView" }
        #expect(textView?.children.first { $0.tag == "mutableString" }?.text == "Lorem ipsum")
    }
}
