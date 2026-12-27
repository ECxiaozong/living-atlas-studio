import AppKit
import AtlasCore
import SwiftUI

@MainActor final class GitHubSyncModel: ObservableObject {
  private typealias Copy = AtlasL10n.GitHubSync
  private let engine: GitHubSyncEngine
  private let vault: any GitHubTokenStore
  private let defaults: UserDefaults
  var schedulingChanged: (() -> Void)?
  @Published var config: GitHubSyncConfig {
    didSet {
      config.save(to: defaults)
      if config.repository != oldValue.repository || config.branch != oldValue.branch { resetRemote() }
      if config != oldValue { schedulingChanged?() }
    }
  }
  @Published private(set) var token = "" {
    didSet { if token != oldValue { schedulingChanged?() } }
  }
  @Published var info: GitHubConnectionInfo?
  @Published var summary: ProjectArchiveSummary?
  @Published var cursor: GitHubWorkspaceSyncCursor?
  @Published var conflict: GitHubSyncConflict?
  @Published var workspaces: [GitHubRemoteWorkspaceSummary] = []
  @Published var commits: [GitHubSyncCommit] = []
  @Published var listed = false
  @Published var busy = false
  @Published var phase = ""
  @Published var problem: String?
  @Published var result: String?

  init(defaults: UserDefaults, vault: any GitHubTokenStore = KeychainGitHubTokenStore(), engine: GitHubSyncEngine? = nil) {
    self.defaults = defaults
    self.engine = engine ?? GitHubSyncEngine(defaults: defaults)
    self.vault = vault
    config = .load(from: defaults)
  }

  var ready: Bool { !token.isEmpty && config.normalizedRepository != nil && config.validBranch }
  var repoURL: URL? { config.normalizedRepository.flatMap { URL(string: "https://github.com/\($0.owner)/\($0.repo)") } }
  var status: String {
    if busy { return Copy.working }
    if problem != nil { return Copy.failed }
    if conflict != nil { return Copy.diverged }
    return ready ? Copy.ready : Copy.setup
  }

  private func resetRemote() {
    info = nil
    cursor = nil
    conflict = nil
    result = nil
    problem = nil
    listed = false
    commits = []
    workspaces = []
  }

  func load(store: AtlasStore?) {
    operation?.cancel()
    operation = nil
    operationID = UUID()
    busy = false
    phase = ""
    resetRemote()
    summary = nil
    token = ""
    guard let store else { return }
    do { token = try vault.readToken() ?? ""; try loadSummary(store) }
    catch { problem = error.localizedDescription }
  }

  func refreshSummary(store: AtlasStore?) {
    do { try loadSummary(store) } catch { problem = error.localizedDescription }
  }

  private func loadSummary(_ store: AtlasStore?) throws {
    summary = try store?.projectArchiveSummary()
    let last = store.flatMap { GitHubWorkspaceSyncCursor.load(workspaceID: $0.workspaceID, from: defaults) }
    let repository = config.normalizedRepository.map { "\($0.owner)/\($0.repo)".lowercased() }
    cursor = last?.repository == repository && last?.branch == config.branch ? last : nil
  }

  func editToken(_ value: String) {
    do {
      let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
      try vault.writeToken(cleaned.isEmpty ? nil : cleaned)
      token = cleaned
      resetRemote()
    } catch { problem = error.localizedDescription }
  }

  private var operationID = UUID()
  private var operation: Task<Void, Never>?
  private func run(_ action: @escaping @MainActor () async throws -> Void) async {
    guard !busy, !Task.isCancelled else { return }
    let id = UUID()
    operationID = id
    busy = true
    phase = ""
    problem = nil
    let task = Task {
      do {
        try Task.checkCancellation()
        try await action()
      } catch {
        if !Task.isCancelled && operationID == id { problem = error.localizedDescription }
      }
    }
    operation = task
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    if operationID == id {
      operation = nil
      busy = false
    }
  }

  private func reporter() -> GitHubSyncEngine.Progress {
    let id = operationID
    return { [weak self] message in
      Task { @MainActor in
        guard let self, self.busy, self.operationID == id else { return }
        self.phase = message
      }
    }
  }

  private func lists() async throws {
    async let remote = engine.listRemoteWorkspaces(config: config, token: token)
    async let history = engine.listRecentCommits(config: config, token: token)
    let values = try await (remote, history)
    try Task.checkCancellation()
    (workspaces, commits) = values
    listed = true
  }

  func refresh() async { await run { try await self.lists() } }

  func verify() async {
    await run {
      let info = try await self.engine.verifyConnection(config: self.config, token: self.token)
      try Task.checkCancellation()
      self.info = info
      try await self.lists()
    }
  }

