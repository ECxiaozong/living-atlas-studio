import AtlasCore
import SwiftUI

/// SwiftUI keys each stage by its lifetime, independently of the card currently in focus.
struct PluginWorkbench: Identifiable {
  let id: UUID
  let card: PluginWidgetCard
  let store: AtlasStore
  let file: URL?
}

struct PluginWorkbenchHost: View {
  @ObservedObject var session: Session

  var body: some View {
    ZStack {
      ForEach(session.workbenches) { bench in
        let active = session.area == .workbench && session.activeWorkbenchID == bench.id
        Group {
          if bench.card.plugin.id == GitHubSyncPlugin.pluginID {
            GitHubSyncWorkbenchView(session: session, close: { session.area = .overview })
          } else {
            PluginWidgetStage(card: bench.card, store: bench.store, presentation: .workspace, isActive: active,
              focusTarget: { if active { session.workbenchHighlight = $0 } }, close: { session.area = .overview })
          }
        }
          .opacity(active ? 1 : 0)
          .allowsHitTesting(active)
          .accessibilityHidden(!active)
      }
    }
    .allowsHitTesting(session.area == .workbench)
  }
}

extension Session {
  func refreshSidebarPlugins(in directory: URL = LocalPluginRegistry.defaultDirectory) {
    let disabled = LocalPluginRegistry.disabledIDs(in: defaults)
    var seen = Set<String>()
    let plugins = LocalPluginRegistry.discoverWidgets(in: directory).filter {
      $0.isSidebarWorkbenchPlugin && !disabled.contains($0.id) && seen.insert($0.id).inserted
    }
    if plugins != sidebarPlugins { sidebarPlugins = plugins }
    let retained = workbenches.filter { plugins.contains($0.card.plugin) }
    if retained.count != workbenches.count { workbenches = retained }
    if let activeWorkbenchID, !workbenches.contains(where: { $0.id == activeWorkbenchID }) {
      workbenchHighlight = nil
      area = .overview
    }
  }

  func openSidebarPlugin(_ plugin: LocalPlugin) {
    guard let store else { return }
    perform {
      if let mounted = workbenches.first(where: { $0.card.plugin == plugin && $0.store.canvasID == store.canvasID }),
        mounted.file != nil, let entry = mounted.card.entry, let current = try? store.boardWidgetDescriptor(entry: entry),
        current.hasSameBinding(as: mounted.card.descriptor),
        mounted.file == mounted.card.boundFile(in: store.directory) {
        activateWorkbench(mounted.id)
        return
      }
      let binding = try store.workbenchBinding(pluginID: plugin.id)
      let card = PluginWidgetCard(entry: binding?.entry, title: binding?.title ?? plugin.sidebarLabel,
        descriptor: binding?.descriptor ?? .unbound(pluginID: plugin.id), plugin: plugin)
      presentWorkbench(card, in: store.canvas(binding?.canvasID ?? store.canvasID))
    }
  }

  func openAnchoredWorkbench(_ card: PluginWidgetCard, in canvas: AtlasStore) -> Bool {
    guard card.initialFocusTarget?.isEmpty == false, sidebarPlugins.contains(card.plugin),
      canvas.sharesWorkspace(with: store) else { return false }
    workbenchHighlight = card.id
    presentWorkbench(card, in: canvas)
    return true
  }

  func presentWorkbench(_ card: PluginWidgetCard, in canvas: AtlasStore) {
    guard canvas.sharesWorkspace(with: store), sidebarPlugins.contains(card.plugin) else { return }
    let previous = workbenches.first { $0.card.plugin.id == card.plugin.id }
    let file = card.boundFile(in: canvas.directory)
    let id = previous.flatMap { $0.card.devURL == card.devURL ? $0.id : nil } ?? UUID()
    let bench = PluginWorkbench(id: id, card: card, store: canvas, file: file)
    if let index = workbenches.firstIndex(where: { $0.card.plugin.id == card.plugin.id }) {
      workbenches[index] = bench
    } else {
      workbenches.append(bench)
    }
    activateWorkbench(id)
  }

  private func activateWorkbench(_ id: UUID) {
    workbenches.removeAll { $0.id != id && !$0.card.plugin.sidebarKeepAlive }
    activeWorkbenchID = id
    area = .workbench
  }

  func handleWorkspaceOpen(_ note: Notification) {
    guard let canvas = note.object as? AtlasStore, canvas.sharesWorkspace(with: store),
      let id = note.userInfo?["plugin"] as? String,
      let plugin = sidebarPlugins.first(where: { $0.id == id }) else { return }
    perform {
      let target = try (note.userInfo?["card"] as? String).map { cardID in
        guard let target = try canvas.boardWidgets().first(where: { $0.entry.id == cardID && $0.descriptor.pluginID == id }) else {
          throw AtlasStoreError.invalid(AtlasL10n.Canvas.这张画布卡片已移除)
        }
        return target
      }
      if canvas.canvasID != store?.canvasID { try switchCanvas(canvas.canvasID) }
      var focus = target?.descriptor.params ?? [:]
      if let mode = note.userInfo?["mode"] as? String { focus["mode"] = mode }
      if focus.isEmpty, let target { focus["cardId"] = target.entry.id }
      workbenchHighlight = target?.entry.id
      presentWorkbench(.init(entry: target?.entry, title: target?.title ?? plugin.sidebarLabel,
        descriptor: target?.descriptor ?? .unbound(pluginID: id), plugin: plugin,
        modeOverride: note.userInfo?["mode"] as? String, initialFocusTarget: focus), in: canvas)
    }
  }
}
