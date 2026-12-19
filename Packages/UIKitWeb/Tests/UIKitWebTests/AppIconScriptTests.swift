// scripts/assets.py --icon: an app's icon on simflow's home screen is the largest image of its
// AppIcon set, the light one (a dark or tinted variant is not the home screen's icon).
import Foundation
import Testing

@Suite struct AppIconScriptTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func icon(from source: String) async throws -> (status: Int32, icon: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("app-icon-\(UUID().uuidString)")
        let icon = folder.appendingPathComponent("icon.png")
        let arguments = ["python3", Self.repository.appendingPathComponent("scripts/assets.py").path,
                         Self.repository.appendingPathComponent(source).path,
                         "--json", folder.appendingPathComponent("manifest.json").path, "--icon", icon.path]
        let status = try await Task.detached { () throws -> Int32 in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
        return (status, icon)
    }

    @Test func writesTheLargestLightImageOfTheAppIconSet() async throws {
        let (status, icon) = try await icon(from: "Packages/UIKitWeb/Tests/StoryboardApp")
        #expect(status == 0)
        let expected = Self.repository.appendingPathComponent("Packages/UIKitWeb/Tests/StoryboardApp/Assets.xcassets/AppIcon.appiconset/Icon-180.png")
        #expect(try Data(contentsOf: icon) == Data(contentsOf: expected))
    }

    @Test func writesNoIconForAnAppWithoutOne() async throws {
        let (status, icon) = try await icon(from: "Packages/UIKitWeb/Tests/StoryboardApp/Base.lproj")
        #expect(status == 0)
        #expect(!FileManager.default.fileExists(atPath: icon.path))
    }
}
