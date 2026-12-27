import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
  static let atlasLifecycleChanged = Notification.Name("AtlasLifecycleChanged")
}

enum RecoveryPolicy {
  static let rootKey = "local.livingatlas.backup.root",
    keepKey = "local.livingatlas.backup.retention"
  static func root(_ store: AtlasStore, defaults: UserDefaults = .standard) throws -> URL {
    if let path = defaults.string(forKey: rootKey) {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    return try store.defaultRecoveryRoot()
  }
  static func roots(_ store: AtlasStore, defaults: UserDefaults = .standard) throws -> [URL] {
    var paths = Set(
      defaults.stringArray(forKey: "local.livingatlas.backup.roots." + store.workspaceID) ?? [])
    paths.insert(try store.defaultRecoveryRoot().path)
    paths.insert(try root(store, defaults: defaults).path)
    return paths.sorted().map { URL(fileURLWithPath: $0, isDirectory: true) }
  }
  static func remember(_ root: URL, store: AtlasStore, defaults: UserDefaults = .standard) {
    let key = "local.livingatlas.backup.roots." + store.workspaceID
    var paths = Set(defaults.stringArray(forKey: key) ?? [])
    paths.insert(root.path)
    defaults.set(paths.sorted(), forKey: key)
  }
  static func keep(_ defaults: UserDefaults = .standard) -> Int {
    let n = defaults.integer(forKey: keepKey)
    return (1...365).contains(n) ? n : 7
  }
}

struct ProjectProtectionPanel: View {
  let store: AtlasStore
  var defaults: UserDefaults = .standard
  let onRestore: (URL) -> Void
  var onPurge: (URL) -> Void = { _ in }
  var onChanged: () -> Void = {}
  @Environment(\.dismiss) private var dismiss
  @ViewState private var tab = 0
  @ViewState private var summary: ProjectArchiveSummary?
  @ViewState private var objects = [RecyclableObject]()
  @ViewState private var versions = [ExportVersion]()
  @ViewState private var points = [URL]()
  @ViewState private var backupRoot: URL?
  @ViewState private var knownRoots = [URL]()
  @ViewState private var keep = 7
  @ViewState private var selected: String?
  @ViewState private var showTrash = true
  @ViewState private var typed = ""
  @Binding var busy: Bool
  @ViewState private var job: Task<Void, Never>?
  @ViewState private var status = ""
  @ViewState private var problem = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 6) {
        ForEach(Array([AtlasL10n.Settings.备份与恢复, AtlasL10n.Settings.内容导出,
                       AtlasL10n.Settings.回收站, AtlasL10n.Settings.永久清除].enumerated()), id: \.offset) { index, title in
          AtlasPillOption(title: title, selected: tab == index) { tab = index }
        }
      }.disabled(busy)
      Group {
        switch tab {
        case 0: backup
        case 1: content
        case 2: recycle
        default: purge
        }
      }.disabled(busy)
      if busy { Button(AtlasL10n.Settings.取消操作) { job?.cancel() }.buttonStyle(PaperButton()) }
      if !status.isEmpty {
        HStack(spacing: 8) {
          if busy { ProgressView().controlSize(.small) }
          Text(status).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.umber)
        }
      }
      if !problem.isEmpty {
        Text(problem).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.terracotta).textSelection(.enabled)
      }
    }

    .foregroundStyle(AtlasPalette.ink)
    .interactiveDismissDisabled(busy)
    .onAppear {
      refresh()
    }
  }
  private var backup: some View {
    VStack(alignment: .leading, spacing: 11) {
      Text(AtlasL10n.Center.safe).font(.callout).foregroundStyle(AtlasPalette.umber)
      if let summary {
        Text(
          AtlasL10n.Settings.backupContents(summary.assets,
            summary.bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(summary.bytes), countStyle: .file))
        )
        .font(.system(size: 12.5))
        .foregroundStyle(AtlasPalette.ink.opacity(0.84))
        if summary.originalArchives > 0 {
          Text(AtlasL10n.Settings.包含份完整聊天记录("\(summary.originalArchives)"))
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      HStack(spacing: 8) {
        Button(AtlasL10n.Settings.导出完整图谱备份) { exportPackage() }.buttonStyle(PaperButton(primary: true))
        Button(AtlasL10n.Settings.从图谱备份恢复副本) { importPackage() }.buttonStyle(PaperButton())
      }
      PaperRule().padding(.vertical, 2)
      Text(AtlasL10n.Settings.本机恢复点).font(AtlasTypeface.reading.font(15.5).weight(.medium))
      AtlasDisclosureCard(title: AtlasL10n.Center.recoverySettings, icon: "folder") {
        HStack(spacing: 8) {
          Button(AtlasL10n.Settings.更改位置) { chooseRoot() }.buttonStyle(PaperButton(compact: true))
        Text(backupRoot?.path ?? "")
          .font(AtlasTypeface.code.font(11.5))
          .foregroundStyle(AtlasPalette.umber)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
      Stepper(AtlasL10n.Settings.保留最近个有变更的日期("\(keep)"), value: $keep, in: 1...365)
        .font(.system(size: 12.5))
        .onChange(of: keep) { _, n in
          defaults.set(n, forKey: RecoveryPolicy.keepKey)
        }
      }
      HStack(spacing: 8) {
        Button(AtlasL10n.Settings.立即创建恢复点) { recovery() }.buttonStyle(PaperButton(compact: true))
        if let root = backupRoot {
          Button(AtlasL10n.Settings.在Finder中查看) { NSWorkspace.shared.open(root) }.buttonStyle(AtlasChipButtonStyle(emphasized: true))
        }
      }
      Group {
        if points.isEmpty {
          Text(AtlasL10n.Settings.还没有恢复点)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(AtlasPalette.paperInset.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(points, id: \.self) { p in
              HStack {
                Text(p.lastPathComponent)
                Spacer()
                Button(AtlasL10n.Settings.恢复为副本) { selectDestination(for: p) }
                  .buttonStyle(AtlasChipButtonStyle(emphasized: true))
                  .accessibilityLabel(AtlasL10n.Settings.将恢复为副本(p.lastPathComponent))
              }
            }
          }
        }
      }
    }
  }
  private var content: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(AtlasL10n.Settings.选择要导出的正式版本).font(AtlasTypeface.reading.font(15.5).weight(.medium))
      ForEach(versions) { v in
        AtlasPillOption(title: v.title + AtlasL10n.Settings.版本("\(v.ordinal)") + (v.isPDF ? AtlasL10n.Settings.批注PDF : "Markdown"),
          selected: selected == v.id) { selected = v.id }
      }
      Text(AtlasL10n.Settings.PDF副本保留页面和可见批注)
        .font(.system(size: 11.5))
        .foregroundStyle(AtlasPalette.umber)
      Button(AtlasL10n.Settings.导出选定版本) { exportSelection() }
        .buttonStyle(PaperButton(primary: true))
        .disabled(selected == nil)
    }
  }
  private var recycle: some View {
    VStack(alignment: .leading, spacing: 9) {
      AtlasSegmentedControl(
        selection: $showTrash,
        options: [
          .init(value: true, title: AtlasL10n.Settings.已回收),
          .init(value: false, title: AtlasL10n.Settings.图谱中的内容)
        ],
        compact: true
      )
      .frame(maxWidth: 320)
      Group {
        let visible = objects.filter { $0.deleted == showTrash }
        if visible.isEmpty {
          Text(showTrash ? AtlasL10n.Settings.回收站为空 : AtlasL10n.Settings.当前图谱没有可移入回收站的资料)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(AtlasPalette.paperInset.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
          VStack(alignment: .leading, spacing: 7) {
            ForEach(visible) { item in
              HStack {
                Text(item.title).font(AtlasTypeface.reading.font(13.5)).lineLimit(2)
                Spacer()
                Button(item.deleted ? AtlasL10n.Settings.恢复 : AtlasL10n.Settings.移入回收站) {
                  do {
                    try store.setRecycled(item, deleted: !item.deleted)
                    refresh()
                    onChanged()
                  } catch { problem = error.localizedDescription }
                }
                .buttonStyle(PaperButton(compact: true))
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
              }
            }
          }
        }
      }
      Text(AtlasL10n.Feedback.移入回收站后)
        .font(.system(size: 11.5))
        .foregroundStyle(AtlasPalette.umber)
    }
  }
  private var purge: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(AtlasL10n.Settings.永久清除这个图谱).font(AtlasTypeface.reading.font(15.5).weight(.medium)).foregroundStyle(AtlasPalette.terracotta)
      Text(AtlasL10n.Feedback.将彻底删除此图谱的本地数据)
        .font(.system(size: 12.5))
        .foregroundStyle(AtlasPalette.ink.opacity(0.84))
      VStack(alignment: .leading, spacing: 4) {
        Text(store.directory.path).font(AtlasTypeface.code.font(11.5)).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
        ForEach(knownRoots, id: \.self) { root in
          Text(root.appendingPathComponent(store.workspaceID).path)
            .font(AtlasTypeface.code.font(11.5))
            .foregroundStyle(AtlasPalette.umber)
            .textSelection(.enabled)
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(AtlasPalette.paperInset.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75)
      }
      TextField(AtlasL10n.Settings.输入完整图谱名以确认, text: $typed)
        .textFieldStyle(.plain)
        .font(AtlasTypeface.reading.font(13.5))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(AtlasPalette.terracotta.opacity(0.42), lineWidth: 0.85)
        }
      Button(AtlasL10n.Settings.deleteNamedAtlas(summary?.title ?? ""), role: .destructive) {
        guard !knownRoots.isEmpty, let summary, typed == summary.title else { return }
        let alert = NSAlert()
        alert.messageText = AtlasL10n.Settings.永久清除3(summary.title)
        alert.informativeText = AtlasL10n.Settings.此操作无法撤销
        alert.addButton(withTitle: AtlasL10n.Settings.取消)
        alert.addButton(withTitle: AtlasL10n.Settings.永久清除)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
          try store.permanentlyErase(confirming: typed, recoveryRoots: knownRoots)
          dismiss()
          onPurge(store.directory)
        } catch { problem = error.localizedDescription }
      }
      .buttonStyle(PaperButton())
      .disabled(summary == nil || typed.isEmpty || typed != summary?.title)
    }
  }
  private func refresh() {
    do {
      summary = try store.projectArchiveSummary()
      objects = try store.recyclableObjects()
      versions = try store.exportVersions()
      let root = try RecoveryPolicy.root(store, defaults: defaults)
      backupRoot = root
      knownRoots = try RecoveryPolicy.roots(store, defaults: defaults)
      points = try store.recoveryPoints(at: root)
      keep = RecoveryPolicy.keep(defaults)
      problem = ""
    } catch { problem = error.localizedDescription }
  }
  private func chooseRoot() {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.canCreateDirectories = true
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      _ = try store.recoveryPoints(at: url)
      if let current = backupRoot { RecoveryPolicy.remember(current, store: store, defaults: defaults) }
      RecoveryPolicy.remember(url, store: store, defaults: defaults)
      defaults.set(url.path, forKey: RecoveryPolicy.rootKey)
      refresh()
    } catch { problem = error.localizedDescription }
  }
  private func performTask(
    _ op: @escaping @Sendable (@escaping @Sendable (String) throws -> Void) throws -> String,
    done: @escaping () -> Void = {}
  ) {
    problem = ""
    status = AtlasL10n.Settings.准备中
    busy = true
    let task = Task.detached { () -> String in
      try op { stage in
        try Task.checkCancellation()
        Task { @MainActor in status = stage }
      }
    }
    job = Task {
      do {
        status = try await withTaskCancellationHandler(
          operation: { try await task.value }, onCancel: { task.cancel() })
        refresh()
        done()
      } catch {
        problem = error is CancellationError ? AtlasL10n.Settings.已取消 : error.localizedDescription
        status = ""
      }
      busy = false
      job = nil
    }
  }
  private func exportPackage() {
    let p = NSSavePanel()
    p.allowedContentTypes = [UTType(filenameExtension: "latlas") ?? .data]
    p.nameFieldStringValue = (summary?.title ?? AtlasL10n.Navigation.图谱) + ".latlas"
    p.canCreateDirectories = true
    guard p.runModal() == .OK, let url = p.url else { return }
    let source = store
    performTask({ report in
      _ = try source.exportProject(to: url, replacing: true, progress: report)
      return AtlasL10n.Settings.已导出(url.lastPathComponent)
    })
  }
  private func importPackage() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [UTType(filenameExtension: "latlas") ?? .data]
    guard p.runModal() == .OK, let file = p.url else { return }
    selectDestination(for: file)
  }
  private func selectDestination(for file: URL) {
    let p = NSSavePanel()
    p.nameFieldStringValue = file.deletingPathExtension().lastPathComponent + AtlasL10n.Settings.恢复副本
    p.canCreateDirectories = true
    guard p.runModal() == .OK, let dest = p.url else { return }
    performTask(
      { report in
        _ = try AtlasStore.restoreProject(from: file, to: dest, progress: report)
        return AtlasL10n.Settings.副本已恢复
      },
      done: {
        dismiss()
        onRestore(dest)
      })
  }
  private func recovery() {
    guard let root = backupRoot else { return }
    let source = store
    let n = keep
    performTask({ report in
      try report(AtlasL10n.Settings.正在创建恢复点)
      _ = try source.saveRecoveryPoint(at: root, keep: n, force: true, progress: report)
      return AtlasL10n.Settings.恢复点已保存
    })
  }
  private func exportSelection() {
    guard let v = versions.first(where: { $0.id == selected }) else { return }
    if v.isPDF {
      do {
        let f = try store.pdf(versionID: v.id)
        do { _ = try store.readablePDF(f) } catch PDFUnlockError.required {
          guard let password = promptPDFPassword(f.title) else { return }
          _ = try store.readablePDF(f, password: password)
        }
      } catch {
        problem = error.localizedDescription
        return
      }
    }
    let withImages: Bool
    do { withImages = try store.exportImageCount(v) > 0 } catch {
      problem = error.localizedDescription
      return
    }
    let p = NSSavePanel()
    p.nameFieldStringValue =
      String(v.title.prefix(48)).replacingOccurrences(of: "/", with: "-") + AtlasL10n.Settings.版本2("\(v.ordinal)")
      + (v.isPDF ? "pdf" : "md")
    if withImages {
      p.title = AtlasL10n.Settings.导出到新的图文文件夹
      p.nameFieldStringValue =
        String(v.title.prefix(48)).replacingOccurrences(of: "/", with: "-") + AtlasL10n.Settings.图文
    }
    guard p.runModal() == .OK, let dest = p.url else { return }
    let source = store
    performTask({ report in
      try report(AtlasL10n.Settings.正在导出)
      if withImages {
        try source.exportMarkdownFolder(v, to: dest)
      } else {
        try source.exportContent(v, to: dest)
      }
      return AtlasL10n.Settings.已导出(dest.lastPathComponent)
    })
  }
}
