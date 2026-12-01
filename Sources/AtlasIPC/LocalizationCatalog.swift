import Foundation

/// Both the app and its standalone CLI read SwiftPM bundles. A partial translation
/// can fall back one key at a time to the package's development language.
public struct LocalizationCatalog {
  private let bundle: Bundle
  private let fallback: Bundle

  public init(bundle: Bundle) {
    self.bundle = bundle
    guard let table = bundle.url(forResource: "Localizable", withExtension: "strings",
      subdirectory: nil, localization: "zh-Hans"),
      let chinese = Bundle(url: table.deletingLastPathComponent()) else {
      preconditionFailure("Missing development localization in \(bundle.bundleURL.path)")
    }
    fallback = chinese
  }

  public func text(_ key: String, arguments: [CVarArg] = []) -> String {
    let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
    let format = value == key ? fallback.localizedString(forKey: key, value: nil, table: "Localizable") : value
    precondition(!format.isEmpty && format != key, "Missing localization: \(key)")
    return arguments.isEmpty ? format : String(format: format, locale: .current, arguments: arguments)
  }

  /// The Release self-check also rejects a bundle resolved from the build directory.
  public func verify(inside resources: URL? = nil) throws -> Int {
    if let resources, bundle.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
      != resources.resolvingSymlinksInPath().standardizedFileURL.path {
      throw CocoaError(.fileReadInvalidFileName, userInfo: [NSFilePathErrorKey: bundle.bundlePath])
    }
    guard let url = fallback.url(forResource: "Localizable", withExtension: "strings"),
      let entries = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String],
      !entries.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    for key in entries.keys {
      let value = text(key)
      guard !value.isEmpty, value != key else { throw CocoaError(.fileReadCorruptFile) }
    }
    return entries.count
  }
}
