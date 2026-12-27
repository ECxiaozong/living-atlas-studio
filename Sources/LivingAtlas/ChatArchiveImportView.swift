import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

/// Embed this sheet in a workspace. Only selected, committed message versions reach the conversion callback.
struct ChatArchiveImportView: View {
  let store: AtlasStore
  let projectionNodeID: String?
  let sourceExcerpt: ChatArchiveExcerpt?
  let onQuestion: ((String) -> Void)?
  var onOrganize: (([ChatArchiveSource]) -> Void)? = nil
  init(
    store: AtlasStore, projectionNodeID: String? = nil, sourceExcerpt: ChatArchiveExcerpt? = nil,
    onOrganize: (([ChatArchiveSource]) -> Void)? = nil, onQuestion: ((String) -> Void)? = nil
  ) {
    self.store = store
    self.projectionNodeID = projectionNodeID
    self.sourceExcerpt = sourceExcerpt
    self.onOrganize = onOrganize
    self.onQuestion = onQuestion
  }
  @ViewState private var proposal: ChatProjectionPlan?
  @ViewState private var plans: [ChatProjectionPlan] = []
  @ViewState private var composeSources: [ChatArchiveSource] = []
  @ViewState private var highlighted: NSRange?
  @ViewState private var textSelection: NSRange?
  @Environment(\.dismiss) private var dismiss
  @ViewState private var namespace = AtlasL10n.Library.我的ChatGPT
  @ViewState private var paste = ""
  @ViewState private var pasteEditor = false
  @ViewState private var dropTarget = false
  @ViewState private var picker = false
  @ViewState private var archives: [SavedChatArchive] = []
  @ViewState private var preview: ChatImportPreview?
  @ViewState private var chosen: Set<String> = []
  @ViewState private var changes: [String: ChatImportChanges] = [:]
  @ViewState private var busy = false
  @ViewState private var status = ""
  @ViewState private var issue: String?
  @ViewState private var sources: [ChatArchiveSource] = []
  @ViewState private var selectedSource: ChatArchiveSource?
  @ViewState private var original: String?
  @ViewState private var saveTask: Task<ChatImportReceipt, Error>?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSheetHeader(title: AtlasL10n.Library.聊天记录, icon: "tray.and.arrow.down") {
        Button(AtlasL10n.Library.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true))
          .keyboardShortcut(.cancelAction).disabled(busy)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let selectedSource {
            originalPane(selectedSource)
          } else if let proposal {
            projectionPane(proposal)
          } else if !composeSources.isEmpty {
            ChatProjectionComposer(
              store: store, sources: composeSources,
              onPlan: {
                proposal = $0
                composeSources = []
                refreshArchives()
              }, onClose: { composeSources = [] })
          } else if let preview {
            previewPane(preview)
          } else {
            entryPane
          }
          if let issue {
            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(AtlasPalette.terracotta).textSelection(
              .enabled)
          }
          if !status.isEmpty {
            Text(status).foregroundStyle(AtlasPalette.umber).accessibilityIdentifier("chat-import-status")
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
      }
    }.padding(22).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
      }
      .frame(minWidth: 450, idealWidth: 740, minHeight: 420, idealHeight: 500)
      .task {
        refreshArchives()
        if let sourceExcerpt {
          openOrigin(sourceExcerpt)
        } else if let projectionNodeID {
          proposal = plans.first { $0.changes.contains(where: { $0.nodeID == projectionNodeID }) }
        }
      }
      .interactiveDismissDisabled(busy)
      .dropDestination(for: URL.self) { urls, _ in
        guard !busy, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
        inspectFile(url)
        return true
      } isTargeted: { dropTarget = $0 }
      .fileImporter(isPresented: $picker, allowedContentTypes: [.zip, .json, .plainText, .folder]) {
        result in
        switch result {
        case .failure(let error):
          if (error as NSError).code != NSUserCancelledError { issue = error.localizedDescription }
        case .success(let url):
          inspectFile(url)
        }
      }
  }

  private func inspectFile(_ url: URL) {
    let scope = namespace
    inspect {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      return try ChatArchiveParser.preview(file: url, namespace: scope)
    }
  }

  private var entryPane: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSectionCard(title: AtlasL10n.Library.导出来源) {
        AtlasTextField(AtlasL10n.Library.例如, text: $namespace, icon: "person.crop.circle", accessibilityLabel: AtlasL10n.Library.导出来源)
        Text(AtlasL10n.Library.再次导入时沿用同一来源名称)
          .font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
      }
      VStack(spacing: 12) {
        Image(systemName: "tray.and.arrow.down").font(.system(size: 26, weight: .light))
          .foregroundStyle(AtlasPalette.blueInk)
        Text(AtlasL10n.Library.chatDropPrompt).font(AtlasTypeface.reading.font(17).weight(.medium))
        HStack(spacing: 6) {
          ForEach([AtlasL10n.Library.zip, AtlasL10n.Library.json, AtlasL10n.Library.txt, AtlasL10n.Media.folder], id: \.self) { format in
            Text(format).font(.system(size: 11, weight: .medium)).foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 8).padding(.vertical, 3).background(AtlasPalette.paperInset, in: Capsule(style: .circular))
          }
        }
        HStack {
          Button(AtlasL10n.Library.选择导出文件或目录) { picker = true }.buttonStyle(PaperButton(primary: true))
          Button(AtlasL10n.Library.粘贴文本) { pasteEditor.toggle() }.buttonStyle(PaperButton())
        }.disabled(busy || namespace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.vertical, 24).frame(maxWidth: .infinity)
      .background(dropTarget ? AtlasPalette.blueInk.opacity(0.07) : AtlasPalette.paperInset.opacity(0.25),
        in: RoundedRectangle(cornerRadius: 14))
      .overlay {
        RoundedRectangle(cornerRadius: 14)
          .strokeBorder(AtlasPalette.blueInk.opacity(dropTarget ? 0.8 : 0.25),
            style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
          .allowsHitTesting(false)
      }
      if pasteEditor {
        AtlasSectionCard(title: AtlasL10n.Library.聊天文本) {
          AtlasTextArea(text: $paste, placeholder: AtlasL10n.Library.粘贴要保存的聊天原文, label: AtlasL10n.Library.要保存的原始文本)
            .frame(height: 110)
          Button(AtlasL10n.Library.预览文本) {
            let body = paste
            let scope = namespace
            inspect { try ChatArchiveParser.pasted(body, namespace: scope) }
          }
          .buttonStyle(PaperButton(compact: true))
          .disabled(busy || paste.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      if !plans.isEmpty {
        AtlasSectionCard(title: AtlasL10n.Library.转换历史) {
          ForEach(plans) { p in
            Button((p.changes.first?.item.title ?? AtlasL10n.Library.选段转换) + " · " + stateName(p.status)) {
              proposal = p
              issue = nil
            }.buttonStyle(PaperButton(compact: true))
          }
        }
      }
      if !archives.isEmpty {
        AtlasSectionCard(title: AtlasL10n.Library.当前图谱已保存的聊天记录) {
          ForEach(archives) { item in
            Button {
              let store = self.store
              inspect(saved: item) { try store.reopenChatArchive(item.id) }
            } label: {
              HStack(spacing: 9) {
                Image(systemName: "archivebox").foregroundStyle(AtlasPalette.blueInk)
                VStack(alignment: .leading, spacing: 3) {
                  Text(item.filename).font(.system(size: 13, weight: .medium))
                  Text(AtlasL10n.Library.已保存个会话("\(item.namespace)", "\(item.savedConversations)")).font(.caption)
                    .foregroundStyle(AtlasPalette.umber)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(AtlasPalette.umber)
              }.padding(8)
            }
            .buttonStyle(AtlasOptionStyle(shape: RoundedRectangle(cornerRadius: 7), selected: false))
            .disabled(busy)
          }
        }
      }
    }
  }

  @ViewBuilder private func previewPane(_ value: ChatImportPreview) -> some View {
    Button(AtlasL10n.Library.返回记录列表) { reset() }.buttonStyle(AtlasChipButtonStyle()).disabled(busy)
    Text(value.filename).font(AtlasTypeface.reading.font(18).weight(.medium))
    Text(AtlasL10n.Library.完整聊天文件会保存在本机).font(.callout)
    ForEach(value.conversations) { c in
      AtlasSectionCard {
        Toggle(
          isOn: Binding(
            get: { chosen.contains(c.id) },
            set: { flag in
              if flag { chosen.insert(c.id) } else { chosen.remove(c.id) }
              sources = []
              status = ""
            })
        ) {
          VStack(alignment: .leading, spacing: 5) {
            Text(c.title).font(.system(size: 13.5, weight: .medium))
            let counts = changes[c.id] ?? ChatImportChanges()
            Text(AtlasL10n.Library.条消息("\(c.messages.count)", "\(c.branchCount)", "\(c.attachmentCount)"))
              .font(.caption).foregroundStyle(AtlasPalette.umber)
            if let stamp = c.messages.compactMap(\.timestamp).min() {
              Text(AtlasL10n.Library.最早可用时间(stamp)).font(.caption).foregroundStyle(AtlasPalette.umber)
            } else {
              Text(AtlasL10n.Library.原消息时间未提供).font(.caption).foregroundStyle(AtlasPalette.umber)
            }
            AtlasFlowLayout {
              AtlasStamp(title: AtlasL10n.Library.新增("\(counts.new)"), ink: AtlasPalette.sage)
              AtlasStamp(title: AtlasL10n.Library.变更("\(counts.changed)"), ink: BoardTag.Color.ochre.ink)
              AtlasStamp(title: AtlasL10n.Library.已有("\(counts.unchanged)"))
            }
          }
        }.toggleStyle(AtlasCheckRow()).disabled(busy)
      }
    }
    if !value.diagnostics.isEmpty {
      AtlasDisclosureCard(title: AtlasL10n.Library.解析报告("\(value.diagnostics.count)")) {
        ForEach(Array(value.diagnostics.enumerated()), id: \.offset) { _, s in
          Text(s).font(.callout).textSelection(.enabled)
        }
      }
    }
    if busy && saveTask != nil {
      Button(AtlasL10n.Library.保存完当前会话后停止) { saveTask?.cancel() }.buttonStyle(PaperButton(compact: true))
    } else {
      HStack {
        Group {
          Button(
            chosen.isEmpty
              || chosen.contains(where: {
                (changes[$0]?.new ?? 0) + (changes[$0]?.changed ?? 0) > 0
              }) ? AtlasL10n.Library.保存并整理变更消息 : AtlasL10n.Library.整理所选会话
          ) { save(value, organize: true) }
          .buttonStyle(PaperButton(primary: true)).disabled(chosen.isEmpty || busy)
        }
        Button(chosen.isEmpty ? AtlasL10n.Library.仅保存原始文件 : AtlasL10n.Library.保存文件并导入所选会话) { save(value, organize: false) }.buttonStyle(PaperButton()).disabled(busy)
      }
    }
    if !sources.isEmpty {
      Divider()
      Text(AtlasL10n.Library.已保存的原消息).font(.headline)
      ForEach(sources) { msg in
        Button {
          highlighted = nil
          textSelection = nil
          selectedSource = msg
          original = nil
          issue = nil
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(AtlasL10n.Library.版本("\(msg.conversationTitle)", "\(Self.roleName(msg.role))", "\(msg.version)")).font(
              .caption
            ).foregroundStyle(AtlasPalette.umber)
            Text(msg.body.isEmpty ? AtlasL10n.Library.非文本消息 : msg.body).lineLimit(2)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }.buttonStyle(AtlasOptionStyle(shape: RoundedRectangle(cornerRadius: 8), selected: false))
      }
    }
  }
  private func openOrigin(_ excerpt: ChatArchiveExcerpt) {
    do {
      let located = try excerpt.resolve(in: store)
      highlighted = located.1
      textSelection = located.1
      original = nil
      selectedSource = located.0
    } catch { issue = error.localizedDescription }
  }
  @ViewBuilder private func originalPane(_ msg: ChatArchiveSource) -> some View {
    Button(AtlasL10n.Library.返回会话消息) {
      selectedSource = nil
      original = nil
    }.buttonStyle(AtlasChipButtonStyle())
    Text(msg.conversationTitle).font(.title3.bold())
    Text(
      AtlasL10n.Library.版本2("\(Self.roleName(msg.role))", "\(msg.version)", "\(msg.timestamp ?? AtlasL10n.Library.原时间未提供)")
    ).font(.caption)
    AtlasDisclosureCard(title: AtlasL10n.Library.记录详情) {
      Text(AtlasL10n.Library.originalRole(msg.rawRole ?? AtlasL10n.Library.未提供))
      if let parent = msg.parent {
        let body = sources.first { $0.conversationID == msg.conversationID && $0.externalID == parent }?.body ?? ""
        Text(AtlasL10n.Library.parentMessage(body.isEmpty ? parent : String(body.prefix(60))))
      }
    }.font(.caption)
    ChatSelectableMessage(source: msg, highlighted: highlighted) { textSelection = $0 }.frame(
      minHeight: 135, maxHeight: 215)
    if onQuestion != nil {
      Button(AtlasL10n.Library.从所选原句继续问) {
        guard let r = textSelection else { return }
        do {
          let ref = try store.chatReference(ChatArchiveExcerpt.capture(msg, range: r))
          dismiss()
          onQuestion?(ref)
        } catch { issue = error.localizedDescription }
      }.buttonStyle(PaperButton(primary: true, compact: true)).disabled(textSelection == nil)
    }
    ForEach(msg.parts.filter { $0.kind != "text" }, id: \.index) { part in
      Text(
        AtlasL10n.Library.附件或其他片段(partName(part.kind),
          part.status == "archived" ? AtlasL10n.Library.存在于原包 : part.status == "unavailable" ? AtlasL10n.Library.原包中未定位到 : AtlasL10n.Library.未解析)
      ).font(.callout)
    }
    Divider()
    Text(
      [msg.filename, msg.location.member, msg.location.pointer].compactMap { $0 }.joined(
        separator: "  /  ")
    ).font(.caption).textSelection(.enabled)
    Button(AtlasL10n.Library.定位聊天记录中的这条消息) {
      let store = self.store
      Task {
        do {
          original = try await Task.detached { try store.chatOriginal(versionID: msg.id) }.value
        } catch { issue = error.localizedDescription }
      }
    }.buttonStyle(PaperButton(compact: true))
    if let original {
      Text(original).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
    }
  }
  private func partName(_ kind: String) -> String {
    switch kind {
    case "attachment", "file": AtlasL10n.Library.attachment
    case "image", "image_asset_pointer": AtlasL10n.Library.image
    case "audio", "audio_asset_pointer": AtlasL10n.Library.audio
    case "video", "video_container_asset_pointer": AtlasL10n.Library.video
    default: AtlasL10n.Library.otherPart
    }
  }

  static func roleName(_ role: String) -> String {
    ["user": AtlasL10n.Library.用户, "assistant": AtlasL10n.Library.助手, "system": AtlasL10n.Library.系统, "developer": AtlasL10n.Library.开发者, "tool": AtlasL10n.Library.工具][role]
      ?? AtlasL10n.Library.身份未知
  }
  private func inspect(
    saved: SavedChatArchive? = nil, parse: @escaping @Sendable () throws -> ChatImportPreview
  ) {
    busy = true
    issue = nil
    status = AtlasL10n.Library.正在本地解析
    Task {
      defer { busy = false }
      do {
        let store = self.store
        let (value, counts) = try await Task.detached {
          let p = try parse()
          return (p, try store.chatImportChanges(p))
        }.value
        let keys =
          saved.map { Set($0.selection) }
          ?? (value.conversations.count == 1 ? Set(value.conversations.map(\.id)) : [])
        preview = value
        changes = counts
        chosen = keys
        if let saved {
          sources = try await Task.detached {
            try store.chatSources(archiveID: saved.id, selected: keys)
          }.value
        }
        status = saved == nil ? AtlasL10n.Library.请选择要保存的会话 : AtlasL10n.Library.已重新打开聊天记录
      } catch {
        issue = error.localizedDescription
        status = ""
      }
    }
  }
  private func save(_ p: ChatImportPreview, organize: Bool) {
    let store = self.store
    let scope = chosen
    busy = true
    issue = nil
    status = AtlasL10n.Library.正在保存原件与所选会话
    let running = Task.detached {
      try store.saveChatImport(p, selected: scope, cancelled: { Task.isCancelled })
    }
    saveTask = running
    Task {
      defer {
        busy = false
        saveTask = nil
      }
      do {
        let report = try await running.value
        let complete = Set(report.completed)
        let data = try await Task.detached {
          (
            try store.chatSources(archiveID: report.archiveID, selected: complete),
            try store.chatImportChanges(p)
          )
        }.value
        sources = data.0
        changes = data.1
        refreshArchives()
        status =
          AtlasL10n.Library.聊天记录已保存("\(complete.count)", "\(report.pending.count)", "\(report.changes.new)", "\(report.changes.changed)", "\(report.changes.unchanged)")
        let failures = report.diagnostics.filter { !p.diagnostics.contains($0) }
        if !failures.isEmpty { issue = failures.joined(separator: "\n") }
        if organize && report.pending.isEmpty && !sources.isEmpty {
          let ids = Set(report.changedVersionIDs)
          let eligible = ids.isEmpty ? sources : sources.filter { ids.contains($0.id) }
          if let onOrganize { onOrganize(eligible) } else { composeSources = eligible }
        }
      } catch {
        issue = error.localizedDescription
        status = ""
      }
    }
  }
  private func stateName(_ status: String) -> String {
    ["reviewable": AtlasL10n.Library.待确认, "applied": AtlasL10n.Library.已应用, "cancelled": AtlasL10n.Library.已放弃, "rolled_back": AtlasL10n.Library.已撤回][status]
      ?? AtlasL10n.Feedback.unknownStatus
  }
  @ViewBuilder private func projectionPane(_ p: ChatProjectionPlan) -> some View {
    Button(AtlasL10n.Library.返回聊天记录) {
      proposal = nil
      issue = nil
      refreshArchives()
    }.buttonStyle(AtlasChipButtonStyle())
    Text(AtlasL10n.Library.importStatus(stateName(p.status))).font(.system(.title2, design: .serif))
    ForEach(p.changes) { c in
      VStack(alignment: .leading, spacing: 6) {
        Text(c.item.kind.label + " · " + c.item.title).font(.headline)
        Text(p.status == "reviewable" ? AtlasL10n.Library.图谱中暂无此内容 : AtlasL10n.Library.对应图谱条目).font(.caption)
          .foregroundStyle(AtlasPalette.umber)
        Text(c.item.body).textSelection(.enabled)
        ForEach(Array(c.item.sources.enumerated()), id: \.offset) { index, e in
          Button(AtlasL10n.Library.回到原消息(String(index + 1), String(e.exact.prefix(28)))) {
            openOrigin(e)
          }.buttonStyle(PaperButton(compact: true))
        }
        if p.status == "applied", onQuestion != nil {
          Button(AtlasL10n.Library.从这项内容继续问) {
            do {
              let ref = try store.chatProjectionReference(nodeID: c.nodeID)
              dismiss()
              onQuestion?(ref)
            } catch { issue = error.localizedDescription }
          }.buttonStyle(PaperButton(compact: true))
        }
      }.padding(12).modifier(PaperSurface())
    }
    if p.status == "reviewable" {
      HStack {
        Button(AtlasL10n.Library.应用到本图谱) {
          do {
            proposal = try store.applyChatProjection(p.id)
            refreshArchives()
          } catch { issue = error.localizedDescription }
        }.buttonStyle(PaperButton(primary: true))
        Button(AtlasL10n.Library.放弃建议) {
          do {
            try store.discardChatProjection(p.id)
            refreshArchives()
            proposal = plans.first { $0.id == p.id }
          } catch { issue = error.localizedDescription }
        }.buttonStyle(AtlasChipButtonStyle())
      }
    } else if p.status == "applied" {
      Button(AtlasL10n.Library.检查并撤回本次转换) {
        do {
          try store.undoChatProjection(p.id)
          refreshArchives()
          proposal = plans.first { $0.id == p.id }
        } catch { issue = error.localizedDescription }
      }.buttonStyle(PaperButton())
    }
  }
  private func refreshArchives() {
    do {
      archives = try store.chatArchives()
      plans = try store.chatProjectionPlans()
    } catch { issue = error.localizedDescription }
  }
  private func reset() {
    preview = nil
    selectedSource = nil
    original = nil
    sources = []
    issue = nil
    status = ""
    refreshArchives()
  }
}
