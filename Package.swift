// swift-tools-version: 6.0
// Komori: a native prototype of an island in the MacBook notch.
// Open in Xcode: File → Open… → this folder (or double-click Package.swift), the Komori scheme, ⌘R.
// Build the .app and run it from the terminal: ./run.sh
import PackageDescription

let package = Package(
  name: "Komori",
  platforms: [.macOS(.v15)],
  dependencies: [
    // The one third-party package: in-app updates, signed with EdDSA.
    .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
  ],
  targets: [
    .executableTarget(
      name: "Komori",
      dependencies: ["KomoriCore", .product(name: "Sparkle", package: "Sparkle")],
      path: "Komori/Sources",
      swiftSettings: [.swiftLanguageMode(.v5)],
      // Sparkle.framework is copied into Komori.app/Contents/Frameworks by run.sh and release.sh.
      linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
    ),
    // Logic with no UI and no macOS calls, covered by tests: `swift test`.
    .target(
      name: "KomoriCore",
      path: "Komori/Core"
    ),
    .testTarget(
      name: "KomoriCoreTests",
      dependencies: ["KomoriCore"],
      path: "Komori/Tests/KomoriCoreTests"
    ),
  ]
)
