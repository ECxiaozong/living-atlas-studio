import AtlasCore
import SwiftUI

struct OrganizationDesk: View {
  let store: AtlasStore
  var onQuestion: ((String, OrganizationObject?) -> Void)? = nil
  var onConnectModel: (() -> Void)? = nil
  var generate: ((OrganizationScope) async throws -> [OrganizationEdit])? = nil
  var initialPlanID: String? = nil
  var modelProposal: ((OrganizationScope) async throws -> OrganizationModelEnvelope)? = nil
  var interpretRange: ((String) async throws -> String)?
  var showOnCanvas: ((Set<String>) -> Void)?
  var previewOnCanvas: ((OrganizationPlan, Set<String>) -> Void)? = nil
  var validateLayout: ((OrganizationScope) throws -> Void)?
  var initialPlacements = Set<String>()
  var initialRegions = Set<String>()
  var displayedRuns: [String: String] = [:]

  static func workspace(_ session: Session, store: AtlasStore, placements: Set<String> = [],
                        regions: Set<String> = [], displayedRuns: [String: String] = [:], initialPlanID: String? = nil,
                        validateLayout: ((OrganizationScope) throws -> Void)? = nil, showOnCanvas: ((Set<String>) -> Void)? = nil,
                        previewOnCanvas: ((OrganizationPlan, Set<String>) -> Void)? = nil,
                        onQuestion: @escaping (String, OrganizationObject?) -> Void) -> Self {
    let model: ((OrganizationScope) async throws -> OrganizationModelEnvelope)? = session.profile == nil
      ? nil : { scope in
        guard session.store === store else { throw AtlasStoreError.invalid(AtlasL10n.Organize.图谱已切换) }
        return try await session.organize(scope)
      }
    return Self(store: store, onQuestion: onQuestion, onConnectModel: { session.openSettings(.models) },
                initialPlanID: initialPlanID, modelProposal: model,
                interpretRange: session.describeOrganizationRange, showOnCanvas: showOnCanvas, previewOnCanvas: previewOnCanvas,
                validateLayout: validateLayout, initialPlacements: placements, initialRegions: regions, displayedRuns: displayedRuns)
  }
  @Environment(\.dismiss) private var dismiss
  @ViewState private var choices: [AtlasStore.OrganizationChoice] = []
  @ViewState private var regions: [OrganizationRegion] = []
  @ViewState private var regionPaths: [String: String] = [:]
  @ViewState private var history: [OrganizationPlan] = []
  @ViewState private var selected = Set<String>()
  @ViewState private var readOnly = Set<String>()
  @ViewState private var areas = Set<String>()
  @ViewState private var onlySelected = false
  @ViewState private var describing = false
  @ViewState private var descriptionText = ""
  @ViewState private var rangeStatus = ""
  @ViewState private var matching: Task<Void, Never>?

  enum Intent: CaseIterable {
    case layout, group, deep

    var actions: Set<OrganizationAction> {
      switch self {
      case .layout: [.move]
      case .group: [.move, .relate, .addEntrance]
      case .deep: [.move, .rewrite, .addEntrance, .relate]
      }
    }

    var title: String {
      switch self {
      case .layout: AtlasL10n.Organize.layoutIntent
      case .group: AtlasL10n.Organize.groupIntent
      case .deep: AtlasL10n.Organize.deepIntent
      }
    }
  }

  static func placementLabels(_ choices: [AtlasStore.OrganizationChoice]) -> [String: String] {
    let groups = Dictionary(grouping: choices) { $0.title.isEmpty ? AtlasL10n.Organize.无标题 : $0.title }
    var labels = [String: String]()
    for (title, group) in groups {
      for choice in group {
        labels[choice.id] = group.count > 1 ? title + " · " + choice.id.suffix(6) : title
      }
    }
    return labels
  }

  @ViewState private var allowed = Intent.deep.actions
  @ViewState private var scope: OrganizationScope?
  @ViewState private var plan: OrganizationPlan?
  @ViewState private var edits: [OrganizationEdit] = []
  @ViewState private var picked = Set<String>()
  @ViewState private var focused: String?
  @ViewState private var after = true
  @ViewState private var savedCamera = false
  @ViewState private var issues: [OrganizationConflict] = []
  @ViewState private var remaining = Set<String>()
  @ViewState private var task: Task<Void, Never>?
  @ViewState private var originals: [ChatArchiveExcerpt] = []
  @ViewState private var rawOrigin: ChatArchiveExcerpt?
  @ViewState private var grant: OrganizationGrant?
  @ViewState private var feedback = ""
  @ViewState private var reason = ""
  @ViewState private var bodyCorrection = ""
  @ViewState private var editMode = false

