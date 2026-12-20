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
      path: "Komori/Sources",
      swiftSettings: [.swiftLanguageMode(.v5)]
    )
  ]
)
