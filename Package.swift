// swift-tools-version: 6.0
// Komori — нативный прототип острова в нотче MacBook.
// Открыть в Xcode: File → Open… → эта папка (или двойной клик по Package.swift), схема Komori, ⌘R.
// Собрать .app и запустить из терминала: ./run.sh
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
