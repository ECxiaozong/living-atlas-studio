import AtlasCore
import SwiftUI

struct AtlasSearchPanel: View {
  let store: AtlasStore
  let profile: ProviderProfile?
  let onOpen: (AtlasSearchSource) -> Void
  let onAsk: (String) -> Void
  var allowsRelationQuestion = false
  var initialQuery = ""
  @EnvironmentObject private var s: Session
  @Environment(\.dismiss) private var dismiss
  @ViewState private var query = ""
  @ViewState private var kind: AtlasSearchKind?
  @ViewState private var history = false
  @ViewState private var trash = false
  @ViewState private var sendCandidates = false
  @ViewState private var items: [AtlasSearchHit] = []
  @ViewState private var local: [AtlasSearchHit] = []
  @ViewState private var resultQuery = ""
  @ViewState private var resultScope = AtlasSearchScope()
  @ViewState private var selected: String?
  @ViewState private var status = ""
  @ViewState private var busy = false
  @ViewState private var work: Task<Void, Never>?
  @ViewState private var index: AtlasSearchIndex?
  @ViewState private var source: AtlasSearchSource?
  @ViewState private var recallTarget: SearchHitRecallTarget?
  @FocusState private var focused: Bool

  var scope: AtlasSearchScope {
    var value = AtlasSearchScope()
    if let kind { value.kinds = [kind] }
    value.includeHistory = history
    value.includeTrash = trash
    return value
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        AtlasCompassEmblem(size: 36, icon: "magnifyingglass")
        Text(AtlasL10n.Organize.搜索图谱)
          .font(.system(size: 21, weight: .semibold, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
        if !items.isEmpty {
          Text(items.count.formatted())
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(AtlasPalette.umber)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7) }
        }
        Spacer()
        Button(AtlasL10n.Organize.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
      }
      PaperRule()
      // Archival recessed search bar
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(AtlasPalette.umber)
        TextField(AtlasL10n.Organize.搜索文字, text: $query)
          .textFieldStyle(.plain)
          .font(AtlasTypeface.reading.font(14))
          .focused($focused)
          .accessibilityIdentifier("atlas.search.query").accessibilityLabel(AtlasL10n.Organize.搜索文字)
          .onSubmit {
            if currentHit != nil { openSelected() }
            else { run(semantic: false) }
          }
        if busy { ProgressView().controlSize(.small) }
        Button(AtlasL10n.Organize.用模型查找) { run(semantic: true) }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(
            profile == nil || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(AtlasPalette.paperInset.opacity(0.84), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .strokeBorder(
            focused ? AtlasPalette.gold.opacity(0.75) : AtlasPalette.line.opacity(0.55),
            lineWidth: focused ? 1.2 : 0.85
          )
      }

      // Archival filter chips strip (eliminates bare macOS blue Picker & gray Toggle boxes)
      HStack(spacing: 8) {
        Menu {
          Button(AtlasL10n.Organize.全部来源) { kind = nil }
          Divider()
          ForEach(AtlasSearchKind.allCases, id: \.self) { k in
            Button(k.label) { kind = k }
          }
        } label: {
          AtlasMenuPillLabel(title: AtlasL10n.Organize.searchScope(kind?.label ?? AtlasL10n.Organize.全部来源), compact: true)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(AtlasMenuButtonStyle(compact: true))
        .fixedSize()
        .accessibilityLabel(AtlasL10n.Organize.范围2)

        Button { history.toggle() } label: {
          HStack(spacing: 5) {
            Image(systemName: history ? "checkmark.circle.fill" : "circle")
              .font(.system(size: 11))
              .foregroundStyle(history ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.6))
            Text(AtlasL10n.Organize.含历史版本)
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: history))
        .accessibilityLabel(AtlasL10n.Organize.含历史版本)
        .accessibilityValue(history ? AtlasL10n.Organize.已开启 : AtlasL10n.Organize.已关闭)

        Button { trash.toggle() } label: {
          HStack(spacing: 5) {
            Image(systemName: trash ? "checkmark.circle.fill" : "circle")
              .font(.system(size: 11))
              .foregroundStyle(trash ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.6))
            Text(AtlasL10n.Organize.含回收内容)
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: trash))
        .accessibilityLabel(AtlasL10n.Organize.含回收内容)
        .accessibilityValue(trash ? AtlasL10n.Organize.已开启 : AtlasL10n.Organize.已关闭)

        Spacer()
        Menu {
          Button(AtlasL10n.Organize.重建本地索引) { rebuild() }
          Button(AtlasL10n.Organize.恢复已排除的内容) {
            do {
              try store.excludeSearchObject(nil)
              run(semantic: false)
            } catch { status = error.localizedDescription }
          }
        } label: {
          Image(systemName: "ellipsis.circle").foregroundStyle(AtlasPalette.umber)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasChipButtonStyle()).fixedSize()
      }.font(.system(size: 12.5))
      if let profile {
        Text(AtlasL10n.Organize.使用模型查找时(profile.serviceLabel))
          .font(.caption).foregroundStyle(AtlasPalette.umber)
        Button { sendCandidates.toggle() } label: {
          HStack(spacing: 6) {
            Image(systemName: sendCandidates ? "checkmark.square.fill" : "square")
              .font(.system(size: 12))
              .foregroundStyle(sendCandidates ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.65))
            Text(AtlasL10n.Organize.允许读取匹配标题和片段(profile.serviceLabel))
              .font(.system(size: 12))
              .foregroundStyle(AtlasPalette.umber)
          }
        }
        .buttonStyle(.plain)
        .accessibilityValue(sendCandidates ? AtlasL10n.Organize.已开启 : AtlasL10n.Organize.已关闭)
      } else {
        Text(AtlasL10n.Organize.输入即可在本机搜索)
          .font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
      }
      HSplitView {
        results
        .frame(minWidth: 270)
        VStack(alignment: .leading, spacing: 8) {
          if let source, source.hit == currentHit {
            Text(source.hit.title).font(AtlasTypeface.reading.font(16).weight(.medium))
            HStack(spacing: 8) {
              Text(AtlasL10n.Organize.版本3(String(source.hit.ordinal), source.hit.kind.label))
                .font(.system(size: 11.5))
                .foregroundStyle(AtlasPalette.umber)
              if let clozeCount = RecallClozeParse.parse(source.fullText)?.clozeCount, clozeCount > 0 {
                Label("{{\(clozeCount)}}", systemImage: "lock.shield")
                  .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                  .foregroundStyle(AtlasPalette.linkGold)
                  .padding(.horizontal, 7)
                  .padding(.vertical, 2)
                  .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
                  .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.38), lineWidth: 0.7) }
                  .accessibilityIdentifier("atlas.search.clozeBadge")
              }
            }
            ScrollView {
              Text(highlight(source)).foregroundStyle(AtlasPalette.ink)
                .font(AtlasTypeface.reading.font(14))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AtlasPalette.line.opacity(0.36), lineWidth: 0.7)
            }
            HStack(spacing: 8) {
              Button(AtlasL10n.Organize.打开来源, action: openSelected)
                .buttonStyle(PaperButton(compact: true))
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityIdentifier("atlas.search.open")
              if source.hit.kind != .topic {
                Button(AtlasL10n.Organize.引用此段追问, action: askSelected)
                  .buttonStyle(PaperButton(primary: true, compact: true))
                  .keyboardShortcut(.return, modifiers: .command)
                  .accessibilityIdentifier("atlas.search.ask")
              }
              if let target = recallTarget {
                Button { toggleRecallLock(target) } label: {
                  Label(
                    target.isLocked ? AtlasL10n.Lens.locked : AtlasL10n.Lens.lock,
                    systemImage: target.isLocked ? "lock.shield.fill" : "lock.shield"
                  )
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(target.isLocked ? AtlasPalette.linkGold : AtlasPalette.ink)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 5)
                  .background(
                    target.isLocked ? AtlasPalette.gold.opacity(0.16) : AtlasPalette.paper,
                    in: Capsule(style: .circular)
                  )
                  .overlay {
                    Capsule(style: .circular).strokeBorder(
                      target.isLocked ? AtlasPalette.gold.opacity(0.50) : AtlasPalette.line.opacity(0.55),
                      lineWidth: target.isLocked ? 0.9 : 0.75
                    )
                  }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("atlas.search.toggleRecallLock")
                .help("\(target.isLocked ? AtlasL10n.Lens.unlock : AtlasL10n.Lens.lock) (⌘L)")
              }
              Menu {
                Button(AtlasL10n.Organize.在此图谱的搜索中排除此内容) {
                  do {
                    try store.excludeSearchObject(source.hit.objectID)
                    run(semantic: false)
                  } catch { status = error.localizedDescription }
                }
              } label: {
                AtlasMenuPillLabel(title: AtlasL10n.Organize.管理来源, icon: "ellipsis.circle", compact: true)
              }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
            }
            if allowsRelationQuestion && source.hit.kind == .relation {
              Button(AtlasL10n.Organize.结合两端依据提问) {
                do {
                  let reference = try store.searchRelationReference(source.hit, scope: scope)
                  dismiss()
                  onAsk(reference)
                } catch { status = error.localizedDescription }
              }.buttonStyle(PaperButton(compact: true))
            }
          } else {
            VStack(spacing: 12) {
              AtlasCompassEmblem(size: 40, icon: "text.magnifyingglass")
              Text(AtlasL10n.Organize.searchGuide).font(AtlasTypeface.reading.font(14))
                .foregroundStyle(AtlasPalette.umber).multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(AtlasPalette.line.opacity(0.36), lineWidth: 0.7)
              }
          }
        }.padding(10).frame(
          minWidth: 230, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      HStack {
        Text(status).font(.caption).lineLimit(2)
        Spacer()
        Text(AtlasL10n.Organize.searchKeys)
          .font(.caption.monospacedDigit()).foregroundStyle(AtlasPalette.umber).fixedSize()
          .accessibilityIdentifier("atlas.search.hints")
        if items != local && resultQuery == query && resultScope == scope {
          Button(AtlasL10n.Organize.查看本地结果) {
            replace(local)
            status = AtlasL10n.Organize.本地词法结果
          }.buttonStyle(AtlasChipButtonStyle())
        }
      }
    }.padding(18).paperSheet()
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
    .frame(
      minWidth: 730, idealWidth: 880, minHeight: 480, idealHeight: 620
    )
    .onAppear {
      focused = true
      do {
        index = try AtlasSearchIndex(store: store)
        query = initialQuery
        sendCandidates = try profile.map(store.maySendSearchSnippets(to:)) ?? false
      } catch {
        status = error.localizedDescription
      }
    }
    // Intercept before the application menu can route ⌘O to Open Atlas.
    .background(OutlineFilterKeys { event in
      let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
      if flags == .command, event.canvasShortcut == "o" {
        openSelected()
        return true
      }
      if flags == .command, event.canvasShortcut == "l", let target = recallTarget {
        toggleRecallLock(target)
        return true
      }
      guard event.keyCode == 36 || event.keyCode == 76 else { return false }
      if flags == .command { askSelected(); return true }
      guard flags.isEmpty, currentHit != nil else { return false }
      openSelected()
      return true
    })
    .onKeyPress(.upArrow) { step(-1) }
    .onKeyPress(.downArrow) { step(1) }
    .onDisappear { work?.cancel() }
    .onChange(of: query) { _, _ in run(semantic: false, debounce: true) }
    .onChange(of: kind) { _, _ in run(semantic: false) }
    .onChange(of: history) { _, _ in run(semantic: false) }
    .onChange(of: trash) { _, _ in run(semantic: false) }
    .onChange(of: sendCandidates) { _, value in
      if let profile {
        do { try store.permitSearchSnippets(value, to: profile) } catch {
          status = error.localizedDescription
        }
      }
      run(semantic: false)
    }
    .onChange(of: selected) { _, _ in selectSource() }
  }

  private var currentHit: AtlasSearchHit? {
    guard query == resultQuery, scope == resultScope, let selected else { return nil }
    return items.first { $0.id == selected }
  }

  private func openSelected() {
    guard let hit = currentHit else { return }
    do {
      let read = try store.searchSource(hit, scope: scope)
      dismiss()
      onOpen(read)
    } catch { status = error.localizedDescription }
  }

  private func askSelected() {
    guard let hit = currentHit, hit.kind != .topic else { return }
    do {
      let id = try store.searchReference(hit, scope: scope)
      dismiss()
      onAsk(id)
    } catch { status = error.localizedDescription }
  }

  private var results: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6) {
          ForEach(items) { hit in
            let isSelected = selected == hit.id
            Button {
              selected = hit.id
            } label: {
              VStack(alignment: .leading, spacing: 3) {
                Text(hit.title)
                  .font(AtlasTypeface.reading.font(14).weight(.medium))
                  .foregroundStyle(AtlasPalette.ink)
                  .lineLimit(1)
                Text(hit.kind.label + AtlasL10n.Organize.版本2(String(hit.ordinal), hit.reason))
                  .font(.system(size: 11))
                  .foregroundStyle(AtlasPalette.umber)
                  .lineLimit(2)
                Text(hit.preview)
                  .font(AtlasTypeface.reading.font(12.5))
                  .foregroundStyle(AtlasPalette.ink.opacity(0.80))
                  .lineLimit(2)
              }
              .padding(.horizontal, 11)
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                isSelected ? AtlasPalette.blueInk.opacity(0.09) : AtlasPalette.paperInset.opacity(0.35),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(
                    isSelected ? AtlasPalette.blueInk.opacity(0.36) : AtlasPalette.line.opacity(0.26),
                    lineWidth: isSelected ? 1.0 : 0.65
                  )
              }
              .overlay(alignment: .leading) {
                if isSelected {
                  RoundedRectangle(cornerRadius: 2)
                    .fill(AtlasPalette.gold)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                }
              }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.trailing, 8)
        .padding(.vertical, 2)
      }
      .onChange(of: selected) { _, id in
        if let id { proxy.scrollTo(id) }
      }
    }
  }

  private func step(_ delta: Int) -> KeyPress.Result {
    guard !items.isEmpty else { return .ignored }
    let index = items.firstIndex { $0.id == selected } ?? -1
    selected = items[min(max(index + delta, 0), items.count - 1)].id
    return .handled
  }

  func highlight(_ source: AtlasSearchSource) -> AttributedString {
    var attributed = AttributedString(source.fullText)
    if let ns = source.range, let r = Range(ns, in: source.fullText),
      let selection = Range(r, in: attributed)
    {
      attributed[selection].backgroundColor = AtlasPalette.gold.opacity(0.20)
    }
    if let ns = source.matchRange, let r = Range(ns, in: source.fullText),
      let selection = Range(r, in: attributed)
    {
      attributed[selection].backgroundColor = AtlasPalette.brass.opacity(0.40)
    }
    return attributed
  }
  private func toggleRecallLock(_ target: SearchHitRecallTarget) {
    do {
      if target.isLocked {
        try store.unlockRecallCard(id: target.recallID)
        recallTarget = SearchHitRecallTarget(canvasID: target.canvasID, placementID: target.placementID, isLocked: false)
        status = AtlasL10n.Lens.unlock
      } else {
        _ = try store.lockCardForRecall(canvasID: target.canvasID, placementID: target.placementID)
        recallTarget = SearchHitRecallTarget(canvasID: target.canvasID, placementID: target.placementID, isLocked: true)
        status = AtlasL10n.Lens.locked
      }
    } catch {
      status = error.localizedDescription
    }
  }

  func selectSource() {
    guard let hit = items.first(where: { $0.id == selected }) else {
      source = nil
      recallTarget = nil
      return
    }
    do {
      source = try store.searchSource(hit, scope: scope)
      recallTarget = try? store.recallTarget(for: hit)
    } catch {
      source = nil
      recallTarget = nil
      status = error.localizedDescription
    }
  }
  func replace(_ hits: [AtlasSearchHit]) {
    items = hits
    if !hits.contains(where: { $0.id == selected }) { selected = hits.first?.id }
    selectSource()
  }
  func rebuild() {
    guard let index else { return }
    work?.cancel()
    work = Task { @MainActor in
      do {
        _ = try await Task.detached { try index.rebuild() }.value
        run(semantic: false)
      } catch { status = error.localizedDescription }
    }
  }
  func run(semantic: Bool, debounce: Bool = false) {
    work?.cancel()
    guard let index else { return }
    let q = query
    let sc = scope
    if q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      local = []
      replace([])
      status = ""
      busy = false
      return
    }
    busy = true
    work = Task { @MainActor in
      defer { if !Task.isCancelled { busy = false } }
      do {
        if debounce { try await Task.sleep(nanoseconds: 160_000_000) }
        let scan = Task.detached(priority: .userInitiated) { try index.matches(q, scope: sc) }
        let initial = try await withTaskCancellationHandler {
          try await scan.value
        } onCancel: {
          scan.cancel()
        }
        try Task.checkCancellation()
        resultQuery = q
        resultScope = sc
        local = initial
        replace(initial)
        status = initial.isEmpty ? AtlasL10n.Organize.当前范围没有匹配结果 : AtlasL10n.Organize.本地匹配项(String(initial.count))
        guard semantic, let profile else { return }
        status = AtlasL10n.Organize.已显示本地匹配
        while s.active.count >= 2 { try await Task.sleep(nanoseconds: 200_000_000) }
        try Task.checkCancellation()
        let reservation = "search-" + UUID().uuidString
        s.active.insert(reservation)
        defer { s.active.remove(reservation) }
        let key = try Credentials.read(profile)
        try Task.checkCancellation()
        status = AtlasL10n.Organize.正在扩展描述
        let result = try await index.refine(
          q, scope: sc, local: initial,
          maySendSnippets: {
            !Task.isCancelled && (try? store.maySendSearchSnippets(to: profile)) == true
          }
        ) { prompt, budget in
          try await send(profile, prompt: prompt, budget: budget, key: key)
        }
        try Task.checkCancellation()
        local = initial.filter { (try? store.searchSource($0, scope: sc)) != nil }
        var visible = result.results
        if let current = selected,
          let pinned = result.candidates.first(where: { $0.id == current }),
          !visible.contains(where: { $0.id == current })
        {
          visible.append(pinned)
        }
        replace(visible)
        status = result.status
      } catch { if !Task.isCancelled { status = error.localizedDescription } }
    }
  }
  @MainActor func send(_ profile: ProviderProfile, prompt: String, budget: Int, key: String?)
    async throws
    -> String
  {
    try Task.checkCancellation()
    if budget > 512, try !store.maySendSearchSnippets(to: profile) {
      throw AtlasStoreError.invalid(AtlasL10n.Organize.候选发送权限已关闭)
    }
    let packet = try profile.prepare(question: prompt, materials: [], maxOutputTokens: budget)
    var output = ""
    try await profile.stream(prepared: packet, key: key) { delta in
      try Task.checkCancellation()
      guard output.utf8.count + delta.utf8.count <= 65536 else {
        throw AtlasStoreError.invalid(AtlasL10n.Organize.模型结果过长)
      }
      output += delta
    }
    return output
  }
}
