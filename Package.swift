// swift-tools-version: 6.0
// Komori: a native prototype of an island in the MacBook notch.
// Open in Xcode: File → Open… → this folder (or double-click Package.swift), the Komori scheme, ⌘R.
// Build the .app and run it from the terminal: ./run.sh
import PackageDescription

let package = Package(
  name: "Komori",
  platforms: [.macOS(.v15)],
  targets: [
    .executableTarget(
      name: "Komori",
      dependencies: ["KomoriCore"],
      path: "Komori/Sources",
      swiftSettings: [.swiftLanguageMode(.v5)]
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