  func create(name: String) async {
    await run {
      let info = try await self.engine.createPrivateRepository(name: name, description: CoreL10n.Plugins.githubSyncSummary,
        token: self.token)
      try Task.checkCancellation()
      self.config.repository = info.repoFullName
      self.config.branch = info.defaultBranch
      self.info = info
      try await self.lists()
    }
  }

  func sync(_ mode: GitHubSyncMode, session: Session) async {
    guard let store = session.store, ready else { return }
    await run {
      self.result = nil
      let id = self.operationID
      let outcome = try await self.engine.sync(store: store, config: self.config, token: self.token, mode: mode,
        progress: self.reporter())
      guard self.operationID == id, store.sharesWorkspace(with: session.store) else { return }
      self.conflict = nil
      switch outcome {
      case .conflict(let conflict): self.conflict = conflict
      case .upToDate: self.result = Copy.synced
      case .pushed(_, let uploaded, let skipped, let boards, let warnings):
        self.result = ([Copy.pushed(uploaded, skipped, boards)] + warnings).joined(separator: "\n")
      case .pulled(_, let count, let backup, _):
        self.result = Copy.pulled(count, backup.path)
        try session.refreshAfterLifecycle(session.store ?? store)
      }
      try self.loadSummary(store)
      if session.area == .workbench,
        session.workbenches.first(where: { $0.id == session.activeWorkbenchID })?.card.plugin.id == GitHubSyncPlugin.pluginID {
        try await self.lists()
      }
    }
  }

  func open(_ id: String, name: String, copy: Bool, session: Session) async {
    let panel = NSSavePanel()
    panel.title = copy ? Copy.copy : Copy.openLocal
    panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    await run {
      let local = try await self.engine.pullAsNewWorkspace(remoteWorkspaceID: id, destination: url,
        config: self.config, token: self.token, assignNewWorkspaceID: copy, progress: self.reporter())
      try Task.checkCancellation()
      try session.open(local)
    }
  }
}

struct GitHubSyncWorkbenchView: View {
  private typealias Copy = AtlasL10n.GitHubSync
  @ObservedObject var session: Session
  let close: () -> Void
  @ObservedObject private var model: GitHubSyncModel
  @ViewState private var reveal = false
  @ViewState private var creating = false
  @ViewState private var name = "living-atlas-sync"