  private var localLayout: Bool {
    if let plan { return plan.scope.presentationSizes != nil }
    return initialPlanID != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        if !localLayout {
          TaskCompanion(pose: task != nil || matching != nil ? .working :
            (plan?.status == "reviewable" && plan?.assessment != nil && plan?.edits.isEmpty == false ? .discovery : .calm))
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(localLayout ? AtlasL10n.Organize.排开卡片 : AtlasL10n.Organize.整理图谱)
            .font(.system(size: 21, weight: .semibold, design: .serif))
            .foregroundStyle(AtlasPalette.ink)
          Text(plan.map { state($0.status) } ?? (scope == nil ? AtlasL10n.Organize.选择范围 : AtlasL10n.Organize.拟定修改))
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        if task != nil {
          Button(AtlasL10n.Organize.取消分析) {
            task?.cancel()
            task = nil
            feedback = AtlasL10n.Organize.分析已取消
          }
          .buttonStyle(PaperButton(compact: true))
        }
        Button(AtlasL10n.Organize.关闭) {
          task?.cancel()
          dismiss()
        }
        .buttonStyle(PaperButton(compact: true))
      }
      PaperRule()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let plan {
            if localLayout { layoutReview(plan) } else { review(plan) }
          } else if let scope {
            Button(AtlasL10n.Organize.返回选区) {
              self.scope = nil
              task?.cancel()
              task = nil
              edits = []
            }
            .buttonStyle(AtlasChipButtonStyle(emphasized: true))
            OrganizationComposer(scope: scope, edits: $edits)
            Button(AtlasL10n.Organize.查看整理对照) {
              attempt {
                let p = try store.previewOrganization(scope, edits: edits, title: AtlasL10n.Organize.手动整理)
                try open(p)
              }
            }.buttonStyle(PaperButton(primary: true)).disabled(edits.isEmpty)
          } else {
            choose
          }
          if !feedback.isEmpty {
            Text(feedback).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
      }
    }.padding(18).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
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
      minWidth: 500, idealWidth: localLayout ? 700 : 960, minHeight: 460, idealHeight: localLayout ? 550 : 760
    )
    .frame(maxWidth: plan?.scope.presentationSizes != nil ? 720 : nil,
           maxHeight: plan?.scope.presentationSizes != nil ? 550 : nil)
    .task {
      refresh()
      selected = initialPlacements.intersection(choices.map(\.id))
      areas = initialRegions.intersection(regions.map(\.id))
      if !initialPlacements.isEmpty || !initialRegions.isEmpty {
        allowed = Intent.layout.actions
        onlySelected = !selected.isEmpty
      } else if !choices.isEmpty {
        selected = Set(choices.prefix(OrganizationScope.maxPlacements).map(\.id))
      }
      if let initialPlanID, let p = history.first(where: { $0.id == initialPlanID }) {
        attempt { try open(p) }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for:.atlasAgentCommitted)) { note in
      guard note.object as? AtlasStore === store else{return}
      refresh()
      if let id=plan?.id,let updated=history.first(where:{$0.id==id}){
        plan=updated
        issues=(try? store.organizationConflicts(id)) ?? []
      }
    }
    .onDisappear { task?.cancel(); matching?.cancel() }
    .sheet(isPresented: Binding(get: { rawOrigin != nil }, set: { if !$0 { rawOrigin = nil } })) {
      if let rawOrigin {
        ChatArchiveImportView(store: store, sourceExcerpt: rawOrigin, onQuestion: onQuestion.map { ask in { ask($0, nil) } })
      }
    }
  }
  private func state(_ raw: String) -> String {
    [
      "reviewable": AtlasL10n.Organize.待决定, "applied": AtlasL10n.Organize.已应用, "rolled_back": AtlasL10n.Organize.已撤回, "stale": AtlasL10n.Organize.已过时,
      "cancelled": AtlasL10n.Organize.已放弃, "applying": AtlasL10n.Organize.应用中, "failed": AtlasL10n.Organize.分析失败,
    ][raw] ?? AtlasL10n.Feedback.unknownStatus
  }
  private func attempt(_ action: () throws -> Void) {
    do {
      feedback = ""
      try action()
    } catch {
      feedback = error.localizedDescription
      refresh()
      if let current = plan, let newer = history.first(where: { $0.id == current.id }) {
        plan = newer
        issues = (try? store.organizationConflicts(current.id)) ?? []
      }
    }
  }
  private func refresh() {
    do {
      history = try store.organizationPlans()
      grant = try store.organizationGrant()
      choices = try store.organizationChoices(displayedRuns: displayedRuns)
      regions = try store.organizationRegions()
      let tree = CanvasRegionTree(try store.canvasRegions())
      regionPaths = Dictionary(uniqueKeysWithValues: tree.regions.keys.map { id in
        (id, tree.path(to: id) { $0.title })
      })
    } catch { feedback = error.localizedDescription }
  }
  private func showCommitted(_ plan: OrganizationPlan) throws {
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    try open(plan)
  }
  private func open(_ p: OrganizationPlan) throws {
    cancelRange()
    originals = []
    plan = p
    scope = nil
    editMode = false
    issues = try store.organizationConflicts(p.id)
    remaining = Set(try store.remainingOrganizationEdits(p.id).map(\.id))
    picked = remaining
    focused = p.edits.first?.id
    after = !["rolled_back", "cancelled"].contains(p.status)
    history = try store.organizationPlans()
  }
  private func member<T: Hashable>(_ set: Binding<Set<T>>, _ id: T) -> Binding<Bool> {
    Binding(
      get: { set.wrappedValue.contains(id) },
      set: { on in if on { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) } })
  }
  private func captureScope() throws -> OrganizationScope {
    try store.organizationScope(placements: selected, regions: areas, allowed: Array(allowed),
                                displayedRuns: displayedRuns, readOnlyPlacements: readOnly.intersection(selected))
  }
  private var exceedsLimit: Bool {
    selected.count > OrganizationScope.maxPlacements || areas.count > OrganizationScope.maxRegions
  }
  private func useRange(_ ids: Set<String>) {
    guard !ids.isEmpty else {
      rangeStatus = AtlasL10n.Organize.没有匹配的卡片
      return
    }
    let materials = Set(choices.lazy.filter { ids.contains($0.id) }.map(\.targetID)).count
    selected = ids
    areas = []
    allowed = Intent.layout.actions
    onlySelected = true
    rangeStatus = AtlasL10n.Organize.已匹配张卡片(String(ids.count), String(materials))
  }
  private func matchDescription() {
    let text = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.utf8.count <= 1800 else {
      rangeStatus = AtlasL10n.Organize.请输入较短的范围描述
      return
    }
    if let ids = OrganizationRangeDescription.literal(text, choices: choices, paths: regionPaths) {
      useRange(ids)
      return
    }
    guard let interpretRange else {
      rangeStatus = AtlasL10n.Organize.可输入完整标题或分组名
      return
    }
    rangeStatus = AtlasL10n.Organize.正在解析描述
    matching = Task { @MainActor in
      do {
        let result = try await interpretRange(text)
        try Task.checkCancellation()
        let ids = try await OrganizationRangeDescription.resolve(result, description: text, choices: choices, paths: regionPaths, store: store)
        try Task.checkCancellation()
        useRange(ids)
      } catch {
        guard !Task.isCancelled else { return }
        rangeStatus = error.localizedDescription
      }
      matching = nil
    }
  }
  private func cancelRange() {
    matching?.cancel()
    matching = nil
    rangeStatus = ""
  }
  @ViewBuilder private var rangeControls: some View {
    HStack(spacing: 8) {
      Button(describing ? AtlasL10n.Organize.收起范围描述 : AtlasL10n.Organize.按描述选择) {
        cancelRange()
        describing.toggle()
      }
      .buttonStyle(PaperButton(compact: true))
      Button(AtlasL10n.Organize.选择整个图谱) {
        cancelRange()
        useRange(Set(choices.map(\.id)))
      }
      .buttonStyle(PaperButton(compact: true))
      .disabled(choices.isEmpty)
      if let showOnCanvas {
        Button(AtlasL10n.Organize.在画布标出所选卡片) { showOnCanvas(selected) }
          .buttonStyle(AtlasChipButtonStyle(emphasized: !selected.isEmpty))
          .disabled(selected.isEmpty || exceedsLimit || matching != nil)
      }
    }.disabled(task != nil)
    if describing {
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Organize.例如, text: $descriptionText,
          icon: "magnifyingglass", accessibilityLabel: AtlasL10n.Organize.整理范围描述)
          .onSubmit { if matching == nil { matchDescription() } }
          .onChange(of: descriptionText) { _, _ in cancelRange() }
        Button(AtlasL10n.Organize.匹配并勾选) { matchDescription() }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || matching != nil)
        if matching != nil {
          Button(AtlasL10n.Organize.取消匹配) { cancelRange() }
            .buttonStyle(AtlasChipButtonStyle())
        }
      }.disabled(task != nil)
      Text(AtlasL10n.Organize.输入卡片或分组名可在本机定位)
        .font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
    }
    if !rangeStatus.isEmpty { Text(rangeStatus).font(.callout).foregroundStyle(AtlasPalette.umber) }
  }
  @ViewBuilder private var choose: some View {
    rangeControls
    rangePicker.disabled(matching != nil)
    if !history.isEmpty {
      PaperRule()
      Text(AtlasL10n.Organize.整理记录).font(AtlasTypeface.reading.font(15.5).weight(.medium))
      VStack(alignment: .leading, spacing: 6) {
        ForEach(history) { p in
          Button {
            attempt { try open(p) }
          } label: {
            HStack(spacing: 8) {
              Text(p.summary)
                .font(AtlasTypeface.reading.font(13.5))
                .foregroundStyle(AtlasPalette.ink)
                .lineLimit(1)
              Spacer()
              Text(state(p.status))
                .font(.system(size: 11))
                .foregroundStyle(AtlasPalette.umber)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(AtlasPalette.paperInset.opacity(0.75), in: Capsule(style: .circular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(AtlasPalette.paperInset.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(p.summary + " · " + state(p.status))
        }
      }
    }
  }
  @ViewBuilder private var rangePicker: some View {
    Text(AtlasL10n.Organize.可读取的材料(String(selected.count))).font(AtlasTypeface.reading.font(15.5).weight(.medium))
    if exceedsLimit {
      Text(AtlasL10n.Organize.selectionLimit(OrganizationScope.maxPlacements, OrganizationScope.maxRegions))
        .foregroundStyle(AtlasPalette.umber)
    }
    if choices.isEmpty { Text(AtlasL10n.Organize.图谱里还没有材料).foregroundStyle(AtlasPalette.umber) }
    if !choices.isEmpty { Toggle(AtlasL10n.Organize.只看已选卡片, isOn: $onlySelected).toggleStyle(AtlasCheckRow()).font(.system(size: 12.5)) }
    let labels = Self.placementLabels(choices)
    LazyVStack(alignment: .leading) {
      ForEach(onlySelected ? choices.filter { selected.contains($0.id) } : choices) { o in
        let label = labels[o.id] ?? o.title
        let path = o.regionID.flatMap { regionPaths[$0] } ?? AtlasL10n.Organize.未分组
        let detail = [path, o.versionOrdinal.map { AtlasL10n.Organize.版本(String($0)) }].compactMap { $0 }.joined(separator: " · ")
        HStack {
          Toggle(isOn: member($selected, o.id)) {
          HStack { Text(label).font(AtlasTypeface.reading.font(13)); Text(detail).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber) }
        }.toggleStyle(AtlasCheckRow()).accessibilityLabel(label).accessibilityHint(detail).accessibilityIdentifier("organization.placement." + o.id)
          if selected.contains(o.id) {
            Spacer()
            Toggle(AtlasL10n.Organize.仅作参考, isOn: member($readOnly, o.id)).toggleStyle(AtlasCheckRow()).font(.system(size: 12))
              .accessibilityLabel(label + AtlasL10n.Organize.仅作参考)
          }
        }
      }
    }
    if !regions.isEmpty {
      Text(AtlasL10n.Organize.可选分组).font(AtlasTypeface.reading.font(15.5).weight(.medium))
      ForEach(regions) { r in Toggle(regionPaths[r.id] ?? r.title, isOn: member($areas, r.id)).toggleStyle(AtlasCheckRow()).font(AtlasTypeface.reading.font(13)) }
    }
    HStack(spacing: 8) {
      ForEach(Intent.allCases, id: \.self) { intent in
        let active = allowed == intent.actions
        Button(intent.title) { allowed = intent.actions }
          .buttonStyle(AtlasChipButtonStyle(emphasized: active, horizontalPadding: 12))
          .background(AtlasPalette.paperInset.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
          .overlay {
            RoundedRectangle(cornerRadius: 6)
              .strokeBorder(active ? AtlasPalette.blueInk.opacity(0.45) : AtlasPalette.line.opacity(0.35))
          }
          .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
    if modelProposal != nil {
      Text(AtlasL10n.Organize.分析时会把所选材料发给当前模型).font(.caption)
    }
    if modelProposal != nil, choices.contains(where: { selected.contains($0.id) && $0.materialKind == "pdf" }) {
      Text(AtlasL10n.Organize.PDF按页发送所选版本中可提取的文字).font(.caption).foregroundStyle(.secondary)
    }
    if generate != nil || modelProposal != nil {
      Button(AtlasL10n.Organize.分析所选材料) { analyze() }
        .buttonStyle(PaperButton(primary: true)).disabled(cannotPropose)
    } else {
      Button(AtlasL10n.Organize.connectModel) {
        dismiss()
        onConnectModel?()
      }.buttonStyle(PaperButton(primary: true)).disabled(onConnectModel == nil)
    }
    AtlasDisclosureCard(title: AtlasL10n.Organize.advanced, icon: "slider.horizontal.3") {
      advancedOptions
    }
  }

  private var cannotPropose: Bool {
    selected.isEmpty || exceedsLimit || allowed.isEmpty || task != nil
  }

  @ViewBuilder private var advancedOptions: some View {
    Text(AtlasL10n.Organize.可提出的修改).font(AtlasTypeface.reading.font(15.5).weight(.medium))
    Text(AtlasL10n.Organize.移动或移出画布只影响所选卡片).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)], alignment: .leading
    ) {
      ForEach(OrganizationAction.allCases, id: \.self) { a in
        Toggle(a.label, isOn: member($allowed, a)).toggleStyle(AtlasCheckRow())
      }
    }
    Button(AtlasL10n.Organize.手动拟案) {
      attempt {
        scope = try captureScope()
        edits = []
      }
    }.buttonStyle(PaperButton(compact: true)).disabled(cannotPropose)
    AtlasDisclosureCard(title: AtlasL10n.Organize.自动应用授权) {
      VStack(alignment: .leading, spacing: 6) {
        if let grant {
          Text(
            AtlasL10n.Organize.已授权张卡片(String(grant.placements.count))
              + grant.actions.map(\.label).joined(separator: "、"))
          Button(AtlasL10n.Organize.撤销自动应用授权) {
            attempt {
              try store.setOrganizationGrant(nil)
              refresh()
            }
          }.buttonStyle(PaperButton(compact: true))
        } else {
          Text(AtlasL10n.Organize.当前逐批评审).foregroundStyle(.secondary)
        }
        let actions = OrganizationAction.allCases.filter { allowed.contains($0) && $0 != .removeEntrance }
        if !selected.isEmpty && !actions.isEmpty {
          Text(AtlasL10n.Organize.已选张卡片(String(selected.count)) + actions.map(\.label).joined(separator: "、"))
          Text(AtlasL10n.Organize.移出画布前仍需确认).font(.caption)
        }
        Button(AtlasL10n.Organize.允许自动应用) {
          attempt {
            let captured = try captureScope()
            try store.setOrganizationGrant(
              captured, actions: allowed.subtracting([.removeEntrance]))
            refresh()
          }
        }.buttonStyle(PaperButton(compact: true))
          .disabled(selected.isEmpty || exceedsLimit || allowed.subtracting([.removeEntrance]).isEmpty)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  private func retainedEdits(in plan: OrganizationPlan, for conflicts: Set<String>) -> Set<String> {
    var retained = conflicts
    var previous: Set<String>
    repeat {
      previous = retained
      for edit in plan.edits where retained.contains(edit.id) { retained.formUnion(edit.requires) }
    } while retained != previous
    return retained
  }

  private func analyze() {
    attempt {
      let selection = try captureScope()
      feedback = AtlasL10n.Organize.正在读取张所选卡片(String(selection.objects.count))
      task = Task { @MainActor in
        do {
          let captured = try await store.organizationScopeWithPDFText(selection)
          try Task.checkCancellation()
          feedback = AtlasL10n.Organize.已读取所选版本
          let proposed: [OrganizationEdit]
          let assessment: OrganizationAssessment?
          let title: String
          if let modelProposal {
            let envelope = try await modelProposal(captured)
            title = envelope.summary
            assessment = envelope.assessment
            proposed = envelope.edits
          } else if let generate {
            proposed = try await generate(captured)
            title = AtlasL10n.Organize.模型整理
            assessment = nil
          } else {
            throw AtlasStoreError.invalid(AtlasL10n.Organize.模型整理服务未配置)
          }
          try Task.checkCancellation()
          guard !proposed.isEmpty else {
            feedback = ([title + AtlasL10n.Organize.没有提出修改] + (assessment?.coverage ?? []) + (assessment?.openQuestions.map { AtlasL10n.Organize.未解决($0) } ?? [])).joined(separator: "\n")
            task = nil
            return
          }
          let p = try store.previewOrganization(
            captured, edits: try store.layoutOrganizationIntents(proposed, within: captured),
            title: title, actor: "ai", assessment: assessment)
          if try store.organizationGrant() != nil {
            let result = try store.applyAuthorizedOrganization(p.id)
            if result.applied != nil { NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store) }
            refresh()
            feedback =
              result.applied == nil
              ? AtlasL10n.Organize.建议已保存到整理记录
              : result.pending == nil ? AtlasL10n.Organize.已按授权应用 : AtlasL10n.Organize.已应用允许的修改
          } else {
            try open(p)
            feedback = ""
          }
        } catch is CancellationError { return } catch {
          if !Task.isCancelled { feedback = error.localizedDescription }
        }
        if !Task.isCancelled { task = nil }
      }
    }
  }
  @ViewBuilder private func layoutReview(_ p: OrganizationPlan) -> some View {
    HStack(spacing: 6) {
      AtlasPillOption(title: AtlasL10n.Organize.排开前, selected: !after) { after = false }
      AtlasPillOption(title: AtlasL10n.Organize.排开后, selected: after) { after = true }
    }.accessibilityElement(children: .contain).accessibilityLabel(AtlasL10n.Organize.预览位置)
    OrganizationDiff(plan: p, selection: Set(p.edits.map(\.id)), focused: nil, after: after,
                     savedCamera: false, previewStore: store)
    ForEach(p.scope.objects) { object in
      let moving = p.edits.contains { $0.target == object.id }
      HStack {
        Image(systemName: moving ? "arrow.right" : "pin")
        Text(object.title)
        Spacer()
        Text(moving ? AtlasL10n.Organize.移动 : AtlasL10n.Organize.保持原位).foregroundStyle(.secondary)
      }
      if let info = p.scope.entranceDescriptions?[object.id] { Text(info).font(.caption).foregroundStyle(AtlasPalette.umber) }
    }
    if !issues.isEmpty { ForEach(issues) { Text($0.reason).foregroundStyle(AtlasPalette.umber) } }
    HStack {
      Spacer()
      if p.status == "reviewable" {
        Button(AtlasL10n.Organize.取消) { attempt { try store.abandonOrganization(p.id); dismiss() } }.buttonStyle(AtlasChipButtonStyle())
        Button(AtlasL10n.Organize.应用移动) {
          attempt {
            try validateLayout?(p.scope)
            try showCommitted(store.applyOrganization(p.id))
          }
        }
          .buttonStyle(PaperButton(primary: true))
      } else if p.status == "applied" {
        Button(AtlasL10n.Organize.撤回移动) { attempt { try showCommitted(store.undoOrganization(p.id)) } }.buttonStyle(PaperButton())
      }
    }
  }
  @ViewBuilder private func review(_ p: OrganizationPlan) -> some View {
    HStack(spacing: 8) {
      Button(AtlasL10n.Organize.返回整理范围) {
        plan = nil
        scope = nil
        editMode = false
        feedback = ""
        refresh()
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: true))
      Text(p.summary).font(AtlasTypeface.reading.font(16).weight(.medium))
      Spacer()
    }
    HStack(spacing: 8) {
      Button(AtlasL10n.Organize.整理前) {
        after = false
      }.buttonStyle(PaperButton(primary: !after, compact: true))
        .accessibilityAddTraits(after ? [] : .isSelected)
      Button(
        ["rolled_back", "cancelled"].contains(p.status)
          ? AtlasL10n.Organize.原批次效果 : p.status == "reviewable" ? AtlasL10n.Organize.提案效果 : AtlasL10n.Organize.整理后
      ) { after = true }.buttonStyle(
        PaperButton(primary: after, compact: true)
      ).accessibilityAddTraits(after ? .isSelected : [])
      Toggle(AtlasL10n.Organize.保留当前视角, isOn: $savedCamera).toggleStyle(AtlasCheckRow())
      Spacer()
      if p.status == "reviewable", let previewOnCanvas {
        Button {
          dismiss()
          previewOnCanvas(p, picked)
        } label: {
          Label(AtlasL10n.Organize.在画布中对照, systemImage: "map")
        }
        .buttonStyle(PaperButton(compact: true))
      }
    }.zIndex(1)
    OrganizationDiff(
      plan: p, selection: p.status == "reviewable" ? picked : Set(p.edits.map(\.id)),
      focused: focused, after: after, savedCamera: savedCamera
    ).allowsHitTesting(false)
    if let ids = p.scope.readOnlyPlacements, !ids.isEmpty {
      Text(AtlasL10n.Organize.仅作参考2 + p.scope.objects.filter { ids.contains($0.id) }.map(\.title).joined(separator: "、"))
    }
    ForEach(p.scope.objects.filter { $0.pdfTextByFilePage != nil }) { object in
      if let pages = object.pdfTextByFilePage {
        AtlasDisclosureCard(title: AtlasL10n.Organize.pagesWithText(object.title, pages.compactMap { $0 }.count, pages.count)) {
          ForEach(pages.indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 4) {
              Text(AtlasL10n.Organize.文件第页(String(index + (object.pdfPageIndex ?? 0) + 1))).font(.caption).foregroundStyle(.secondary)
              Text(pages[index] ?? AtlasL10n.Organize.本页没有可提取的文字).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
          }
        }
      }
    }
    if let assessment = p.assessment {
      if !assessment.coverage.isEmpty {
        AtlasDisclosureCard(title: AtlasL10n.Organize.覆盖的材料) {
          ForEach(Array(assessment.coverage.enumerated()), id: \.offset) { _, text in Text(text) }
        }
      }
      if !assessment.openQuestions.isEmpty {
        AtlasDisclosureCard(title: AtlasL10n.Organize.保留的未解问题) {
          ForEach(Array(assessment.openQuestions.enumerated()), id: \.offset) { _, text in
            Text(text)
          }
        }
      }
    }
    let blocked = Set(issues.map(\.id))
    let retained = retainedEdits(in: p, for: blocked)
    Text(AtlasL10n.Organize.修改明细).font(AtlasTypeface.reading.font(15.5).weight(.medium))
    ForEach(p.edits) { e in
      HStack(alignment: .firstTextBaseline) {
        if p.status == "reviewable" {
          Toggle("", isOn: member($picked, e.id)).labelsHidden().toggleStyle(AtlasCheckRow())
            .frame(width: 19).accessibilityLabel(AtlasL10n.Organize.应用这项(e.action.label))
        }
        Button {
          focused = e.id
          editMode = false
        } label: {
          Text(
            e.action.label + " · " + (p.scope.objects.first { $0.id == e.target }?.title ?? AtlasL10n.Organize.卡片2)
          ).fontWeight(focused == e.id ? .semibold : .regular)
        }.buttonStyle(.plain)
        Spacer()
        if p.status == "applied" && !remaining.contains(e.id) { Text(AtlasL10n.Organize.已撤回).font(.caption) }
        if blocked.contains(e.id) {
          Label(AtlasL10n.Organize.保留, systemImage: "exclamationmark.circle").font(.caption)
        } else if retained.contains(e.id) && remaining.contains(e.id) {
          Text(AtlasL10n.Organize.保留2).font(.caption)
        }
      }
    }
    if let e = p.edits.first(where: { $0.id == focused }),
      let s = p.scope.objects.first(where: { $0.id == e.target })
    {
      VStack(alignment: .leading, spacing: 7) {
        Text(e.action.label + " · " + s.title).font(.system(.headline, design: .serif))
        switch e.action {
        case .rewrite:
          Text(AtlasL10n.Organize.原文).font(.caption).foregroundStyle(.secondary)
          Text(s.body).textSelection(.enabled)
          Text(AtlasL10n.Organize.提议修改).font(.caption).foregroundStyle(.secondary)
          Text(e.body ?? "").textSelection(.enabled)
        case .move:
          Text(
            "(" + String(Int(s.x)) + ", " + String(Int(s.y)) + ")  →  (" + String(Int(e.x ?? 0))
              + ", " + String(Int(e.y ?? 0)) + ")"
          ).monospacedDigit()
        case .relate:
          Text(
            s.title + "  " + (MapRelation(rawValue: e.relation ?? "")?.label ?? AtlasL10n.Organize.关系) + "  "
              + (p.scope.objects.first { $0.id == e.peer }?.title ?? ""))
        case .addEntrance:
          Text(AtlasL10n.Organize.addToGroup(p.scope.regions.first { $0.id == e.region }?.title ?? AtlasL10n.Organize.分组))
        case .removeEntrance: Text(AtlasL10n.Organize.这张卡片将移出画布)
        }
        Text(e.reason).font(.callout)
        if !e.requires.isEmpty {
          Text(
            AtlasL10n.Organize.需要先采用2
              + e.requires.compactMap { key in p.edits.first { $0.id == key }?.action.label }
              .joined(separator: "、")
          ).font(.caption)
        }
        AtlasDisclosureCard(title: AtlasL10n.Organize.编号与版本记录) {
          Text(AtlasL10n.Organize.卡片3(s.id, s.version))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(AtlasPalette.umber)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(AtlasPalette.umber)
        HStack(spacing: 8) {
          if onQuestion != nil {
            Button(AtlasL10n.Organize.从整理前版本继续问) {
              attempt {
                let ref = try store.organizationReference(plan: p.id, placement: e.target)
                dismiss()
                onQuestion?(ref, s)
              }
            }
            .buttonStyle(PaperButton(compact: true))
          }
          if ["applied", "rolled_back"].contains(p.status),
            [OrganizationAction.rewrite, .relate].contains(e.action), onQuestion != nil
          {
            Button(AtlasL10n.Organize.从此项结果继续问) {
              attempt {
                let ref = try store.organizationResultReference(plan: p.id, editID: e.id)
                dismiss()
                onQuestion?(ref, nil)
              }
            }
            .buttonStyle(PaperButton(compact: true))
          }
          Button(AtlasL10n.Organize.查看原始依据) {
            attempt {
              let ref = try store.organizationReference(plan: p.id, placement: e.target)
              originals = try store.chatOrigins(referenceID: ref)
              if originals.count == 1 {
                rawOrigin = originals[0]
              } else if originals.isEmpty {
                feedback = AtlasL10n.Organize.此版本没有来自聊天记录的选段
              }
            }
          }
          .buttonStyle(PaperButton(compact: true))
          if p.status == "reviewable" {
            Button(AtlasL10n.Organize.修改这项) {
              reason = e.reason
              bodyCorrection = e.body ?? ""
              editMode.toggle()
            }
            .buttonStyle(AtlasChipButtonStyle(emphasized: editMode))
          }
        }
        if originals.count > 1 {
          ForEach(Array(originals.enumerated()), id: \.offset) { i, e in
            Button(AtlasL10n.Organize.原消息(String(i + 1), String(e.exact.prefix(48)))) { rawOrigin = e }
              .buttonStyle(PaperButton(compact: true))
          }
        }
        if editMode && p.status == "reviewable" {
          AtlasTextField(AtlasL10n.Organize.说明这项修改的依据, text: $reason)
          if e.action == .rewrite {
            AtlasTextArea(text: $bodyCorrection, placeholder: AtlasL10n.Organize.修改后的正文, label: AtlasL10n.Organize.修改后的正文).frame(height: 90)
          }
          Button(AtlasL10n.Organize.保存修改) {
            attempt {
              var next = p.edits
              if let i = next.firstIndex(where: { $0.id == e.id }) {
                next[i].reason = reason
                if e.action == .rewrite { next[i].body = bodyCorrection }
              }
              try open(store.reviseOrganization(p.id, edits: next))
            }
          }.buttonStyle(PaperButton(primary: true, compact: true))
        }
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(PaperSurface())
    }
    if !issues.isEmpty {
      ForEach(issues) { i in Label(i.reason, systemImage: "exclamationmark.circle").font(.callout) }
    }
    HStack {
      if p.status == "reviewable" {
        Button(AtlasL10n.Organize.应用选中修改) {
          attempt {
            let subset = p.edits.filter { picked.contains($0.id) }
            let approved =
              try subset.count == p.edits.count ? p : store.reviseOrganization(p.id, edits: subset)
            try showCommitted(store.applyOrganization(approved.id))
          }
        }.buttonStyle(PaperButton(primary: true)).disabled(picked.isEmpty)
        Button(AtlasL10n.Organize.放弃提案) {
          attempt {
            try store.abandonOrganization(p.id)
            refresh()
            if let updated = history.first(where: { $0.id == p.id }) { try open(updated) }
          }
        }
        .buttonStyle(PaperButton())
      } else if p.status == "applied" {
        Button(AtlasL10n.Organize.撤回整批) { attempt { try showCommitted(store.undoOrganization(p.id)) } }.buttonStyle(
          PaperButton())
        if !issues.isEmpty {
          let reversible = remaining.subtracting(retained)
          Button(AtlasL10n.Organize.撤回可独立撤销的修改) {
            attempt { try showCommitted(store.undoOrganization(p.id, selected: reversible)) }
          }.buttonStyle(PaperButton()).disabled(reversible.isEmpty)
        }
      } else if p.status == "stale" {
        Button(AtlasL10n.Organize.按当前版本重新选范围) {
          selected = Set(p.scope.objects.map(\.id))
          areas = Set(p.scope.regions.map(\.id))
          readOnly = Set(p.scope.readOnlyPlacements ?? [])
          allowed = Set(p.scope.allowed)
          plan = nil
          scope = nil
          refresh()
        }.buttonStyle(PaperButton())
      }
    }
  }
}
