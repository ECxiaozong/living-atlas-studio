import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
  static let atlasLocalPluginsChanged = Notification.Name("AtlasLocalPluginsChanged")
}

struct PluginManagerPanel: View {
  private enum Tab { case installed, discovery }

  private enum AddressForm: String, Identifiable {
    case package, registry
    var id: Self { self }
  }
  private static let registryKey = "plugins.marketplaceURL"

  private enum Filter: CaseIterable {
    case all, widget, command

    var title: String {
      switch self {
      case .all: AtlasL10n.Plugins.allTypes
      case .widget: AtlasL10n.Plugins.widgetType
      case .command: AtlasL10n.Plugins.commandType
      }
    }

    func includes(_ plugin: LocalPlugin) -> Bool {
      switch self {
      case .all: true
      case .widget: plugin.isWidgetPlugin
      case .command: plugin.isCommandPlugin
      }
    }
  }

  private enum CopyTarget: Equatable { case card(URL), manifest }
  private struct CopyFeedback: Equatable {
    let target: CopyTarget
    let id = UUID()
  }

  let defaults: UserDefaults
  @ViewState private var tab = Tab.installed
  @ViewState private var filter = Filter.all
  @ViewState private var query = ""
  @ViewState private var plugins: [LocalPlugin] = []
  @ViewState private var disabledIDs: Set<String> = []
  @ViewState private var pendingRemoval: LocalPlugin?
  @ViewState private var copied: CopyFeedback?
  @ViewState private var catalog = PluginMarketplaceRegistry.featured
  @ViewState private var catalogRevision = 0
  @ViewState private var catalogIssue: String?
  @ViewState private var fetching = false
  @ViewState private var form: AddressForm?
  @ViewState private var address = ""
  @ViewState private var digest = ""
  @ViewState private var phase: String?
  private var working: Bool { phase != nil }
  @ViewState private var problem: String?

  static func supportsCardCode(_ plugin: LocalPlugin) -> Bool {
    plugin.isWidgetPlugin && plugin.widget?.inline?.supported == true
  }

