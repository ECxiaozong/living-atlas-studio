// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "LivingAtlasMac",
  defaultLocalization: "zh-Hans",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "LivingAtlas", targets: ["LivingAtlas"]),
    .executable(name: "atlas", targets: ["AtlasCLI"]),
  ],
  dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0")],
  targets: [
    .systemLibrary(name: "CAtlasArchive"),
    .target(name: "AtlasIPC", exclude: ["Localizations/schema.sql", "Localizations/ChineseSearch"],
      resources: [.process("Localizations")]),
    .executableTarget(name: "AtlasCLI", dependencies: ["AtlasIPC", "AtlasCore"]),
    .target(
      name: "AtlasCore",
      dependencies: ["AtlasIPC", "CAtlasArchive", .product(name: "GRDB", package: "GRDB.swift")],
      resources: [.copy("../LivingAtlas/AnswerRendering/libraries.js"), .copy("../LivingAtlas/AnswerRendering/callouts.js"), .copy("../LivingAtlas/AnswerRendering/diagrams.js"), .process("Resources/zh-Hans.lproj"), .process("Resources/en.lproj"), .copy("Resources/MeetingTimer"), .copy("Resources/LectureStudio"), .copy("Resources/schema.sql"), .copy("Resources/ChineseSearch")]),
    .executableTarget(
      name: "LivingAtlas", dependencies: ["AtlasCore", "AtlasIPC"],
      resources: [.process("Resources"), .copy("Art"), .copy("AnswerRendering"), .copy("Fonts")]),
    .testTarget(name: "AtlasCoreTests", dependencies: ["AtlasCore"], resources: [.copy("Fixtures/oauth_server.py")]),
    .testTarget(name: "LivingAtlasTests", dependencies: ["LivingAtlas", "AtlasCore"]),
    .testTarget(name: "NativeFlowTests", dependencies: ["LivingAtlas", "AtlasCore", "AtlasIPC"],
      resources: [.copy("Fixtures/ReadWindowLabels.swift")]),
  ], swiftLanguageModes: [.v5]
)
