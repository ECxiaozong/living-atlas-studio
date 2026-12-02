import Foundation

enum IPCL10n {
  // The CLI inside Contents/Helpers is itself a command-line executable.
  // Its parent application's SwiftPM bundles live in Contents/Resources.
  fileprivate static let catalog: LocalizationCatalog = {
    if let binary = Bundle.main.executableURL?.resolvingSymlinksInPath(),
      binary.deletingLastPathComponent().lastPathComponent == "Helpers",
      let bundle = Bundle(url: binary.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/LivingAtlasMac_AtlasIPC.bundle")) {
      return LocalizationCatalog(bundle: bundle)
    }
    return LocalizationCatalog(bundle: .module)
  }()

  private static func tr(_ key: String) -> String { catalog.text(key) }

  static let layoutHelp = tr("cli.layoutHelp")
  static let pruneHelp = tr("cli.pruneHelp")
  static let deleteRegionHelp = tr("cli.deleteRegionHelp")
  static let moveHelp = tr("cli.moveHelp")
  static let snapshotHelp = tr("cli.snapshotHelp")
  static let boardReportFormat = tr("cli.boardReportFormat")
  static let openWidgetHelp = tr("cli.openWidgetHelp")
  static let warningHelp = tr("cli.warningHelp")
  static let denied = tr("ipc.denied")
  static let invalidRequest = tr("ipc.invalidRequest")
  static let appRequired = tr("ipc.appRequired")
  static let privateDirectory = tr("ipc.privateDirectory")
  static let saveGrant = tr("ipc.saveGrant")
  static let registerGrant = tr("ipc.registerGrant")
  static let removeGrant = tr("ipc.removeGrant")
  static let pathLength = tr("ipc.pathLength")
  static let closed = tr("ipc.closed")
  static let frameSize = tr("ipc.frameSize")
  static let inUse = tr("ipc.inUse")
  static let bind = tr("ipc.bind")
  static let pageSize = tr("ipc.pageSize")
  static let protocolMismatch = tr("ipc.protocolMismatch")
}

public enum BoardCLIHelp {
  package static func verifyResources(inside directory: URL, language: String?) throws -> Int {
    try IPCL10n.catalog.verify(inside: directory, language: language)
  }

  public static let layout = IPCL10n.layoutHelp
  public static let prune = IPCL10n.pruneHelp
  public static let deleteRegion = IPCL10n.deleteRegionHelp
  public static let move = IPCL10n.moveHelp
  public static let snapshot = IPCL10n.snapshotHelp
  public static let openWidget = IPCL10n.openWidgetHelp
  public static let warnings = IPCL10n.warningHelp
}