  private var filtered: [LocalPlugin] {
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return plugins.filter { plugin in
      filter.includes(plugin) && (search.isEmpty ||
        [plugin.name, plugin.id, plugin.description, plugin.keywords].contains {
          $0.localizedStandardContains(search)
        })
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        AtlasPillOption(title: AtlasL10n.Plugins.installedCount(plugins.count), icon: "puzzlepiece.extension",
          selected: tab == .installed) { tab = .installed }
        AtlasPillOption(title: AtlasL10n.Plugins.discovery, icon: "sparkle.magnifyingglass",
          selected: tab == .discovery) { tab = .discovery }
        Spacer()
        if let phase {
          ProgressView().controlSize(.small)
          detail(phase)
        }
      }
      PaperRule()
      if let problem {
        Label(problem, systemImage: "exclamationmark.circle")
          .font(.callout).foregroundStyle(AtlasPalette.terracotta)
          .fixedSize(horizontal: false, vertical: true)
      }
      Group {
        switch tab {
        case .installed: installedPanel
        case .discovery: discoveryPanel
        }
      }.disabled(working)
    }
    .onAppear(perform: reload)
    .task(id: catalogRevision) { await refreshCatalog() }
    .sheet(item: $form) { addressForm($0) }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLocalPluginsChanged)) { _ in reload() }
    .task(id: copied) {
      guard let feedback = copied else { return }
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      if copied == feedback { copied = nil }
    }
    .alert(AtlasL10n.Plugins.uninstallTitle(pendingRemoval?.name ?? ""),
      isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
      presenting: pendingRemoval) { plugin in
        Button(AtlasL10n.Common.cancel, role: .cancel) {}
        Button(AtlasL10n.Plugins.uninstall, role: .destructive) { remove(plugin) }
      } message: { _ in
        Text(AtlasL10n.Plugins.uninstallMessage)
      }
  }

  private var installedPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      if plugins.isEmpty {
        HStack(spacing: 7) {
          Spacer()
          folderUtilities
        }
        AtlasSectionCard {
          HStack(alignment: .top, spacing: 12) {
            badgeIcon("puzzlepiece.extension")
            VStack(alignment: .leading, spacing: 7) {
              heading(AtlasL10n.Plugins.emptyTitle)
              detail(AtlasL10n.Plugins.emptyHint)
              HStack(spacing: 8) {
                Button(AtlasL10n.Plugins.browseExamples) { tab = .discovery }
                  .buttonStyle(PaperButton(primary: true, compact: true))
                installMenu
              }.padding(.top, 3)
            }
          }
        }
      } else {
        HStack(spacing: 8) {
          AtlasTextField(AtlasL10n.Plugins.search, text: $query, icon: "magnifyingglass", clearable: true, fieldHeight: 30)
          installMenu
          folderUtilities
        }
        HStack(spacing: 7) {
          ForEach(Filter.allCases, id: \.self) { kind in
            AtlasPillOption(title: kind.title, selected: filter == kind) { filter = kind }
          }
        }
        let results = filtered
        if results.isEmpty {
          AtlasSectionCard {
            detail(AtlasL10n.Plugins.noMatches)
            Button(AtlasL10n.Plugins.clearFilters) { query = ""; filter = .all }
              .buttonStyle(PaperButton(compact: true))
          }
        }
        ForEach(results, id: \.installLocation) { plugin in installedCard(plugin) }
      }
    }
  }

  private var installMenu: some View {
    Menu {
      Button(AtlasL10n.Plugins.zipInstall, action: chooseZip)
      Button(AtlasL10n.Plugins.urlInstall) { openForm(.package) }
      Divider()
      Button(AtlasL10n.Plugins.copyInstall) { chooseFolder(link: false) }
      Button(AtlasL10n.Plugins.linkFolder) { chooseFolder(link: true) }
    } label: {
      Label(AtlasL10n.Plugins.installMenu, systemImage: "folder.badge.plus")
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .padding(.horizontal, 7)
    .frame(height: 30)
    .modifier(AtlasInputWell())
  }

  private var folderUtilities: some View {
    Group {
      Button {
        problem = nil
        publishChanges()
      } label: {
        toolbarLabel(AtlasL10n.Plugins.refresh, icon: "arrow.clockwise")
      }
      Button(action: openFolder) {
        toolbarLabel(AtlasL10n.Plugins.openFolder, icon: "folder")
      }
    }.buttonStyle(.plain).fixedSize()
  }

  private func toolbarLabel(_ title: String, icon: String) -> some View {
    Label(title, systemImage: icon)
      .font(.system(size: 12)).padding(.horizontal, 9)
      .frame(height: 30).modifier(AtlasInputWell()).contentShape(Rectangle())
  }

  private func installedCard(_ plugin: LocalPlugin) -> some View {
    AtlasSectionCard {
      HStack(alignment: .top, spacing: 12) {
        badgeIcon(plugin.icon)
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            heading(plugin.name)
            if !plugin.version.isEmpty { versionLabel(plugin.version) }
          }
          if !plugin.description.isEmpty { detail(plugin.description) }
          AtlasFlowLayout(spacing: 5) {
            AtlasStamp(title: category(of: plugin), ink: AtlasPalette.blueInk)
            if plugin.isSymlink {
              AtlasStamp(title: AtlasL10n.Plugins.developmentLink)
                .background(AtlasPalette.brass.opacity(0.2), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            if plugin.isWidgetPlugin && plugin.widget?.allowFileBridge == true {
              AtlasStamp(title: AtlasL10n.Plugins.filePermission)
            }
            if plugin.isWidgetPlugin && LocalWidgetPluginSpec.developmentURL(plugin.widget?.devUrl) != nil {
              AtlasStamp(title: AtlasL10n.Plugins.developmentPort)
            }
            if plugin.isCommandPlugin { AtlasStamp(title: AtlasL10n.Plugins.paletteCommand) }
          }
        }
        Spacer(minLength: 2)
        Toggle(AtlasL10n.Plugins.enable, isOn: Binding(
          get: { !disabledIDs.contains(plugin.id) },
          set: { enabled in
            LocalPluginRegistry.setEnabled(enabled, pluginID: plugin.id, defaults: defaults)
            publishChanges()
          }
        )).toggleStyle(AtlasSwitchStyle()).fixedSize()
          .accessibilityLabel(AtlasL10n.Plugins.enableNamed(plugin.name))
      }
      PaperRule()
      HStack(spacing: 7) {
        Menu {
          if Self.supportsCardCode(plugin) {
            Button(AtlasL10n.Plugins.copyCardCode) {
              copy(plugin.widgetSnippet, target: .card(plugin.installLocation))
            }
          }
          Button(AtlasL10n.Plugins.revealInFinder) {
            NSWorkspace.shared.activateFileViewerSelecting([plugin.directory])
          }
        } label: {
          Image(systemName: "ellipsis").frame(width: 30, height: 26)
            .accessibilityLabel(AtlasL10n.Classroom.more)
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).modifier(AtlasInputWell())
        if copied?.target == .card(plugin.installLocation) {
          Label(AtlasL10n.Plugins.copied, systemImage: "checkmark")
            .font(.caption).foregroundStyle(AtlasPalette.sage)
        }
        Spacer(minLength: 0)
        Button(plugin.isSymlink ? AtlasL10n.Plugins.removeLink : AtlasL10n.Plugins.uninstall, role: .destructive) {
          if plugin.isSymlink { remove(plugin) } else { pendingRemoval = plugin }
        }.buttonStyle(PaperButton(compact: true))
      }
    }
  }

  private var discoveryPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        if fetching { ProgressView().controlSize(.small) }
        Spacer()
        Button(AtlasL10n.Plugins.registryAddress) { openForm(.registry) }
        Button(AtlasL10n.Plugins.refreshCatalog) { catalogRevision += 1 }.disabled(fetching)
      }.buttonStyle(PaperButton(compact: true))
      if let catalogIssue { detail(catalogIssue) }
      ForEach(catalog) { item in
        AtlasSectionCard {
          HStack(alignment: .top, spacing: 12) {
            badgeIcon(item.icon)
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .firstTextBaseline, spacing: 7) {
                heading(item.name)
                versionLabel(item.version)
              }
              HStack(spacing: 7) {
                Text(item.author).font(.caption).foregroundStyle(AtlasPalette.umber)
              }
              detail(item.summary)
              AtlasFlowLayout(spacing: 5) {
                ForEach(Array(item.capabilities.enumerated()), id: \.offset) { _, capability in
                  AtlasStamp(title: capabilityLabel(capability), ink: AtlasPalette.blueInk)
                }
              }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
              let installed = plugins.first { $0.id == item.id }
              if let installed, !item.offersUpdate(to: installed.version) {
                AtlasStamp(title: AtlasL10n.Plugins.installed, ink: AtlasPalette.sage)
              } else {
                Button(installed == nil ? AtlasL10n.Plugins.install : AtlasL10n.Plugins.updatePlugin) {
                  perform(AtlasL10n.Plugins.installFailed, initial: item.downloadUrl == nil
                    ? AtlasL10n.Plugins.verifying : AtlasL10n.Plugins.downloading) {
                    _ = try await item.install { await verifying() }
                  }
                }.buttonStyle(PaperButton(primary: true, compact: true))
              }
              if let homepage = item.homepage {
                Link(AtlasL10n.Plugins.homepage, destination: homepage).font(.caption)
              }
            }
          }
        }
      }
      AtlasSectionCard {
        HStack(alignment: .top, spacing: 12) {
          badgeIcon("curlybraces")
          VStack(alignment: .leading, spacing: 7) {
            heading(AtlasL10n.Plugins.developTitle)
            detail(AtlasL10n.Plugins.developHint)
            HStack(spacing: 7) {
              Button(AtlasL10n.Plugins.openFolder, action: openFolder).buttonStyle(PaperButton(compact: true))
              copyButton(AtlasL10n.Plugins.copyManifest, text: manifestTemplate, target: .manifest)
            }
          }
        }
      }
    }
  }

  private func capabilityLabel(_ capability: String) -> String {
    switch capability {
    case "sync": AtlasL10n.Plugins.capSync
    case "inline": AtlasL10n.Plugins.capInline
    case "sheet": AtlasL10n.Plugins.capSheet
    case "workspace": AtlasL10n.Plugins.workbench
    case "command": AtlasL10n.Plugins.commandType
    default: capability
    }
  }

  private func openForm(_ kind: AddressForm) {
    problem = nil
    address = kind == .registry ? defaults.string(forKey: Self.registryKey) ?? "" : ""
    digest = ""
    form = kind
  }

  private func addressForm(_ kind: AddressForm) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      heading(kind == .registry ? AtlasL10n.Plugins.registryAddress : AtlasL10n.Plugins.urlInstall)
      AtlasTextField(kind == .registry ? AtlasL10n.Plugins.registryPlaceholder : AtlasL10n.Plugins.packageURL,
        text: $address, icon: "link")
      if kind == .package { AtlasTextField(AtlasL10n.Plugins.packageSHA, text: $digest) }
      if let problem { detail(problem) }
      HStack {
        if let phase { ProgressView().controlSize(.small); detail(phase) }
        Spacer()
        Button(AtlasL10n.Common.cancel) { form = nil; problem = nil }
        Button(kind == .registry ? AtlasL10n.Common.save : AtlasL10n.Plugins.install) { submit(kind) }
          .keyboardShortcut(.defaultAction)
      }.buttonStyle(PaperButton(compact: true))
    }
    .disabled(working).interactiveDismissDisabled(working)
    .padding(22).frame(width: 460).background(AtlasPalette.paperHeader)
  }

  private func submit(_ kind: AddressForm) {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    let url = URL(string: trimmed)
    if !(kind == .registry && trimmed.isEmpty),
      url?.scheme?.lowercased() != "https" || url?.host?.isEmpty != false || url?.user != nil || url?.password != nil {
      problem = AtlasL10n.Plugins.invalidURL
      return
    }
    if kind == .registry {
      defaults.set(trimmed, forKey: Self.registryKey)
      catalogRevision += 1
      problem = nil
      form = nil
    } else if let url {
      let sha = digest.trimmingCharacters(in: .whitespacesAndNewlines)
      perform(AtlasL10n.Plugins.installFailed, initial: AtlasL10n.Plugins.downloading) {
        _ = try await PluginPackageInstaller().installFromURL(url, expectedSHA256: sha.isEmpty ? nil : sha,
          into: LocalPluginRegistry.defaultDirectory) { await verifying() }
      }
    }
  }

  @MainActor private func refreshCatalog() async {
    catalog = PluginMarketplaceRegistry.featured
    catalogIssue = nil
    fetching = false
    guard let saved = defaults.string(forKey: Self.registryKey), !saved.isEmpty, let url = URL(string: saved) else { return }
    fetching = true
    let result = await PluginMarketplaceRegistry.catalog(from: url)
    guard !Task.isCancelled else { return }
    fetching = false
    catalog = result.items
    catalogIssue = result.loadError.map { AtlasL10n.Plugins.registryOffline + " " + $0 }
  }

  private func chooseZip() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.zip]
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let zip = panel.url else { return }
    perform(AtlasL10n.Plugins.installFailed, initial: AtlasL10n.Plugins.verifying) {
      _ = try PluginPackageInstaller().installFromZip(zip, into: LocalPluginRegistry.defaultDirectory)
    }
  }

  private var manifestTemplate: String {
    """
    {
      "schemaVersion": 2,
      "id": "my-widget",
      "name": "\(AtlasL10n.Plugins.manifestExampleName)",
      "version": "1.0.0",
      "widget": {
        "entry": "index.html",
        "allowFileBridge": false
      }
    }
    """
  }

  private func category(of plugin: LocalPlugin) -> String {
    if plugin.isWidgetPlugin && plugin.isCommandPlugin { return AtlasL10n.Plugins.combinedType }
    return plugin.isWidgetPlugin ? AtlasL10n.Plugins.widgetType : AtlasL10n.Plugins.commandType
  }

  private func badgeIcon(_ icon: String) -> some View {
    Image(systemName: NSImage(systemSymbolName: icon, accessibilityDescription: nil) == nil ? "puzzlepiece.extension" : icon)
      .font(.system(size: 18, weight: .medium))
      .foregroundStyle(AtlasPalette.blueInk)
      .frame(width: 42, height: 42)
      .background(AtlasPalette.paperHeader, in: RoundedRectangle(cornerRadius: 9))
      .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(AtlasPalette.brass.opacity(0.55), lineWidth: 0.8) }
      .accessibilityHidden(true)
  }

  private func heading(_ title: String) -> some View {
    Text(title).font(AtlasTypeface.reading.font(17, weight: .semibold))
      .foregroundStyle(AtlasPalette.ink)
      .accessibilityAddTraits(.isHeader)
  }

  private func detail(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(AtlasPalette.umber)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func versionLabel(_ version: String) -> some View {
    Text(version).font(AtlasTypeface.code.font(11)).foregroundStyle(AtlasPalette.umber)
      .lineLimit(1)
  }

  private func copy(_ text: String, target: CopyTarget) {
    NSPasteboard.general.clearContents()
    if NSPasteboard.general.setString(text, forType: .string) { copied = .init(target: target) }
  }

  private func copyButton(_ title: String, text: String, target: CopyTarget) -> some View {
    HStack(spacing: 7) {
      Button(title) {
        copy(text, target: target)
      }.buttonStyle(PaperButton(compact: true))
      if copied?.target == target {
        Label(AtlasL10n.Plugins.copied, systemImage: "checkmark")
          .font(.caption).foregroundStyle(AtlasPalette.sage)
      }
    }
  }

  private func reload() {
    plugins = LocalPluginRegistry.discover()
    disabledIDs = LocalPluginRegistry.disabledIDs(in: defaults)
  }

  private func publishChanges() {
    NotificationCenter.default.post(name: .atlasLocalPluginsChanged, object: nil)
  }

  private func chooseFolder(link: Bool) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = link ? AtlasL10n.Plugins.linkFolder : AtlasL10n.Plugins.copyInstall
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    perform(AtlasL10n.Plugins.installFailed) {
      _ = try LocalPluginRegistry.installFromFolder(folder, link: link)
    }
  }

  private func openFolder() {
    let folder = LocalPluginRegistry.defaultDirectory
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      problem = NSWorkspace.shared.open(folder) ? nil : AtlasL10n.Plugins.openFolderFailed
    } catch {
      problem = AtlasL10n.Plugins.openFolderFailed
    }
  }

  private func remove(_ plugin: LocalPlugin) {
    perform(plugin.isSymlink ? AtlasL10n.Plugins.removeLinkFailed : AtlasL10n.Plugins.uninstallFailed) {
      try LocalPluginRegistry.uninstall(plugin)
    }
  }

  @MainActor private func verifying() { phase = AtlasL10n.Plugins.verifying }

  private func perform(_ failure: String, initial: String = AtlasL10n.Plugins.updating,
                       action: @escaping @Sendable () async throws -> Void) {
    guard !working else { return }
    phase = initial
    problem = nil
    Task { @MainActor in
      defer { phase = nil }
      do {
        try await Task.detached(priority: .userInitiated, operation: action).value
        form = nil
        publishChanges()
      } catch CocoaError.fileWriteFileExists {
        problem = failure + " " + AtlasL10n.Plugins.locationOccupied
      } catch {
        problem = failure + " " + error.localizedDescription
      }
    }
  }
}