  init(session: Session, close: @escaping () -> Void, vault: (any GitHubTokenStore)? = nil) {
    self.session = session
    self.close = close
    if let vault {
      let offlineModel = GitHubSyncModel(defaults: session.defaults, vault: vault)
      offlineModel.load(store: session.store)
      model = offlineModel
    } else {
      model = session.githubSync
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(AtlasPalette.blueInk)
        Text(CoreL10n.Plugins.githubSyncName).font(AtlasTypeface.reading.font(17, weight: .semibold))
          .foregroundStyle(AtlasPalette.ink).lineLimit(1)
        AtlasStamp(title: model.status)
        Spacer()
        Button(AtlasL10n.Plugins.returnToBoard, action: close).buttonStyle(PaperButton(primary: true, compact: true))
      }.padding(.horizontal, 16).frame(height: 40)
      Rectangle().fill(AtlasPalette.gold.opacity(0.55)).frame(height: 1)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          current
          connection
          remoteList
          history
        }.buttonStyle(PaperButton(compact: true)).padding(16).frame(maxWidth: 820)
          .frame(maxWidth: .infinity)
      }
    }
    .background(AtlasPalette.paper)
    .task(id: session.activeWorkbenchID) {
      guard session.workbenches.first(where: { $0.id == session.activeWorkbenchID })?.card.plugin.id == GitHubSyncPlugin.pluginID else { return }
      model.refreshSummary(store: session.store)
      if model.ready && model.problem == nil && model.conflict == nil { await model.refresh() }
    }
  }

  private var current: some View {
    AtlasSectionCard(title: Copy.current) {
      HStack {
        Text(model.summary?.title ?? "").font(AtlasTypeface.readingMedium.font(18)).foregroundStyle(AtlasPalette.ink)
        Spacer()
        AtlasStamp(title: model.status, ink: model.problem == nil ? AtlasPalette.blueInk : AtlasPalette.terracotta)
      }
      if let summary = model.summary {
        Text(Copy.attachments(summary.assets, ByteCountFormatter.string(fromByteCount: Int64(summary.bytes), countStyle: .file)))
          .font(.caption).foregroundStyle(AtlasPalette.umber)
      }
      if let cursor = model.cursor, let repo = model.repoURL {
        HStack {
          Text(Copy.lastSync(gitHubDisplayDate(cursor.lastSyncedAt)))
            .font(.caption).foregroundStyle(AtlasPalette.umber)
          Link(String(cursor.lastCommitSHA.prefix(8)), destination: repo.appendingPathComponent("commit/" + cursor.lastCommitSHA))
        }
      }
      HStack {
        Button(Copy.syncNow) { sync(.smart) }.buttonStyle(PaperButton(primary: true, compact: true))
        if model.conflict == nil {
          Button(Copy.push) { sync(.forcePush) }
          Button(Copy.pull) { sync(.forcePull) }
        }
        if let repo = model.repoURL { Link(Copy.view, destination: repo) }
      }.disabled(model.busy || !model.ready)
      if model.busy {
        HStack { ProgressView().controlSize(.small); Text(model.phase) }.accessibilityElement(children: .combine)
      }
      if let result = model.result { Text(result).foregroundStyle(AtlasPalette.sage).textSelection(.enabled) }
      if let problem = model.problem { Text(problem).foregroundStyle(AtlasPalette.terracotta).textSelection(.enabled) }
      if let conflict = model.conflict {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
          Text(Copy.conflict).font(AtlasTypeface.reading.font(14)).foregroundStyle(AtlasPalette.ink)
          HStack(alignment: .top, spacing: 10) {
            comparisonColumn(heading: Copy.localVersion, title: conflict.local.title, device: conflict.local.deviceName,
              boardCount: conflict.local.boards.count, assetCount: conflict.local.assetCount, bytes: conflict.local.databaseBytes,
              deltaHeading: Copy.localBoards, boards: conflict.localOnlyBoards)
            comparisonColumn(heading: Copy.cloudVersion, title: conflict.remote.title, device: conflict.remote.device_name,
              boardCount: conflict.remote.boards.count, assetCount: conflict.remote.assets.count, bytes: conflict.remote.database.bytes,
              deltaHeading: Copy.cloudBoards, boards: conflict.remoteOnlyBoards, syncedAt: conflict.remote.synced_at)
          }
          ViewThatFits(in: .horizontal) {
            HStack { conflictActions(conflict) }
            VStack(alignment: .leading) { conflictActions(conflict) }
          }.disabled(model.busy)
        }
        .padding(14)
        .background(AtlasPalette.terracotta.opacity(0.06), in: shape)
        .overlay { shape.strokeBorder(AtlasPalette.terracotta.opacity(0.28)).allowsHitTesting(false) }
      }
    }
  }

  private func comparisonColumn(heading: String, title: String, device: String, boardCount: Int, assetCount: Int,
                                bytes: Int, deltaHeading: String, boards: [String], syncedAt: String? = nil) -> some View {
    let accent = syncedAt == nil ? AtlasPalette.blueInk : AtlasPalette.sage
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return VStack(alignment: .leading, spacing: 7) {
      HStack {
        AtlasStamp(title: heading, ink: accent)
        Spacer()
        Image(systemName: syncedAt == nil ? "desktopcomputer" : "cloud")
          .foregroundStyle(accent).accessibilityHidden(true)
      }
      Text(title).font(AtlasTypeface.readingMedium.font(16)).foregroundStyle(AtlasPalette.ink)
      VStack(alignment: .leading, spacing: 4) {
        Text(device)
        Text(Copy.counts(assetCount, boardCount))
        LabeledContent(Copy.snapshotSize, value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        if let syncedAt {
          Text(Copy.lastSync(gitHubDisplayDate(syncedAt)))
          if boardCount == 0 { Text(Copy.noBoardList) }
        }
      }
      .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
      if !boards.isEmpty {
        PaperRule()
        Text(deltaHeading).font(.caption.weight(.semibold))
        AtlasFlowLayout {
          ForEach(Array(boards.enumerated()), id: \.offset) { _, board in
            Text(board).padding(.horizontal, 8).padding(.vertical, 3)
              .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.35)).allowsHitTesting(false) }
          }
        }
      }
    }
    .font(.caption).foregroundStyle(AtlasPalette.ink).padding(12)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(AtlasPalette.paperInset, in: shape)
    .overlay { shape.strokeBorder(AtlasPalette.line).allowsHitTesting(false) }
    .textSelection(.enabled)
  }

  private func sync(_ mode: GitHubSyncMode) { Task { await model.sync(mode, session: session) } }

  @ViewBuilder private func conflictActions(_ conflict: GitHubSyncConflict) -> some View {
    Button(Copy.resolvePull) { sync(.forcePull) }
    Button(Copy.resolvePush) { sync(.forcePush) }
    Button(Copy.copy) { Task { await model.open(conflict.workspaceID, name: conflict.remote.title, copy: true, session: session) } }
  }

  private var connection: some View {
    AtlasSectionCard(title: Copy.connection) {
      field(Copy.token) {
        let token = Binding(get: { model.token }, set: model.editToken)
        if reveal { AtlasTextField(Copy.token, text: token) }
        else {
          SecureField(Copy.token, text: token).textFieldStyle(.plain)
            .font(.system(size: 12.5)).padding(.horizontal, 9).frame(minHeight: 29)
            .modifier(AtlasInputWell())
        }
        HStack {
          Button(reveal ? Copy.hide : Copy.show) { reveal.toggle() }
          Button(Copy.clear) { model.editToken("") }.disabled(model.token.isEmpty)
          Link(Copy.getToken, destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
        }
      }
      field(Copy.repository) { AtlasTextField(Copy.repoExample, text: $model.config.repository) }
      field(Copy.branch) { AtlasTextField(Copy.branch, text: $model.config.branch) }
      HStack {
        Button(Copy.verify) { Task { await model.verify() } }.disabled(!model.ready)
        Button(Copy.create) { creating.toggle() }.disabled(model.token.isEmpty)
        if let info = model.info {
          AtlasStamp(title: "@\(info.username) · \(info.isPrivate ? Copy.privateRepo : Copy.publicRepo)")
        }
      }
      if creating {
        field(Copy.name) {
          AtlasTextField(Copy.name, text: $name)
          Button(Copy.confirmCreate) {
            Task { await model.create(name: name); if model.info != nil && model.problem == nil { creating = false } }
          }.disabled(name.isEmpty || model.token.isEmpty)
        }
      }
      PaperRule()
      Toggle(Copy.markdown, isOn: $model.config.exportMarkdownBoards).toggleStyle(AtlasSwitchStyle())
      HStack {
        Toggle(Copy.auto, isOn: $model.config.autoSyncEnabled).toggleStyle(AtlasSwitchStyle())
        if model.config.autoSyncEnabled {
          Picker(Copy.interval, selection: $model.config.autoSyncIntervalMinutes) {
            ForEach(Array(Set([5, 10, 30, model.config.autoSyncIntervalMinutes])).sorted(), id: \.self) {
              Text(Copy.minutes($0)).tag($0)
            }
          }.fixedSize()
        }
      }
    }.toggleStyle(AtlasSwitchStyle()).disabled(model.busy)
  }

  private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(AtlasPalette.umber)
      content()
    }
  }

  private var remoteList: some View {
    AtlasSectionCard(title: Copy.remote) {
      Button(Copy.refresh) { Task { await model.refresh() } }.disabled(model.busy || !model.ready)
      if model.listed && model.workspaces.isEmpty {
        Text(Copy.noRemote).font(.caption).foregroundStyle(AtlasPalette.umber)
      }
      ForEach(model.workspaces) { item in
        PaperRule()
        HStack {
          VStack(alignment: .leading) {
            Text(item.title).font(AtlasTypeface.readingMedium.font(16)).foregroundStyle(AtlasPalette.ink)
            Text("\(item.deviceName) · \(gitHubDisplayDate(item.syncedAt))")
              .font(.caption).foregroundStyle(AtlasPalette.umber)
            Text(Copy.counts(item.assetCount, item.boardCount))
              .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
          }
          Spacer()
          if item.id == session.store?.workspaceID { AtlasStamp(title: Copy.opened) }
          else {
            Button(Copy.openLocal) { Task { await model.open(item.id, name: item.title, copy: false, session: session) } }
              .disabled(model.busy)
          }
        }
      }
    }
  }

  private var history: some View {
    AtlasSectionCard(title: Copy.commits) {
      if model.listed && model.commits.isEmpty {
        Text(Copy.noCommits).font(.caption).foregroundStyle(AtlasPalette.umber)
      }
      ForEach(model.commits) { item in
        if item.id != model.commits.first?.id { PaperRule() }
        HStack(alignment: .top, spacing: 8) {
          Circle().fill(AtlasPalette.gold).frame(width: 6, height: 6)
            .padding(.top, 6).accessibilityHidden(true)
          Link(String(item.sha.prefix(8)), destination: item.htmlURL).font(AtlasTypeface.code.font(11))
            .foregroundStyle(AtlasPalette.blueInk).padding(.horizontal, 7).padding(.vertical, 2)
            .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
          VStack(alignment: .leading, spacing: 3) {
            Text(item.message).font(AtlasTypeface.reading.font(13)).foregroundStyle(AtlasPalette.ink).lineLimit(2)
            Text("\(item.author) · \(gitHubDisplayDate(item.date))").font(.caption).foregroundStyle(AtlasPalette.umber)
          }
        }
      }
    }
  }

}

func gitHubDisplayDate(_ value: String) -> String {
  ISO8601DateFormatter().date(from: value)?.formatted(date: .abbreviated, time: .shortened) ?? value
}
