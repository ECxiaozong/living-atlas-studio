import Foundation

/// Both the app and its standalone CLI read SwiftPM bundles. A partial translation
/// can fall back one key at a time to the package's development language.
public struct LocalizationCatalog {
  private let bundle: Bundle
  private let fallback: Bundle
  private let localizedBundle: Bundle
  package let language: String

  public init(bundle: Bundle) {
    self.bundle = bundle
    guard let table = bundle.url(forResource: "Localizable", withExtension: "strings",
      subdirectory: nil, localization: "zh-Hans"),
      let chinese = Bundle(url: table.deletingLastPathComponent()) else {
      preconditionFailure("Missing development localization in \(bundle.bundleURL.path)")
    }
    fallback = chinese
    // SwiftPM executables have no main-bundle localizations. In that case Foundation
    // can force English on resource bundles even when the preferred language is Chinese.
    let languages = Bundle.main.localizations.isEmpty
      ? Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: Locale.preferredLanguages)
      : bundle.preferredLocalizations
    let code = languages.first ?? "zh-Hans"
    language = code
    localizedBundle = bundle.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent(code + ".lproj")) } ?? bundle
  }

  public func text(_ key: String, arguments: [CVarArg] = [], language: String? = nil) -> String {
    let selected = language.map { Locale(identifier: $0).language.languageCode?.identifier == "en" ? "en" : "zh-Hans" }
    let localized = selected.flatMap { code in
      bundle.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("\(code).lproj")) }
    } ?? localizedBundle
    let value = localized.localizedString(forKey: key, value: nil, table: "Localizable")
    let format = value == key ? fallback.localizedString(forKey: key, value: nil, table: "Localizable") : value
    precondition(!format.isEmpty && format != key, "Missing localization: \(key)")
    return arguments.isEmpty ? format : String(format: format, locale: .current, arguments: arguments)
  }

  /// The Release self-check also rejects a bundle resolved from the build directory.
  public func verify(inside resources: URL? = nil, language: String? = nil) throws -> Int {
    if let resources, bundle.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
      != resources.resolvingSymlinksInPath().standardizedFileURL.path {
      throw CocoaError(.fileReadInvalidFileName, userInfo: [NSFilePathErrorKey: bundle.bundlePath])
    }
    guard let url = fallback.url(forResource: "Localizable", withExtension: "strings"),
      let entries = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String],
      !entries.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    if let language {
      // Explicit paths prevent Foundation from silently falling back to Chinese.
      guard let url = bundle.resourceURL?.appendingPathComponent("\(language).lproj/Localizable.strings"),
        let translated = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String],
        entries.keys == translated.keys,
        translated.allSatisfy({ text($0.key) == $0.value })
      else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: bundle.bundlePath]) }
    }
    for key in entries.keys {
      let value = text(key)
      guard !value.isEmpty, value != key else { throw CocoaError(.fileReadCorruptFile) }
    }
    return entries.count
  }
}
