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
        // No product links CxxCaller: C++ interop compiles here but does not link, because the SDK has no
        // libswiftCxx. Building it proves that swift-frontend compiles a C++ call that may throw.
        .target(name: "CxxTwice"),
        .target(name: "CxxCaller", dependencies: ["CxxTwice"], swiftSettings: [.interoperabilityMode(.Cxx)]),
    ]
)
