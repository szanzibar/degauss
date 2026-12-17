// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "Degauss",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(
      name: "Degauss",
      path: "Sources/Degauss",
      swiftSettings: [.swiftLanguageMode(.v5)]
    )
  ]
)
