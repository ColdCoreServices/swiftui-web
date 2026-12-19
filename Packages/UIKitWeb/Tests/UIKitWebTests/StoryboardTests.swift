// Storyboards (App/StoryboardBuilder.swift): scripts/assets.py turns each .storyboard and the
// string keys of Info.plist into the manifest, and UIStoryboard builds its scenes from that tree.
// The fixture in Fixtures/Storyboard/Start has the shape of swift-2048's Main.storyboard.
import Foundation
import Testing
import UIKit
import WebGraphics
import WebGraphicsHeadless

final class StartViewController: UIViewController {
    var taps = 0
    @objc func tapped(_ sender: UIButton) { taps += 1 }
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
                         Self.repository.appendingPathComponent("Fixtures/Storyboard/Start").path, "--json", json.path]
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
        UIKitScene.shared.assetCatalog = catalog
        defer { UIKitScene.shared.assetCatalog = .empty }
        let controller = try #require(UIStoryboard(name: "Start", bundle: nil).instantiateInitialViewController() as? StartViewController)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        #expect(controller.view.backgroundColor == .white)
        let button = try #require(controller.view.subviews.first as? UIButton)
        #expect(button.title(for: .normal) == "Tap")
        // Only centring constraints: Auto Layout sizes the button to its content, not to the 78 by 30 frame in the file.
        #expect(button.frame.size == button.intrinsicContentSize)
        #expect(button.frame.size != CGSize(width: 78, height: 30))
        #expect(abs(button.frame.midX - 196.5) <= 0.25 && abs(button.frame.midY - 426) <= 0.25)
        button.sendActions(for: .touchUpInside)
        #expect(controller.taps == 1)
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
        #expect(standIns.count == 2)
        #expect(standIns.allSatisfy { type(of: $0) == UIView.self })
        #expect(standIns.first?.frame == CGRect(x: 10, y: 20, width: 300, height: 200))
        #expect(lines == ["UIStoryboard: datePicker is not built yet; an empty view stands in"])
    }
}
