// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ThreadsSmoke",
    targets: [
        // Library evolution hides Opaque's size from ThreadsSmoke, so Swift lists ThreadsSmoke's class that stores one
        // for libobjc to realize through a Swift metadata initializer.
        .target(name: "Opaque", swiftSettings: [.unsafeFlags(["-enable-library-evolution"])]),
        .target(name: "Guarded"),
        .executableTarget(name: "ThreadsSmoke", dependencies: ["Opaque", "Guarded"]),
    ]
)
