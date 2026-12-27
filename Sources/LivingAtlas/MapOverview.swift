import AppKit
import AtlasCore
import SwiftUI

enum CanvasAction { case ask, material, card }

struct MapOverview: View {
  @ObservedObject var s: Session
  let store: AtlasStore
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @ViewState var cameraGlide = CanvasCameraGlide()
  @ViewState var pendingGlideTarget: MapCamera?
  @ViewState var flightCoverage: CGRect?
  @ViewState var detailFlightCoverage: [CGRect] = []
  @ViewState var flightNeedsOverview = false
  @ViewState var boardRevealOrder: [String: Int] = [:]
  @ViewState var boardRevealGroups = Set<String>()
  @ViewState var arrivalPulseID: String?
  @ViewState var arrivalTask: Task<Void, Never>?
  @ViewState var emergingBranchTarget: String?
  @ViewState var branchReveal: CGFloat = 1
  @ViewState var branchRevealTask: Task<Void, Never>?
  @ViewState var edgePulse: CGFloat = 0
  @ViewState private var edgePulseTask: Task<Void, Never>?
  @ViewState var scannedPages: Set<String> = []
  @ViewState private var trackedActiveRuns: Set<String> = []
  @ViewState var newlyCompletedEntries: Set<String> = []
  var action: Binding<CanvasAction?> = .constant(nil)
  var bookmarkSession: URLSession? = nil
  var clipboard: NSPasteboard = CanvasPasteboard.board
  var workspaceSheet: String? = nil
  var importChat: () -> Void = {}
  var externalResearch: () -> Void = {}
  var canvasSearch: Binding<Bool> = .constant(false)
  var canvasOrganization: Binding<Bool> = .constant(false)
  @ViewState var organizationQuestion: (reference: String, source: OrganizationObject?)?
  @ViewState var returnToFocusedAnswer: MapEntry?
  @ViewState var quickReader: CanvasReadingTarget?
  @ViewState var readerReturnsToSource = false
  @ViewState var appliedLayout: String?
  @ViewState var canvasDiffPreview: CanvasOrganizationPreview?
  @ViewState var reopenOrganizationPlanID: String?
  @ViewState var organizationLocation: Set<String>?
  var requestedRun: Binding<String?> = .constant(nil)
  var relationVisit: Binding<RelationEntranceVisit?> = .constant(nil)
  var isVisible = true
  var presentationMode: Binding<Bool> = .constant(false)
  var spotlightOpen: Binding<Bool> = .constant(false)
  @ViewState var spotlightFilter = BoardSpotlightFilter()
  @ViewState var spotlightCursor: String?
  @FocusState var spotlightKeywordFocused: Bool
  @ViewState var relationReturn: RelationReturn?
  @ViewState var organizationVisit: OrganizationVisit?
  @ViewState var backStack: [BackStep] = []
  @ViewState var directoryUnfolded: Set<String> = []
  @ViewState var locatedEntryID: String?
  @ViewState var taskRunID: String?

  @ViewState var searchAction: SearchAction?
  @ViewState var searchVisit: SearchVisit?
  @ViewState var map: AtlasMap?
  @ViewState var reviewMarks: [BoardReviewMark] = []
  @ViewState var reviewHubRevision = UUID()
  @ViewState var reviewByTarget: [String: [BoardReviewMark]] = [:]
  @ViewState var reviewTarget: String?
  @ViewState var reviewMode: ReviewBubble.Mode = .list
  @ViewState var reviewEditorID = UUID()
  @ViewState var reviewFilter: ReviewFilter = .pending
  @ViewState var meetingReview = false
  @ViewState var reviewedMark: String?
  @ViewState var reviewMessage: String?
  @ViewState var stickyDraft: StickyDraft?
  @ViewState var presentation: PresentationState?
  @ViewState private var tourGridOpen = false
  var showsTourGrid: Bool { tourGridOpen && boardTour != nil && !blackboard.enabled }
  @ViewState var tourGridFocus = 0
  @ViewState var tourPopoverOpen = false
  var tourGridColumns: Int { max(1, Int((canvasSize.width - 46) / 214)) }

  func toggleTourGrid() {
    guard !tourPopoverOpen || tourGridOpen else { return }
    tourGridFocus = boardTour?.index ?? 0
    tourGridOpen.toggle()
  }

  @ViewState var boardTour: BoardTourPlayback?
  @ViewState var teachingBackStack: [(stopID: String, pose: MapCamera)] = []
  @ViewState var prompterFrame: CGRect?
  @ViewState var presenter: PresenterTeleprompterPanel?
  @ViewState var tourHotWatcher = TourHotWatcher()
  @ViewState var endSummary: EndOfClassSummary?
  @ViewState private var presenterWasVisible = false
  @ViewState var lessonSession: ClassroomLessonSession?
  @ViewState var scratchState: LectureScratchpad.Snapshot?
  var scratch: [CanvasSketchElement] { scratchState?.strokes ?? [] }
  @ViewState var framePreview: BoardTourRoute?
  @ViewState var tourError: String?

  @ViewState var boardRegions: Set<String> = []
  @ViewState var boardCards = [String: BoardCard]()
  @ViewState var placementTopics = [String: Set<String>]()
  @ViewState var laneRegions = Set<String>()
  @ViewState var compactTableHeights = [String: CGFloat]()
  @ViewState var separateCanvas = false
  @ViewState var wholeLibraryReview = false
  @ViewState var libraryMarks = [BoardReviewMark]()
  @ViewState var boardReview: BoardSyncPlan?
  @ViewState var boardSelected: Set<String> = []
  @ViewState var boardError: String?
  @ViewState var reviewedProposalID: String?
  @ViewState var boardDetail: BoardDetailRequest?
  @ViewState var boardMediaTheater = BoardMediaTheaterPresenter()
  @ViewState var boardDetailLinkUnavailable = false
  @ViewState private var detailModelSettings = false
  @ViewState var pendingAtlasJump: (query: String, source: String?)?
  @ViewState var atlasJumpNotice: String?
  @ViewState var mediaCoverRevision = 0
  @ViewState var boardImageLightbox = BoardImageLightboxPresenter()
  @ViewState var activeWidgetCard: PluginWidgetCard?
  @ViewState var inlineWidgetCard: PluginWidgetCard?
  @ViewState var highlightedWidgetCardID: String?
  @ViewState var widgetHighlightTask: Task<Void, Never>?
  @ViewState var widgetPlugins: [String: LocalPlugin] = [:]
  @ViewState var disabledPluginIDs: Set<String> = []
  @ViewState var boardOptions: BoardReviewChoices?
  @ViewState var boardSourceID: String?
  @ViewState var boardTargetID: String?
  @ViewState var enhancedBoard = false
  @ViewState var boardProposals = [BoardAgentProposal]()
  @ViewState var boardWorking: Task<Void, Never>?
  @ViewState var navigationTiles = BoardNavigationTiles()
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(AtlasTypeface.readingStyleKey) var boardTypeface = AtlasReadingFontStyle.wenkai.rawValue
  @ViewState var boardImages = BoardImageCache()
  @ViewState var snapshotID = UUID()
  @ViewState var threads = CanvasThreads()
  @ViewState var preFocusCamera: MapCamera?
  @ViewState var focusedThread: String?
  @ViewState var focusedScope: Set<String>?
  @ViewState var foldedThreads: Set<String> = []
  @ViewState var hiddenBranches: Set<String> = []
  @ViewState var threadMap: AtlasMap?
  @ViewState var threadRegions: Set<String>?
  @ViewState var hydrationIdle = CanvasIdleAction()
  @ViewState private var previews = CanvasPreviewCache()

  @ViewState var camera = MapCamera()
  @ViewState var gestureCamera = CanvasGestureCamera()

  @ViewState var selection: [String] = []
  @ViewState var drag: CGSize = .zero
  @ViewState var snapGuides: [CanvasSnapGuide] = []
  @ViewState var rawDrag: CGSize = .zero
  @ViewState var snapMonitor: Any?
  @ViewState var snapCancelled = false
  @GestureState var trackingCardDrag = false
  @ViewState var holdingSpace = false
  @ViewState var hoveredEntry: String?
  @ViewState var hoveredConnectEntry: String?
  @ViewState var directConnectDrag: CanvasDirectConnectDrag?
  @ViewState var marquee: CGRect?
  @ViewState var inspected: MapEdge?
  @ViewState var draftWholePDF: AtlasPDF?
  @ViewState var draftMarkdownSource: DraftMarkdownSource?
  @ViewState var draftRelation: CanvasRelationSource?
  @ViewState var regionTitle = ""
  @FocusState var regionTitleFocused: Bool
  @ViewState var resizeRegion: (id: String, frame: CGRect)?
  @ViewState var connectFrom: String?
  @ViewState var regions: [CanvasRegion] = []
  @ViewState var regionInks: [String: Int] = [:]
  @ViewState var boardParents = Set<String>()

  @ViewState var regionTree = CanvasRegionTree([])
  @ViewState var externalEdgeCounts: [String: Int] = [:]
  @ViewState var selectedRegions: Set<String> = []
  @ViewState var actionNotice: String?
  @ViewState var sketches: [CanvasSketchElement] = []
  @ViewState var sketchBarOpen = false
  @ViewState var sketchTool: CanvasSketchTool = .select
  @ViewState var blackboard = BlackboardSettings()
  @ViewState var dismissedBlackboardWelcome = false
  @ViewState var plotRequest: BlackboardClassroom.PlotRequest?
  @ViewState var showClassroomGuide = false
  @ViewState var pendingClassroomAction: BlackboardClassroom.Action?
  @ViewState var confirmClearScratch = false
  @ViewState var clearScratchSource = ClassroomTelemetry.Source.menu
  @ViewState var showBlackboardTourControls = false
  @ViewState var stageCloseSource = ClassroomTelemetry.Source.canvas
  @ViewState var classroomBusy = false
  @ViewState var countdown = BlackboardCountdown()
  @ViewState var problems = [BoardTourStop]()
  @ViewState var pinQuestion = false
  @ViewState var largeQuestion = false
  @ViewState var sketchStyle = CanvasSketchStyle()
  @ViewState var previousPenSlot = 2
  @ViewState var eraserTipShown = false
  @ViewState var showingEraserTip = false
  @ViewState var previousInkTool: CanvasSketchTool = .pen
  @ViewState var scratchUndo = [LectureUndoKind]()
  @ViewState var scratchRedo = [LectureUndoKind]()
  // Intentionally @ViewState (not @StateObject) so live 60Hz strokes & laser trails only re-render CanvasSketchLiveOverlay, never MapOverview's card tree.
  @ViewState var sketchController = CanvasSketchController()
  @ViewState var regionDrag: CGSize = .zero
  @ViewState var activeDrop: String?
  @ViewState var editingRegion: String?
  @ViewState var newGroupBatch: String?
  @ViewState var compactQuestions: Set<String> = []
  @ViewState var writingFragments: [String: String] = [:]
  @ViewState var writingLabels: [String: WritingCardVersion] = [:]
  @ViewState var regionCounts: [String: Int] = [:]
  @ViewState var entranceCounts: [String: Int] = [:]
  @ViewState var writings: [String: WritingItem] = [:]
  @ViewState var visibility = CanvasVisibility()
  @ViewState var webPages: [String: FrozenWebPage] = [:]
  @ViewState var endpoint: [String: MapEntry] = [:]
  @ViewState var projections: [String: ChatProjectionNode] = [:]
  @ViewState var openProjection: ChatProjectionNode?
  @ViewState var paintSave = CanvasIdleAction()
  @ViewState var pageFiles: [String: AtlasPDF] = [:]
  @ViewState var visitingPage: MapEntry?
  @ViewState var regionSelections: [String: CGRect] = [:]
  @ViewState var markRevision = 0
  @ViewState var pinnedPDFs: [String: AtlasPDF] = [:]
  @ViewState var pdfZoom: [String: PDFZoomRequest] = [:]
  @ViewState var sourceHighlights: [String: PDFAnchor] = [:]
  @ViewState var sourceReturn: SourceReturn?
  @ViewState var changedOrigin: SourceReturn?
  @ViewState var inlineWholePDF: CanvasPDFSource?
  @ViewState var markdownVisit: CanvasMarkdownSource?
  @ViewState var sourceRequests: [String: UUID] = [:]
  @ViewState var documentVisits: [String] = []
  @ViewState var versionChoice: VersionChoice?
  @ViewState var synthesis: BoardSynthesisController?
  @ViewState private var connectionIndexTask: Task<Void, Never>?
  @ViewState private var connectionIndexRevision = 0
  @ViewState var neighborhoodRootID: String?
  @ViewState var neighborhoodDepth = 1
  @ViewState var neighborhood: BoardNeighborhoodResult?
  @ViewState var connectionsCanvasID: String?
  @ViewState var connections: BoardConnectionIndex?
  @ViewState var synthesisPrompt: BoardSynthesisPrompt?
  @ViewState var cardLinkCounts: [String: Int] = [:]
  @ViewState var cardRelationsEntry: MapEntry?
  @ViewState var outlineOpen = false
  @ViewState var phoneShare = false
  enum Lens { case recall, graph }
  @ViewState var lens: Lens?
  @ViewState var lockedCardIDs = Set<String>()
  @ViewState var dueRecallCardIDs = Set<String>()
  @ViewState var unlockedBoardClozeCount = 0
  @ViewState var recallQueue: [RecallCard] = []
  @ViewState var recallStats = RecallStats(cards: [])
  @ViewState var recallRevealed = false
  @ViewState var nextRecallDate: Date?
  @ViewState var tableKanbanOpen = false
  @ViewState var quickCaptureID: UUID?
  @ViewState var paletteItems: [CanvasCommandPalette.Item] = []
  @ViewState var fullSearchSeed = ""

  @ViewState var wholeCardDraftID: String?
  @ViewState var waitingForQuestionInput = false
  @ViewState var collectingFor: String?
  @ViewState var showsDraftCitations = false
  @ViewState var composerHeight: CGFloat = 246
  @ViewState var pendingInput: InputState?
  @ViewState var question: CanvasQuestionDraft?
  @ViewState var drafts: [CanvasQuestionDraft] = []
  @ViewState var questionFocus: UUID?
  @ViewState var canvasSize: CGSize = .zero
  @StateObject var trial = CanvasTrialDiagnostics()
  @ViewState var coordinates = MapCoordinates()
  @ViewState var answerOrigin: String?
  @ViewState var resizeFeedback: (corner: CGPoint, size: CGSize)?
  @ViewState var resizeID: String?
  @ViewState var resizeDelta: CGSize = .zero
  @ViewState var naturalAnswers = Set<String>()
  @ViewState var connectedEntrances = [String: [MapEntry]]()
  @ViewState var compactHeights: [String: CGFloat] = [:]
  @ViewState var answerHeights: [String: Double] = [:]
  @ViewState var answerRoomBatch: [String: String] = [:]
  @ViewState private var latestBranch: String?
  @ViewState var shownRuns: [String: String] = [:]
  @ViewState var pasteNotice: String?
  @ViewState var undoNotice: UndoNotice?

  @ViewState var movedBatch: String?

  @ViewState var lastPasteAnchor: CGPoint?
  @ViewState var pasteStep = 0

  @ViewState var confirmingDiscardDraft: CanvasQuestionDraft?
  @ViewState var answerPage: AnswerSourcePage?
  @ViewState var mapPDFSelection: [String: PDFAnchor] = [:]
  @ViewState var editorFocus = CanvasEditorFocus()
  @ViewState var awaitingComposition = false
  @ViewState var editingPlacements: Set<String> = []
  @ViewState var streamingReaders: [String: String] = [:]
  @ViewState var selectingReaders: [String: String] = [:]
  @ViewState var focusedReader: String?
  @ViewState var resumedReaders: Set<String> = []
  @ViewState var activeHint: CanvasHint?

  @ViewState var guidedAnswerID: String?

  var entries: [MapEntry] { map?.entries ?? [] }

  var chosen: [MapEntry] { selection.compactMap { id in entries.first { $0.id == id } } }

  func run(_ e: MapEntry) -> AtlasRun? {
    if locatedEntryID == e.id, let taskRunID {
      return s.runs.first { $0.id == taskRunID && $0.turnID == e.target }
    }
    return storedRun(e)
  }

  func storedRun(_ e: MapEntry) -> AtlasRun? {
    (shownRuns[e.id].flatMap { id in s.runs.first { $0.id == id && $0.turnID == e.target } })
      ?? s.runs.first { $0.turnID == e.target }
  }

  func file(_ e: MapEntry) -> AtlasPDF? {
    if let page = e.page { return pageFiles[page.version] }
    return pinnedPDFs[e.id] ?? s.docs.first { $0.id == e.target }
  }

  func item(_ e: MapEntry) -> WritingItem? { writings[e.target] }

  func title(_ e: MapEntry) -> String {
    if let board = boardCards[e.target] { return board.title }
    if let page = e.page { return (file(e)?.title ?? "PDF") + " · " + page.caption }
    return run(e)?.question ?? file(e)?.title ?? item(e)?.displayTitle ?? webPages[e.target]?.title
      ?? projections[e.target]?.title
      ?? AtlasL10n.Canvas.材料
  }

  func replaceSketch(_ original: CanvasSketchElement, _ edited: CanvasSketchElement) {
    replaceSketches([original], [edited])
  }

  func replaceSketches(_ originals: [CanvasSketchElement], _ edited: [CanvasSketchElement]) {
    if lecturing {
      editScratch { CanvasSketchElement.replace(originals, with: edited, in: &$0) }
    } else { update { try store.replaceCanvasSketches(originals, with: edited) } }
  }

  func update(_ action: () throws -> Void = {}) {
    connectionIndexTask?.cancel()
    s.perform {
      try action()
      if let movedBatch, try store.latestCanvasEditID() != movedBatch { self.movedBatch = nil }
      if let undoNotice, try store.latestCanvasEditID() != undoNotice.batch { self.undoNotice = nil }
      let snapshot = try store.atlasMap()
      let audio = BoardAudioPlayerHub.shared
      if let track = audio.track, track.workspace == store.workspaceID, track.canvas == store.canvasID,
         !snapshot.entries.contains(where: {
           $0.id == track.card && $0.board?.media?.kind == .audio && $0.board?.media?.source == track.source
         }) {
        audio.stop()
      }
      var files = pageFiles
      for version in Set(snapshot.entries.compactMap { $0.page?.version }) where files[version] == nil {
        files[version] = try? store.pdfInfo(versionID: version)
      }
      pageFiles = files
      map = snapshot
      if let synthesis, !snapshot.entries.contains(where: { $0.id == synthesis.cardID }) {
        synthesis.cancel()
        self.synthesis = nil
      }
      placementTopics = try store.placementTopics()
      boardParents = Set(snapshot.entries.compactMap { $0.board?.parent })
      boardRegions = Set(snapshot.entries.compactMap { $0.board?.role == .module ? $0.regionID : nil })
      let roots = Dictionary(uniqueKeysWithValues: snapshot.entries.filter { $0.board?.role == .module }.map { ($0.id, $0) })
      laneRegions = Set(snapshot.entries.compactMap { item in
        guard let parent = item.board?.parent.flatMap({ roots[$0] }), boardParents.contains(item.id),
          abs(parent.x - item.x) < 1, item.y >= CanvasFootprint.reserved(parent).maxY else { return nil }
        return item.regionID
      })
      boardProposals = try store.pendingBoardProposals()
      boardCards = snapshot.entries.contains { $0.board != nil } ? try store.boardCards() : [:]
      if let inline = inlineWidgetCard {
        let descriptor = inline.entry.flatMap { boardCards[$0.target] }.flatMap { BoardWidgetDescriptor.extract(from: $0.body).descriptor }
        if !snapshot.entries.contains(where: { $0.id == inline.id }) ||
          descriptor?.hasSameBinding(as: inline.descriptor) != true {
          inlineWidgetCard = nil
        }
      }
      let settings = try store.blackboardSettings()
      if settings != blackboard || s.blackboardActive != settings.enabled { adoptBlackboard(settings) }
      problems = settings.enabled ? try store.boardTourRoute()?.stops.filter { $0.fixedZoom == 1 } ?? [] : []
      sketches = (try? store.canvasSketches()) ?? []
      if !sketchController.selection.ids.isEmpty, !sketchController.selection.ids.isSubset(of: editableSketches.map(\.id)) { sketchController.cancelActive() }
      compactTableHeights = Dictionary(uniqueKeysWithValues: snapshot.entries.compactMap { entry in
        guard entry.board?.role == .table, entry.board?.pinnedByUser == false,
          entry.readingHeight == BoardNode.Role.table.size.height, let card = boardCards[entry.target] else { return nil }
        let widget = BoardWidgetDescriptor.extract(from: card.body)
        guard widget.descriptor == nil else { return nil }
        return (entry.id, min(BoardNode.Role.table.size.height, BoardTable(widget.displayMarkdown).height))
      })
      naturalAnswers = Set(snapshot.entries.lazy.filter { $0.kind == "turn" && $0.readingHeight == nil }.map(\.id))
      if let shown = inspected { inspected = snapshot.edges.first { $0.id == shown.id } }
      if !answerHeights.isEmpty {
        let natural = Set(snapshot.entries.lazy.filter { $0.kind == "turn" }.map(\.id))
        answerHeights = answerHeights.filter { natural.contains($0.key) }
      }
      let nextRegions = try store.canvasRegions().map { saved in
        var region = saved
        if directoryUnfolded.contains(region.id) { region.collapsed = false }
        return region
      }
      if nextRegions != regions {
        regions = nextRegions
        regionInks = CanvasRegionChrome.mineralIndices(for: regions)
      }
      regionTree = CanvasRegionTree(regions)
      selectedRegions.formIntersection(Set(regions.map(\.id)))
      endpoint = Dictionary(
        entries.map { ($0.target, $0) },
        uniquingKeysWith: { first, other in
          regionTree.collapsedOwner(of: first.regionID) != nil
            && regionTree.collapsedOwner(of: other.regionID) == nil ? other : first
        })
      visibility = CanvasVisibility(map: snapshot, regions: regions, tree: regionTree, endpoints: endpoint, minimumZoom: MapCamera.minimumZoom)
      var neighbours = [String: [MapEntry]]()
      var counts = [String: Int]()
      var linkCounts = [String: Int]()
      var counted = Set<String>()
      for edge in snapshot.edges {
        guard let (from, to) = edge.entrances(defaults: endpoint) else { continue }
        if edge.relationKind != nil && counted.insert(edge.id).inserted {
          linkCounts[from.id, default: 0] += 1
          if to.id != from.id { linkCounts[to.id, default: 0] += 1 }
        }
        neighbours[from.id, default: []].append(to)
        neighbours[to.id, default: []].append(from)
        let l = regionTree.collapsedOwner(of: from.regionID)
        let r = regionTree.collapsedOwner(of: to.regionID)
        if l != r {
          if let l { counts[l, default: 0] += 1 }
          if let r { counts[r, default: 0] += 1 }
        }
      }
      threads = CanvasThreads(map: snapshot, endpoints: endpoint)
      refreshThreads()
      if connectionsCanvasID == store.canvasID, let connections {
        cardLinkCounts = linkCounts.merging(connections.backlinks, uniquingKeysWith: +)
          .merging(connections.otherBoards, uniquingKeysWith: +)
      } else {
        connections = nil
        cardLinkCounts = linkCounts
      }
      connectedEntrances = neighbours
      externalEdgeCounts = counts
      drafts = try store.canvasDrafts()
      writings = Dictionary(uniqueKeysWithValues: try store.writings().map { ($0.id, $0) })
      writingLabels = try store.writingCardVersions()
      writingFragments = try store.writingFragments()
      regionCounts = entries.reduce(into: [:]) { counts, entry in
        if let id = entry.regionID { counts[id, default: 0] += 1 }
      }
      entranceCounts = Dictionary(grouping: entries, by: \.target).mapValues(\.count)
      let pdfIDs = Set(s.docs.map(\.id))
      for e in entries where e.kind == "document" && pinnedPDFs[e.id] == nil
        && !pdfIDs.contains(e.target) && writings[e.target] == nil {
        if let page = try store.frozenWeb(document: e.target) { webPages[e.target] = page }
      }
      for e in entries where e.kind == "content" && boardCards[e.target] == nil && writings[e.target] == nil && projections[e.target] == nil {
        if let projection = try store.chatProjection(nodeID: e.target) {
          projections[e.target] = projection
        }
      }
      refreshCompactHeights()
      selection = selection.filter { id in
        entries.contains { $0.id == id && regionTree.collapsedOwner(of: $0.regionID) == nil }
      }
      selectedRegions = selectedRegions.filter { id in
        regionTree.regions[id].map { !regionTree.hides($0) } ?? false
      }
      let hasContent = !snapshot.entries.isEmpty || !regions.isEmpty
      if s.currentCanvasHasContent != hasContent { s.currentCanvasHasContent = hasContent }
      invalidateReviewHub()
      refreshRecall()
      refreshNeighborhood()
      refreshConnectionIndex(linkCounts)
    }
  }

  private func refreshConnectionIndex(_ explicitLinkCounts: [String: Int]) {
    connectionIndexRevision += 1
    let revision = connectionIndexRevision
    let store = self.store
    // Start immediately so the scan overlaps SwiftUI's initial layout.
    connectionIndexTask = Task.detached(priority: .utility) {
      guard !Task.isCancelled else { return }
      let index: BoardConnectionIndex
      do { index = try store.boardConnectionIndex() }
      catch {
        await MainActor.run {
          guard !Task.isCancelled, revision == connectionIndexRevision, store === self.store, store === s.store else { return }
          actionNotice = error.localizedDescription
        }
        return
      }
      let counts = explicitLinkCounts.merging(index.backlinks, uniquingKeysWith: +)
        .merging(index.otherBoards, uniquingKeysWith: +)
      await MainActor.run {
        guard !Task.isCancelled, revision == connectionIndexRevision,
              store === self.store, store === s.store else { return }
        connectionsCanvasID = store.canvasID
        connections = index
        cardLinkCounts = counts
        refreshNeighborhood()
      }
    }
  }

  private func syncBackgroundCompletions() {
    let activeNow = Set(s.runs.filter(\.status.isActive).map(\.id))
    let finishedIDs = trackedActiveRuns.subtracting(activeNow)
    for id in finishedIDs {
      if let run = s.runs.first(where: { $0.id == id && $0.status == .completed }),
        let placed = entries.first(where: { $0.kind == "turn" && $0.target == run.turnID }),
        focusedReader != placed.id
      {
        newlyCompletedEntries.insert(placed.id)
      }
    }
    trackedActiveRuns = activeNow
  }

  var showsFloatingHint: Bool {
    !(s.commandPalette || spotlightOpen.wrappedValue || quickCaptureOpen || workspaceSheet != nil
      || canvasOrganization.wrappedValue || canvasSearch.wrappedValue || s.boardTemplatePicker
      || s.settings || s.canvasHelp || s.shareBoard || s.boardReviewHubOpen || s.boardShortcutsOpen
      || phoneShare || outlineOpen || blackboard.enabled || presentationMode.wrappedValue || skippedHints)
  }

  var skippedHints: Bool { s.defaults.bool(forKey: CanvasHint.skipKey) }

  func offer(_ hint: CanvasHint) {
    let seen = s.defaults.integer(forKey: CanvasHint.seenKey)
    guard !skippedHints, seen & hint.rawValue == 0, hint != .move || activeHint == nil else { return }
    s.defaults.set(seen | hint.rawValue, forKey: CanvasHint.seenKey)
    withAnimation(AtlasMotion.surface(reduceMotion)) {
      activeHint = hint
    }
  }

  private func hintNote(_ hint: CanvasHint) -> some View {
    CanvasHintNote(hint: hint, dismiss: {
      withAnimation(AtlasMotion.surface(reduceMotion)) { activeHint = nil }
    }, skip: {
      s.defaults.set(true, forKey: CanvasHint.skipKey)
      withAnimation(AtlasMotion.surface(reduceMotion)) { activeHint = nil }
    })
  }

  @ViewBuilder private func scene(_ paneSize: CGSize, spotlight: Set<String>?) -> some View {
    #if DEBUG
    let _ = coordinates.surface?.sceneEvaluated?()
    #endif
    let sourceSize = sourcePageSize(in: paneSize)
    let viewport = CGRect(origin: .zero, size: paneSize)
    let overscan = CanvasHydration.gestureMargin
    // Docking Pupu covers a strip of the board. Keep that strip in both culling
    // passes so a sidebar toggle never tears down and reloads its WebKit readers.
    // Hit testing, camera framing and controls still use the actual viewport.
    let coveredWidth = s.assistantShown && isVisible && !presentationMode.wrappedValue ? s.assistantWidth : 0
    let readerViewport = CGRect(x: 0, y: 0, width: paneSize.width + coveredWidth, height: paneSize.height)
    let padded = readerViewport.insetBy(dx: -overscan, dy: -verticalOverscan)
    let tileSource: BoardNavigationTiles.Source? = !blackboard.enabled && isVisible && !lecturing && framePreview == nil && !laneRegions.isEmpty && !BoardTileMemoryPressure.shared.elevated
      ? .init(workspace: store.workspaceID, canvas: store.canvasID, snapshot: snapshotID,
              typeface: boardTypeface, appearance: AtlasAppearance(colorScheme)) : nil
    let tileRequest = BoardNavigationTiles.Request(source: tileSource, viewport: tileSource == nil ? .zero : worldViewport(viewport))
    let coverage = flightCoverage.map { padded.union(screenRect($0)) } ?? padded
    let nearby = visibility.regionCandidates(in: worldViewport(coverage))
      .filter { !regionTree.hides($0) && regionFrame($0).intersects(coverage) }
    let detailBounds = detailFlightCoverage.map(screenRect)
    let candidates = visible(coverage, margin: 0)
    let showingDetail = blackboard.enabled || max(camera.zoom, pendingGlideTarget?.zoom ?? 0) > 0.42 || !detailBounds.isEmpty
    let retained = interactingReaders
    let onScreen = candidates.filter { entry in
      if retained.contains(entry.id) { return true }
      guard showingDetail else { return false }
      guard !detailBounds.isEmpty else { return true }
      let rect = frame(entry)
      return padded.intersects(rect) || detailBounds.contains { $0.insetBy(dx: -100, dy: -100).intersects(rect) }
    }
    let overlappingReader = onScreen.first { $0.id == focusedReader && readingEntry($0) }.flatMap { active -> String? in
      let visiblePaper = frame(active).intersection(viewport)
      let overlaps = onScreen.contains { other in
        guard other.id != active.id else { return false }
        let shared = visiblePaper.intersection(frame(other))
        return shared.width > 0 && shared.height > 0
      }
      return overlaps ? active.id : nil
    }
    let readerArea = readerViewport.insetBy(dx: -CanvasHydration.margin, dy: -CanvasHydration.margin)
    let mounted = readers(onScreen.filter { retained.contains($0.id) || frame($0).intersects(readerArea) })
    let needsLines = showingDetail && !blackboard.enabled &&
      (map?.edges.isEmpty == false || map?.citationEdges.isEmpty == false)
    let papers = EdgePapers(needsLines ? onScreen.map { (id: $0.id, rect: displayedEndpoint($0)) } : [])
    let lines = needsLines ? visibleLines(coverage, papers: papers) : []
    ZStack(alignment: .topLeading) {
      inputSurface { screenPoint in
        let target = gestureCamera.target ?? camera
        let ratio = camera.zoom / target.zoom
        let point = CGPoint(x: camera.x + (screenPoint.x - target.x) * ratio,
                            y: camera.y + (screenPoint.y - target.y) * ratio)
        if let entry = onScreen.last(where: { frame($0).contains(point) }) {
          let offset = point.y - frame(entry).minY
          if offset < (entry.page != nil ? CanvasPDFPage.header : 36) * camera.zoom { return "node-header" }
          return entry.page != nil ? "pdf-body" : "node-body"
        }
        if lines.contains(where: { $0.path.strokedPath(StrokeStyle(lineWidth: 14)).contains(point) }) { return "edge" }
        return "blank"
      }.zIndex(holdingSpace ? 10 : 0)
      CanvasCameraLayer(flight: gestureCamera, base: camera, content:
        regionLayer(nearby)
          .frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading))
      if showingDetail || !onScreen.isEmpty {
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          sceneWorld(paneSize, viewport: viewport, coverage: coverage, sourceSize: sourceSize,
            onScreen: onScreen, mounted: mounted, overlappingReader: overlappingReader,
            papers: papers, lines: lines, spotlight: spotlight)
            .frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading), blend: blackboard.enabled ? .plain : .detail,
          keepsReaderInput: !mounted.isEmpty || onScreen.contains { $0.board?.role == .table })
      }
      if !blackboard.enabled && (camera.zoom < 0.68 || flightNeedsOverview) {
        let frames = Dictionary(uniqueKeysWithValues: candidates.lazy.map { ($0.id, overviewRect($0)) })
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          ZStack(alignment: .topLeading) {
            overviewEdges(candidates, frames: frames, coverage: coverage)
            overviewCards(candidates, frames: frames, spotlight: spotlight)
          }.frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading),
          blend: .overview)
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          semanticWatermarks(nearby).frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading),
          blend: .watermark)
      }
      if let card = inlineWidgetCard, let entry = entries.first(where: { $0.id == card.id }),
        showsEntrance(entry.id), regionTree.collapsedOwner(of: entry.regionID) == nil,
        focusedScope?.contains(entry.id) != false {
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          inlineWidget(card, entry: entry, spotlight: spotlight?.contains(entry.id))
            .frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading),
          keepsReaderInput: true)
          .zIndex(3.5)
      }
      if !sketches.isEmpty {
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          CanvasSketchStaticLayer(
            selection: sketchController.selection,
            sketches: sketchController.boardIndex.visible(sketches, in: worldViewport(coverage)),
            erasePreview: !lecturing,
            cameraOrigin: CGPoint(x: camera.x, y: camera.y),
            cameraZoom: camera.zoom,
            worldCoverage: worldViewport(coverage), verticalPadding: verticalOverscan
          ).equatable()
          .frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading))
          .allowsHitTesting(false)
          .zIndex(7.5)
      }
      if !blackboard.enabled && !reviewByTarget.isEmpty && !holdingSpace {
        CanvasCameraLayer(flight: gestureCamera, base: camera, content:
          reviewBadges(candidates: candidates, regions: nearby, viewport: coverage))
          .zIndex(10.5)
      }
      if spotlight == nil {
        BoardNavigationLayer(cache: navigationTiles, source: tileSource, flight: gestureCamera, size: paneSize)
      }
      if !snapGuides.isEmpty {
        CanvasSnapGuidesOverlay(guides: snapGuides, camera: camera)
          .frame(width: paneSize.width, height: paneSize.height)
          .allowsHitTesting(false).accessibilityHidden(true).zIndex(11)
      }
      if let resizeFeedback {
        let anchor = camera.screen(resizeFeedback.corner)
        Text(verbatim: String(format: "%.0f × %.0f", resizeFeedback.size.width, resizeFeedback.size.height))
          .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(AtlasPalette.ink)
          .padding(.horizontal, 9).padding(.vertical, 4).background(AtlasPalette.paper, in: Capsule(style: .circular))
          .overlay(Capsule(style: .circular).strokeBorder(AtlasPalette.gold)).fixedSize()
          .position(x: max(55, min(paneSize.width - 55, anchor.x - 34)),
                    y: max(14, min(paneSize.height - 14, anchor.y + 20)))
          .accessibilityIdentifier("canvas.resize.dimensions").allowsHitTesting(false).zIndex(12)
      }
      sceneOverlays(paneSize)
      lectureLayers(size: paneSize, coverage: coverage)
      if sketchBarOpen {
        CanvasSketchLiveOverlay(
          controller: sketchController,
          tool: sketchTool,
          style: sketchStyle, sketches: editableSketches, onReplace: replaceSketch, onReplaceGroup: replaceSketches,
          onInsertCopies: { if insertSketchCopies($0) { track(.duplicate, .canvas) } },
          holdingSpace: holdingSpace,
          allowsStylusEraser: true,
          flight: gestureCamera, base: camera,
          onWorldPoint: { screen in
            if sketchController.contactTool == .pen && cameraGlide.isRunning { interruptCameraGlide(save: false) }
            let active = gestureCamera.target ?? camera
            return CGPoint(x: (screen.x - active.x) / active.zoom, y: (screen.y - active.y) / active.zoom)
          },
          onEraseSweep: { from, to in
            let zoom = (gestureCamera.target ?? camera).zoom
            let near = sketchController.eraseCandidates(in: editableSketches, temporary: lecturing, from: from, to: to, zoom: zoom)
            return CanvasSketchController.eraseHits(in: near, from: from, to: to, zoom: zoom, size: sketchController.eraserSize)
          },
          onCommit: { element in
            appendClassroomMarks([element])
            if sketchTool != .pen && (element.isShape || element.isConnector) {
              activateSketchTool(.select)
              sketchController.selection.id = element.id
            }
          },
          onCommitErased: commitErasedInk,
          passScroll: { event in coordinates.surface?.scrollWheel(with: event) },
          passMagnify: { event in coordinates.surface?.magnify(with: event) }
        )
        .frame(width: paneSize.width, height: paneSize.height, alignment: .topLeading)
        .environment(\.classroomTelemetry, blackboard.enabled || lecturing ? classroomStats : nil)
        .zIndex(12.5)
      }
      if sketchBarOpen && !lecturing && !blackboard.enabled {
        CanvasSketchToolbar(
          tool: Binding(get: { sketchTool }, set: activateSketchTool),
          style: penBinding, selection: sketchController.selection, sketches: sketches, onReplace: replaceSketch,
          onClear: {
            update { try store.clearCanvasSketches() }
          },
          onCollapse: {
            withAnimation(AtlasMotion.surface(reduceMotion)) {
              sketchTool = .select
              sketchBarOpen = false
              sketchController.cancelActive()
              sketchController.stopLaser()
            }
          }, onDuplicate: { duplicateSketchSelection() }, penControls: penControls
        )
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .transition(AtlasMotion.surfaceTransition(reduceMotion, offsetY: 8))
        .zIndex(13.5)
      }
      meetingOverlays(paneSize)
    }
    .task(id: tileRequest) {
      guard !Task.isCancelled else { return }
      if navigationTiles.source != tileRequest.source && gestureCamera.usingBoardTiles { settleGestureCamera() }
      navigationTiles.select(tileRequest.source)
      guard tileRequest.source != nil, let map else { return }
      let frames = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, reserved($0)) })
      await navigationTiles.prepare(store: store, map: map, groups: regions, cards: boardCards, frames: frames,
        lanes: laneRegions, images: boardImages, flight: gestureCamera,
        viewport: tileRequest.viewport)
    }
    .overlay(alignment: .bottomLeading) { if !blackboard.enabled { canvasNotice } }
    .coordinateSpace(name: "atlas-region-map")
    .background {
      if blackboard.enabled { BlackboardPaper(flight: gestureCamera, camera: camera) }
      else { CanvasNavigationGround(flight: gestureCamera, base: camera, size: paneSize, prominent: entries.isEmpty) }
    }
    .background(AtlasPalette.cream)
    .clipped()
    .onAppear { canvasSize = paneSize; consumePageRequest() }
    .onChange(of: paneSize) { _, size in
      canvasSize = size
      consumePageRequest()
      if boardTour != nil { frameBoardTourStop() }
      else if presentationMode.wrappedValue { framePresentationStep() }
    }
  }

  private func sceneWorld(_ paneSize: CGSize, viewport: CGRect, coverage: CGRect, sourceSize: CGSize,
    onScreen: [MapEntry], mounted: Set<String>, overlappingReader: String?,
    papers: EdgePapers, lines: [Connection], spotlight: Set<String>?
  ) -> some View {
    ZStack(alignment: .topLeading) {
      Group {
        if !lines.isEmpty { edgeLayer(coverage, papers: papers, lines: lines) }
        if !blackboard.enabled && !boardCards.isEmpty {
          if !boardParents.isEmpty { boardBranches(onScreen) }
          boardHighlights()
        }
        if let diff = canvasDiffPreview {
          CanvasOrganizationOverlay(
            preview: diff,
            entries: onScreen,
            zoom: camera.zoom,
            origin: CGPoint(x: camera.x, y: camera.y),
            frameForEntry: frame,
            onFocusEdit: { id in
              withAnimation(AtlasMotion.micro(reduceMotion)) {
                canvasDiffPreview?.focusedEditID = (canvasDiffPreview?.focusedEditID == id ? nil : id)
              }
            }
          )
          .zIndex(7)
          .transition(.opacity)
        }
        if let inspected, relationReturn == nil, !holdingSpace,
          let label = lines.first(where: { $0.id == inspected.id })?.labelPoint {
          let offset: CGFloat = label.y > paneSize.height / 2 ? -94 : 94
          let anchor = CGRect(x: label.x, y: label.y + offset, width: 0, height: 0)
          edgeInspector(inspected)
            .position(CanvasDirectConnectGeometry.clampedPopoverCenter(between: anchor, and: anchor,
              popoverSize: CGSize(width: 352, height: 190), in: paneSize))
            .zIndex(12)
        }
        if !presentationMode.wrappedValue, !camera.distant, canvasDiffPreview == nil, !holdingSpace,
          selection.count <= 1, selectedRegions.isEmpty, drag == .zero, regionDrag == .zero
        {
          if let handleEntryID = directConnectDrag?.sourceEntryID
              ?? connectFrom ?? hoveredConnectEntry ?? hoveredEntry ?? selection.first,
            let handleEntry = onScreen.first(where: { $0.id == handleEntryID })
          {
            IdleCanvasControl(flight: gestureCamera) {
              CanvasDirectConnectHandles(
              entry: handleEntry,
              rect: frame(handleEntry),
              drag: directConnectDrag,
              canvasPoint: { coordinates.surface?.convert($0, from: nil) ?? $0 },
              acceptsHover: { acceptsCardHover },
              onHandleHover: { inside in
                guard acceptsCardHover else { return }
                if inside { hoveredConnectEntry = handleEntry.id }
                else if hoveredConnectEntry == handleEntry.id { hoveredConnectEntry = nil }
              },
              onDragChanged: { side, point in
                handleDirectConnectChanged(source: handleEntry, side: side, point: point, onScreen: onScreen)
              },
              onDragEnded: { _, point in
                handleDirectConnectEnded(source: handleEntry, point: point, onScreen: onScreen)
              }
              )
            }.zIndex(10)
          }
          if directConnectDrag != nil {
            CanvasDirectConnectOverlay(
              drag: directConnectDrag,
              entries: onScreen,
              frameForEntry: frame
            )
            .zIndex(9)
          }

        }
      }
      ForEach(onScreen.filter { $0.id != inlineWidgetCard?.id }) { e in
        let match = spotlight?.contains(e.id)
        if let page = e.page {
          pagePaper(e, page, live: mounted.contains(e.id), spotlight: match)
            .opacity(match == nil ? threadOpacity(e.id) : 1)
            .saturation(match == nil && threadOpacity(e.id) < 1 ? 0.25 : 1)
        }
        else if let source = searchVisit?.pdf ?? inlineWholePDF, source.entrance?.id == e.id {
          let rect = frame(e)
          CanvasPDFSourceSheet(source: source, store: store, returnLabel: nil, close: searchVisit?.pdf != nil ? returnFromSearch : returnFromSource)
            .frame(width: sourceSize.width, height: sourceSize.height)
            .paperSheet().boardSpotlight(match).offset(x: rect.minX, y: rect.minY).zIndex(6)
        } else {
          placedCard(e, mounted: mounted.contains(e.id), overlaps: overlappingReader == e.id, spotlight: match)
        }
      }
      if !presentationMode.wrappedValue, !camera.distant, !holdingSpace, canvasDiffPreview == nil {
        ForEach(onScreen.filter { entry in
          foldedThreads.contains(entry.id) || entry.id == hoveredEntry || selection.contains(entry.id)
        }) { e in
          if e.board == nil { threadActions(e, in: viewport).zIndex(9.5) }
        }
      }
      if let e = visitingPage, let page = e.page {
        pagePaper(e, page, live: true, spotlight: spotlight?.contains(e.id)).zIndex(5)
      }
      if let source = inlineMarkdown, let id = source.entrance?.id,
         let target = onScreen.first(where: { $0.id == id }) {
        let rect = frame(target)
        markdownSourceView(source)
          .id(source.id).frame(width: sourceSize.width, height: sourceSize.height)
          .paperSheet().boardSpotlight(spotlight?.contains(id)).offset(x: rect.minX, y: rect.minY).zIndex(6)
      }
      if camera.overview, let place = camera.readingPlace {
        let rect = place.worldRect
        let box = RoundedRectangle(cornerRadius: 8, style: .continuous)
        box
          .fill(AtlasPalette.blueInk.opacity(0.045))
          .overlay {
            box.stroke(
              AtlasPalette.blueInk.opacity(0.68),
              style: StrokeStyle(lineWidth: 1.25, dash: [6, 4])
            )
          }
          .frame(width: rect.width * camera.zoom, height: rect.height * camera.zoom)
          .overlay(alignment: .topLeading) {
            Text(AtlasL10n.Canvas.阅读位置)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(AtlasPalette.blueInk)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(AtlasPalette.paper.opacity(0.96), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.blueInk.opacity(0.35), lineWidth: 0.8) }
              .shadow(color: Color.brown.opacity(0.08), radius: 2, y: 1)
              .fixedSize()
              .offset(x: 8, y: -12)
          }
          .offset(x: camera.x + rect.minX * camera.zoom, y: camera.y + rect.minY * camera.zoom)
          .allowsHitTesting(false).zIndex(4)
      }
      if camera.distant, organizationVisit != nil {
        ForEach(chosen) { entry in
          Circle().stroke(AtlasPalette.blueInk, lineWidth: 2).frame(width: 12, height: 12)
            .position(x: camera.x + (entry.x + DistantCanvas.cardSize.width / 2) * camera.zoom,
                      y: camera.y + (entry.y + DistantCanvas.cardSize.height / 2) * camera.zoom)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
    }
  }

  @ViewBuilder private func sceneOverlays(_ paneSize: CGSize) -> some View {
    if selectedRegions.count >= 2 && selection.isEmpty {
      if !presentationMode.wrappedValue, boardTour == nil, boardReview == nil, reviewTarget == nil, drag == .zero, regionDrag == .zero,
        !holdingSpace, resizeID == nil, resizeRegion == nil, marquee == nil, directConnectDrag == nil,
        canvasDiffPreview == nil, pendingGlideTarget == nil {
        IdleCanvasControl(flight: gestureCamera) { alignmentBar(in: paneSize) }.zIndex(11)
      }
    } else if selection.count <= 1, inspected == nil, reviewTarget == nil, !holdingSpace, pendingGlideTarget == nil,
      drag == .zero, directConnectDrag == nil, canvasDiffPreview == nil,
      boardReview == nil, editingRegion == nil,
      let entry = chosen.first(where: { frame($0).intersects(CGRect(origin: .zero, size: paneSize)) }) {
      microBar(near: frame(entry), in: paneSize)
    } else if inspected == nil, reviewTarget == nil, chosen.isEmpty, editingRegion == nil, let id = selectedRegions.first,
      let region = regionTree.regions[id], regionFrame(region).intersects(CGRect(origin: .zero, size: paneSize)) {
      microBar(near: regionFrame(region), in: paneSize)
    }
    if let boardReview {
      AtlasPalette.railInk.opacity(0.08).allowsHitTesting(false).accessibilityHidden(true)
        .frame(width: paneSize.width, height: paneSize.height).zIndex(11)
      BoardReviewPanel(plan: boardReview, selected: $boardSelected, focus: focusBoardChange,
        cancel: closeBoardReview, apply: applyBoardReview, error: boardError,
        options: boardReviewOptions, separateCanvas: !boardReview.synchronizing && reviewedProposalID == nil ? $separateCanvas : nil, working: boardWorking != nil,
        maxChangeListHeight: max(96, min(460, paneSize.height - 244)))
        .padding(.top, 46).padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .zIndex(12)
    } else if boardWorking != nil {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(AtlasL10n.Canvas.正在提取画板结构)
        Button(AtlasL10n.Canvas.取消) { boardWorking?.cancel(); boardWorking = nil }.buttonStyle(AtlasChipButtonStyle())
      }.padding(10).paperSheet().padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .zIndex(12)
    }
    if let r = marquee {
      Rectangle().fill(AtlasPalette.line.opacity(0.14)).border(AtlasPalette.blueInk).frame(
        width: r.width, height: r.height
      ).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
    }
    if !blackboard.enabled && !presentationMode.wrappedValue && map != nil && entries.isEmpty && regions.isEmpty && question?.referenceID == nil {
      emptyCanvas
    }
    if !presentationMode.wrappedValue && collecting {
      HStack(spacing: 10) {
        Text(AtlasL10n.Canvas.在PDF)
          .font(.system(size: 12.5))
        Button(AtlasL10n.Canvas.返回问题) { collectingFor = nil; questionFocus = UUID() }
          .buttonStyle(PaperButton(primary: true, compact: true))
      }.padding(.horizontal, 14).padding(.vertical, 9).paperSheet(cornerRadius: 10, elevated: true).padding(12).zIndex(12)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
    } else if !presentationMode.wrappedValue, let draft = question, relationReturn == nil, !entries.isEmpty || !regions.isEmpty || draft.referenceID != nil {
      if let origin = draft.sourcePlacementID, let source = entries.first(where: { $0.id == origin }), showsEntrance(origin) {
        let from = frame(source)
        let to = composerOrigin(draft, in: paneSize)
        Path { path in
          let start = CGPoint(x: to.x >= from.midX ? from.maxX : from.minX, y: from.minY + min(54, from.height / 2))
          let end = CGPoint(x: to.x >= from.midX ? to.x : to.x + CameraPose.composerWidth(in: paneSize), y: to.y + 40)
          path.move(to: start)
          path.addCurve(to: end, control1: CGPoint(x: (start.x + end.x) / 2, y: start.y),
            control2: CGPoint(x: (start.x + end.x) / 2, y: end.y))
        }
        .stroke(AtlasPalette.umber.opacity(0.65), style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
        .allowsHitTesting(false).zIndex(11)
      }
      questionPanel(draft).id(draft.id)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        .offset(
        x: composerOrigin(draft, in: paneSize).x,
        y: composerOrigin(draft, in: paneSize).y
      ).zIndex(12)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
    }
  }

  private var mapViewport: some View {
    GeometryReader { proxy in
      let matches = spotlightMatches
      scene(proxy.size, spotlight: neighborhood?.includedIDs ?? (spotlightActive ? Set(matches) : nil))
        .overlay(alignment: .bottom) {
      if canvasDiffPreview != nil {
        CanvasOrganizationControlBar(
          preview: Binding(
            get: { canvasDiffPreview! },
            set: { canvasDiffPreview = $0 }
          ),
          onReturnToDesk: {
            reopenOrganizationPlanID = canvasDiffPreview?.plan.id
            canvasDiffPreview = nil
            showingOrganization.wrappedValue = true
          },
          onAbandon: abandonCanvasDiffPreview,
          onApply: applyCanvasDiffPreview
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 52)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
      }
    }
    .overlay(alignment: .bottomLeading) {
          if showsFloatingHint, let activeHint, activeHint != .theme {
            hintNote(activeHint)
              .padding(.leading, 12)
              .padding(.bottom, 52)
              .transition(AtlasMotion.surfaceTransition(reduceMotion))
          }
        }
        .overlay(alignment: .topLeading) { if !blackboard.enabled && !presentationMode.wrappedValue { contextCapsule.padding(8) } }
        .overlay(alignment: .topTrailing) {
          ZStack(alignment: .topTrailing) {
            cardRelationsAnchor
            if !blackboard.enabled, !presentationMode.wrappedValue, boardTour == nil, !s.boardReviewHubOpen,
              canvasDiffPreview == nil, !entries.isEmpty || !regions.isEmpty {
              boardStudioCapsule.padding(8)
            }
          }
        }
        .overlay(alignment: .top) {
          if let neighborhood {
            neighborhoodPill(neighborhood).padding(.top, 46)
          } else if showsSpotlight {
            BoardSpotlightBar(filter: $spotlightFilter, keywordFocused: $spotlightKeywordFocused,
              count: matches.count, tags: BoardSpotlightFilter.customTags(in: entries),
              lockedCount: lockedCardIDs.count, clozeCount: spotlightClozeCount, step: stepSpotlight)
              .padding(.horizontal, 12).padding(.top, (canOpenOutline && (!entries.isEmpty || !regions.isEmpty)) || focusedThread != nil || hasReturn ? 46 : 8)
          }
        }
        .overlay { classroomWelcome }
        .overlay(alignment: .top) {
          if showingEraserTip {
            Text(AtlasL10n.Classroom.eraserTip).font(.callout).foregroundStyle(AtlasPalette.ink)
              .padding(.horizontal, 12).padding(.vertical, 6).paperSheet(cornerRadius: 12, elevated: true)
              .padding(.top, 60).allowsHitTesting(false)
              .task {
                do { try await Task.sleep(for: .milliseconds(2500)) } catch { return }
                showingEraserTip = false
              }
          }
        }
        .overlay(alignment: .top) { classroomHeader }
        .overlay(alignment: .bottomLeading) {
          VStack(alignment: .leading, spacing: 8) {
            if blackboard.enabled {
              canvasNotice
              BlackboardCountdownPill(countdown: countdown) { controlTimer($0, source: .hud) }
            }
            ProblemRecognitionProgress(recognition: s.problemRecognition)
          }.padding(.leading, 12).padding(.bottom, 58)
        }
        .overlayPreferenceValue(LecturePinAnchor.self) { pin in
          if lecturing, let ai = presenter?.assistant, let stop = playback.current {
            LectureCircleOverlay(ai: ai, stop: stop, pin: pin, render: circleImages)
          }
        }
        .overlay(alignment: .bottomLeading) { if blackboard.enabled { blackboardZoomReset } }
        .overlay(alignment: .bottom) {
          if let tour = navigationTour, !blackboard.enabled || !tour.route.stops.isEmpty {
            BoardPresentationHUD(tour: tour, blackboardMode: blackboard.enabled, taughtStops: taughtStops,
              targetAvailable: tour.current.flatMap { tourBounds(for: $0.targetKind) } != nil,
              selectionAvailable: selectedTourTarget != nil,
              appendFrame: appendLectureFrame,
              error: tourError,
              step: { direction in
                if boardTour != nil { stepLesson(direction, source: .hud) }
                else if let i = direction.index(after: tour.index, count: tour.route.stops.count) {
                  jumpToQuestion(tour.route.stops[i].id)
                }
              }, select: jumpToQuestion, goBack: teachingBackStack.isEmpty ? nil : restoreTeachingPosition, showNotes: showTourNotes, presenterOpen: presenter != nil,
              appendViewport: appendTourViewport, appendSelection: appendTourSelection,
              change: changeTourRoute, reset: resetTourRoute,
              toggleFullScreen: {
                coordinates.surface?.window?.toggleFullScreen(nil)
              },
              close: finishBoardTour, toggleGrid: toggleTourGrid, popoverChanged: { tourPopoverOpen = $0 })
              .offset(x: usableWritingRect.midX - canvasSize.width / 2)
              .transition(AtlasMotion.surfaceTransition(reduceMotion))
          }
        }
        .overlay(alignment: .bottom) {
          if showsBoardBatchToolbar {
            boardBatchToolbar()
              .padding(.horizontal, 8).padding(.bottom, 8)
          }
        }
        .overlay(alignment: .bottomTrailing) {
          if !presentationMode.wrappedValue {
            VStack(alignment: .trailing, spacing: 8) {
              if unresolvedReviewCount > 0, !meetingReview {
                reviewSummary
              }
              if s.boardMinimapVisible, boardTour == nil, canvasDiffPreview == nil {
                miniMapView(proxy.size)
                  .transition(AtlasMotion.surfaceTransition(reduceMotion, offsetY: 6))
              }
              if !blackboard.enabled { navigationControls(proxy.size) }
            }
            .padding(8)
            .padding(.bottom, showsBoardBatchToolbar && proxy.size.width < 860 ? (proxy.size.width < 520 ? 62 : 38) : 0)
            .animation(AtlasMotion.surface(reduceMotion), value: s.boardMinimapVisible)
          }
        }
    }
  }

  func startOneClickClass(source: ClassroomTelemetry.Source = .topbar) {
    s.perform {
      try changeBlackboard(.init(true))
      dismissedBlackboardWelcome = false
      if !problems.isEmpty && !lecturing { startBoardTour(byRegion: false) }
      // beginPresentation resets the current tool, so choose the pen last.
      choosePen(1)
      track(.enter, source)
    }
  }

  func closeClassroomSketch() {
    sketchController.eraserHold = nil
    sketchController.cancelActive()
    sketchController.stopLaser()
    sketchTool = .select
    sketchBarOpen = false
  }

  func endOneClickClass(source: ClassroomTelemetry.Source = .topbar, showSummary: Bool = false) {
    guard blackboard.enabled else { return }
    if showSummary, let lessonSession {
      let summary = EndOfClassSummary(lesson: lessonSession, ownership: problemOwnership,
        marks: sketches + scratch, stop: navigationTour?.current)
      if summary.hasWork {
        presenterWasVisible = presenter?.isVisible == true
        endSummary = summary
        presenter?.orderOut(nil)
        return
      }
    }
    presenter?.closeSource = source
    presenter?.close()
    if s.studentStage.isOpen { classroomAction(.closeStage, source: source) }
    if countdown.active { controlTimer(.closeTimer, source: source) }
    if lecturing { finishBoardTour() } // Checkpoints scratchpad ink before restoring the map.
    presentationMode.wrappedValue = false
    s.perform {
      try changeBlackboard(.init(false))
      closeClassroomSketch()
      endSummary = nil
      track(.exit, source)
    }
  }

  private var mapScenePanels: some View {
    mapViewport.overlay {
      if showsTourGrid, let tour = boardTour {
        BoardPresentationGridOverlay(tour: tour, focus: tourGridFocus, columns: tourGridColumns,
          preview: tourPreview, close: toggleTourGrid) { id in
          selectTourStop(id)
          tourGridOpen = false
        }
      }
    }
    .onChange(of: boardTour == nil) { _, ended in
      if ended { tourGridOpen = false; tourPopoverOpen = false } else { clearNeighborhood() }
    }
    .onChange(of: store.canvasID) { _, _ in
      clearNeighborhood()
      connections = nil
      update()
    }
    .onAppear {
      refreshWidgetPlugins()
      s.perform {
        foldedThreads = Set(try store.readViewState([String].self, key: "map.folded-follow-ups") ?? [])
        try reloadReviewMarks()
      }
      update()
      s.perform {
        resumedReaders = Set(try store.readViewState([String].self, key: "map.resumed-readers") ?? [])
        sourceHighlights =
          try store.readViewState([String: PDFAnchor].self, key: "map.source-highlights") ?? [:]
        let storedPins = try store.readViewState([String: String].self, key: "map.pdf-versions")
        // Earlier releases stored explicit historical versions with their last highlighted anchor.
        let pins = storedPins ?? sourceHighlights.mapValues(\.versionID)
        pinnedPDFs = pins.compactMapValues { try? store.pdfInfo(versionID: $0) }
        if storedPins == nil { try store.saveViewState(pins, key: "map.pdf-versions") }
        documentVisits = try store.readViewState([String].self, key: "map.document-visits")
          ?? store.readViewState([String].self, key: "map.pdf-visits") ?? []
        shownRuns = try store.readViewState([String: String].self, key: "map.shown-runs") ?? [:]
        let savedCamera = try store.readViewState(MapCamera.self, key: "map.camera")
        if let savedCamera {
          camera = savedCamera
        } else if entries.isEmpty && regions.isEmpty {
          camera = MapCamera(x: 16, y: 24, zoom: 1.0)
        } else {
          camera = MapCamera()
        }
        if blackboard.enabled && blackboard.zoomLocked { camera.zoom = 1; camera.overview = false }
        consumePageRequest()
      }
      if entries.isEmpty, regions.isEmpty { question = drafts.first { $0.referenceID == nil } }
      if isVisible { consumeWorkbenchHighlight() }
      locateRequestedRun()
      locateRelationEntrance()
      consumeAssistantDestination()
      consumeBoardAssistantRequest()
      consumeCanvasJump()
      consumeDailyJournal()
    }
    .sheet(item: $endSummary) { summary in
      EndOfClassSheet(summary: summary, store: store,
        journal: StudentJournal(defaults: s.defaults, workspace: store.workspaceID, canvas: store.canvasID),
        exported: { track(.export, .bar, .pdf) },
        finish: { endOneClickClass(source: .bar, showSummary: false) },
        onResumeClass: {
          endSummary = nil
          if presenterWasVisible { presenter?.orderFront(nil) }
        })
        .interactiveDismissDisabled()
    }
    .sheet(item: $synthesisPrompt, onDismiss: focusLayout) { prompt in
      BoardSynthesisPromptSheet(prompt: prompt, cancel: { synthesisPrompt = nil }) { question in
        synthesisPrompt = nil
        synthesize(.brief, sourceIDs: prompt.sourceIDs, question: question, replacing: prompt.cardID)
      }
    }
    .sheet(item: $plotRequest, onDismiss: focusLayout) { request in
      BlackboardFunctionPlotSheet { insertFunctionPlot($0, request: request) }
    }
    .sheet(isPresented: $showClassroomGuide, onDismiss: finishClassroomGuide) {
      BlackboardGuideSheet { pendingClassroomAction = $0 }
    }
    .confirmationDialog(AtlasL10n.Classroom.confirm, isPresented: $confirmClearScratch, titleVisibility: .visible) {
      Button(AtlasL10n.Classroom.clear, role: .destructive) { if lecturing { clearScratch() } }
      Button(AtlasL10n.Common.cancel, role: .cancel) {}
    } message: { Text(AtlasL10n.Classroom.consequence) }
    .sheet(isPresented: $s.boardTemplatePicker, onDismiss: focusLayout) {
      BoardTemplatePickerSheet(canFillCurrent: entries.isEmpty && regions.isEmpty, availableHeight: canvasSize.height,
        create: createTemplateBoard)
    }
    .sheet(isPresented: $outlineOpen, onDismiss: focusLayout) {
      boardOutlineSheet
    }
    .sheet(isPresented: $phoneShare) {
      BoardLANShareSheet(session: s, store: store,
        center: worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)))
    }
    .sheet(isPresented: $s.shareBoard) {
      BoardShareSheet(store: store, selectedRegions: selectedRegions, initialFormat: s.shareFormat,
        viewport: CGRect(x: -camera.x / camera.zoom, y: -camera.y / camera.zoom,
          width: canvasSize.width / camera.zoom, height: canvasSize.height / camera.zoom), zoom: camera.zoom)
        .environmentObject(s)
    }
    .sheet(item: $boardDetail, onDismiss: {
      boardImageLightbox.dismiss(restoreFocus: false)
      boardMediaTheater.dismiss(restoreFocus: false)
      boardDetailLinkUnavailable = false
      if let jump = pendingAtlasJump {
        pendingAtlasJump = nil
        openAtlasJump(jump.query, from: jump.source)
      }
    }) { request in
      if let card = boardCards[request.entry.target] {
        let detail = { (image: NSImage?) in
          BoardCardDetail(store: store, entry: request.entry, card: card, image: image,
            startsEditing: request.editing, close: { boardDetail = nil; focusLayout() },
            openImage: { image, edit in
              openBoardImage(request.entry, title: card.title, preview: image, editInDetail: edit)
            }) { title, body, tags in
            try store.editBoardCard(request.entry, title: title, body: body, tags: tags)
            update()
          }
          .environment(\.boardInlineLinkHandler, { openBoardInlineLink($0, fromDetail: true) })
          .environment(\.boardInlineAISettings, { s.settingsSection = .models; detailModelSettings = true })
          .sheet(isPresented: $detailModelSettings) { SettingsCenterView().environmentObject(s) }
          .alert(AtlasL10n.Media.unavailable, isPresented: $boardDetailLinkUnavailable) {
            Button(AtlasL10n.Navigation.好, role: .cancel) {}
          }
        }
        if let hash = request.entry.board?.imageAsset {
          BoardImageCard(hash: hash, store: store, cache: boardImages, content: detail)
        } else { detail(nil) }
      }
    }
    .sheet(item: $activeWidgetCard, onDismiss: { focusLayout() }) { card in
      PluginWidgetStageSheet(card: card, store: store, focusTarget: highlightWidget)
        .id(card.modeOverride)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshWidgetPlugins()
      invalidateReviewHub()
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLocalPluginsChanged)) { _ in
      refreshWidgetPlugins()
      invalidateReviewHub()
    }
    .dropDestination(for: URL.self) { urls, point in
      guard !urls.isEmpty, urls.allSatisfy(CanvasPasteboard.droppedURL) else { return false }
      addFiles(urls, at: worldPoint(point))
      return true
    }
  }

  private var mapSceneVisibility: some View {
    mapScenePanels
    .onChange(of: action.wrappedValue, initial: true) { _, next in
      guard next != nil else { return }
      action.wrappedValue = nil
      switch next {
      case .ask: if entries.isEmpty && regions.isEmpty { questionFocus = UUID() } else { compose() }
      case .material: chooseMaterial()
      case .card: createWriting(.markdown)
      case nil: break
      }
    }
    .onChange(of: s.boardAssistantRequest?.id) { _, _ in consumeBoardAssistantRequest() }
    .onChange(of: relationVisit.wrappedValue?.id) { _, _ in locateRelationEntrance() }
    .onChange(of: s.assistantShown) { _, shown in
      if shown {
        let visibleSource = inlineMarkdown?.entrance ?? (searchVisit?.pdf ?? inlineWholePDF)?.entrance
        s.assistantSelectedEntrances = visibleSource.map { [$0.id] } ?? Set(selection)
        s.assistantVisibleRuns = locatedEntryID.flatMap { id in taskRunID.map { [id: $0] } } ?? [:]
      }
    }
    .onChange(of: isVisible) { _, shown in
      if shown {
        update()
        consumeWorkbenchHighlight()
        consumeCanvasJump()
        consumeDailyJournal()
      } else {
        s.boardReviewHubOpen = false
        inlineWidgetCard = nil
        flushQuestion()
        interruptCameraGlide(save: false)
        settleGestureCamera()
        persist()
      }
    }
  }

  private func stageVisibilityChanged(_ open: Bool) {
    if !open, s.store === store { classroomStats.record(.closeStage, stageCloseSource) }
  }

  private var mapSceneState: some View {
    mapSceneVisibility
    .onReceive(s.studentStage.$isOpen.dropFirst(), perform: stageVisibilityChanged)
    .onChange(of: s.oneClickClassRequest) { _, _ in
      guard isVisible, s.store === store else { return }
      if blackboard.enabled { endOneClickClass() } else { startOneClickClass() }
    }
    .onChange(of: s.presentationRequest) { _, _ in if isVisible { togglePresentation() } }
    .onChange(of: s.dailyJournalRequest) { _, _ in consumeDailyJournal() }
    .onChange(of: s.neighborhoodRequest) { _, _ in if isVisible { toggleNeighborhood() } }
    .onChange(of: showsSpotlight) { _, shown in if shown { clearNeighborhood() } }
    .onChange(of: s.boardTourRequest) { _, _ in if isVisible { toggleBoardTour() } }
    .onChange(of: s.assistantArrival?.id) { _, _ in arriveAtAssistantEdit() }
    .onChange(of: s.assistantDestination) { _, _ in consumeAssistantDestination() }
    .onChange(of: requestedRun.wrappedValue) { _, _ in locateRequestedRun() }
    .onChange(of: s.pageToPlace?.id, initial: true) { _, _ in
      consumePageRequest()
    }
    .onChange(of: s.submittedCanvasDraft) { _, id in
      if let draft = question, id == draft.id {
        question = nil
        latestBranch = s.submittedCanvasTurn
        update()
        if let turn = latestBranch,
          let placed = entries.first(where: { $0.target == turn }) {
          followUpLaunched(from: draft.sourcePlacementID, to: placed.id)
          focusedReader = placed.id
          answerRoomBatch[placed.id] = try? store.latestCanvasEditID()
          selection = [placed.id]
          if let source = entries.first(where: { $0.id == draft.sourcePlacementID }) {
            twoShot(from: source, to: reserved(placed))
            triggerBranchDrawIn(targetID: placed.id)
          } else {
            revealWork(reserved(placed))
          }
        }
      }
    }
    .onChange(of: s.runs.map(\.turnID)) { _, _ in update() }
    .onChange(of: s.runs.map { $0.id + ":" + $0.status.rawValue }, initial: true) { _, _ in
      syncBackgroundCompletions()
    }
  }

  private var mapSceneUpdates: some View {
    mapSceneState
    .onReceive(NotificationCenter.default.publisher(for: .atlasWritingChanged).receive(on: RunLoop.main)) { note in
      guard note.object as? String == store.workspaceID, let id = note.userInfo?["itemID"] as? String else { return }
      s.perform {
        let item = try store.writing(id: id)
        let old = writings[id]
        if old?.currentVersionID != item.currentVersionID || (old?.draft == nil) != (item.draft == nil) ||
          note.userInfo?["entranceVersionChanged"] as? Bool == true {
          writingFragments.merge(try store.writingFragments(document: id)) { _, new in new }
          writingLabels.merge(try store.writingCardVersions(document: id)) { _, new in new }
        }
        if writings[id]?.displayTitle != item.displayTitle { snapshotID = UUID() }
        writings[id] = item
        refreshCompactHeights(for: id)
        invalidateReviewHub()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { note in
      guard store.sharesWorkspace(with: note.object as? AtlasStore) else { return }
      s.perform {
        s.canvasViews = try store.canvasViews()
        if let method = note.userInfo?["method"] as? String, method.hasPrefix("inquiry.") {
          shownRuns = try store.readViewState([String: String].self, key: "map.shown-runs") ?? [:]
        }
      }
      // A committed delete can arrive while this canvas is still mounted.
      // Never refresh the old view or checkpoint it after its row is gone.
      if !s.canvasViews.contains(where: { $0.id == store.canvasID }) {
        if s.store?.canvasID == store.canvasID {
          presentationMode.wrappedValue = false
          s.boardTourActive = false
          s.perform { try s.switchCanvas(store.activeCanvasID()) }
        }
        return
      }
      if let id = note.userInfo?["focusCanvas"] as? String, store.canvasID != id {
        presentationMode.wrappedValue = false
        s.perform { try s.switchCanvas(id, jump: (note.userInfo?["focusBoard"] as? String).map(Session.CanvasJump.board)) }
        coordinates.surface?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return
      }
      handleTourCommit(note, watcher: tourHotWatcher)
      if lecturing, note.userInfo?["method"] as? String == "board.sketch" {
        s.perform {
          let latest = try scratchpad.snapshot()
          if latest.strokes != scratch { resetScratch(latest) }
        }
      }
      if note.userInfo?["method"] as? String == "board.mark-resolve" {
        s.perform { try reloadReviewMarks() }
      } else { update() }
      if let id = note.userInfo?["focusBoard"] as? String, !presentationMode.wrappedValue {
        s.area = .overview
        if let window = coordinates.surface?.window {
          window.makeKeyAndOrderFront(nil)
          NSApp.activate()
        }
        setThreadFocus(nil)
        fitDesignBoard(id)
      }
    }
    .onChange(of: wholeLibraryReview) { _, _ in s.perform { try reloadReviewMarks() } }
    .onChange(of: trackingCardDrag) { _, active in
      if !active && snapMonitor != nil { clearSnap() }
    }
    .onChange(of: cameraPose(camera)) { _, _ in cancelSnap() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
      if let window = note.object as? NSWindow, window === coordinates.surface?.window { cancelSnap() }
    }
    .onChange(of: camera.zoom) { _, zoom in
      if zoom < 0.45 { inlineWidgetCard = nil }
    }
    .onChange(of: activeWidgetCard?.id) { _, id in
      if id != nil { inlineWidgetCard = nil }
    }
    .onChange(of: presentationMode.wrappedValue) { _, showing in
      if showing { clearNeighborhood(); closeSpotlight() } else { restorePresentation() }
    }
    .onChange(of: spotlightOpen.wrappedValue) { _, open in if !open { resetSpotlight() } }
    .onChange(of: spotlightFilter) { _, _ in spotlightCursor = nil }
    .onChange(of: spotlightActive) { _, active in
      if active, gestureCamera.usingBoardTiles { settleGestureCamera() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasWidgetOpenRequested)) { note in
      guard s.store === store, let canvas = note.object as? AtlasStore, store.sharesWorkspace(with: canvas) else { return }
      let mode = note.userInfo?["mode"] as? String
      inlineWidgetCard = nil
      presentationMode.wrappedValue = false
      restorePresentation()
      coordinates.surface?.window?.makeKeyAndOrderFront(nil)
      NSApp.activate()
      if note.userInfo?["presentation"] as? String == "workspace" {
        activeWidgetCard = nil
        s.refreshSidebarPlugins()
        s.handleWorkspaceOpen(note)
        return
      }
      guard let id = note.userInfo?["card"] as? String else { return }
      if canvas.canvasID == store.canvasID {
        openRequestedWidget(id, mode: mode)
      } else {
        s.perform { try s.switchCanvas(canvas.canvasID, jump: .widget(id, mode)) }
      }
    }
  }

  private var mapScene: some View {
    mapSceneUpdates
    .task(id: lessonSession?.id) {
      guard let id = lessonSession?.id else { return }
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
        guard endSummary == nil, var current = lessonSession, current.id == id else { return }
        current.checkpoint()
        lessonSession = current
        s.perform { try store.saveLessonSession(current) }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLifecycleChanged)) { note in
      if store.sharesWorkspace(with: note.object as? AtlasStore) { update { try reloadReviewMarks() } }
    }
    .onDisappear {
      connectionIndexTask?.cancel()
      connectionIndexTask = nil
      clearNeighborhood()
      clearSnap()
      finishLessonSession()
      countdown.close()
      tourHotWatcher.stop()
      presenter?.close()
      navigationTiles.select(nil)
      inlineWidgetCard = nil
      widgetHighlightTask?.cancel()
      highlightedWidgetCardID = nil
      boardWorking?.cancel()
      synthesis?.cancel()
      flushQuestion()
      interruptCameraGlide(save: false)
      arrivalTask?.cancel()
      branchRevealTask?.cancel()
      trial.stop()
      hydrationIdle.cancel()
      settleGestureCamera()
      gestureCamera.frozenReaders = nil
      previews.clear()
      paintSave.cancel()
      if s.store?.canvasID != store.canvasID {
        saveCamera(gestureCamera.target ?? camera)
      } else { persist() }
    }
  }

  var body: some View {
    mapScene
      .background {
        if isVisible, map != nil, canvasSize.width > 0, canvasSize.height > 0 {
          StudentStageSync(stage: s.studentStage, project: { studentStageSnapshot }, publish: syncStudentStage)
        }
      }
      .onReceive(s.liveCanvas) { receive in receive(self) }
      .onDisappear {
        boardImageLightbox.dismiss(restoreFocus: false)
        stopBoardMedia()
      }
      .onChange(of: isVisible) { _, visible in
        if !visible {
          presenter?.close()
          boardImageLightbox.dismiss(restoreFocus: false)
          stopBoardMedia()
        }
      }
      .environment(\.canvasPreviews, previews)
      .environment(\.canvasTextCoordinates, coordinates)
      .environment(\.boardInlineLinkHandler, { openBoardInlineLink($0) })
      .onChange(of: focusedReader) { _, id in
        if let id { newlyCompletedEntries.remove(id) }
        guard let id, let e = entries.first(where: { $0.id == id }), file(e) != nil || item(e)?.kind == .markdown else { return }
        rememberDocumentVisit(id)
      }
      .sheet(isPresented: showingOrganization, onDismiss: { reopenOrganizationPlanID = nil; finishOrganization() }) {
        let members = selectedRegions.isEmpty ? [] : entries.filter {
          regionTree.belongsToSelection($0.regionID, selected: selectedRegions)
        }.map(\.id)
        let visit = locatedEntryID.flatMap { id in taskRunID.map { [id: $0] } } ?? [:]
        OrganizationDesk.workspace(s, store: store, placements: Set(selection).union(members),
          regions: selectedRegions, displayedRuns: visit, initialPlanID: reopenOrganizationPlanID,
          showOnCanvas: {
            organizationLocation = $0
            showingOrganization.wrappedValue = false
          },
          previewOnCanvas: { plan, picked in
            showingOrganization.wrappedValue = false
            startCanvasDiffPreview(plan, picked: picked)
          }
        ) { reference, source in
          organizationQuestion = (reference, source)
          showingOrganization.wrappedValue = false
        }
      }
      .sheet(isPresented: canvasSearch, onDismiss: { fullSearchSeed = ""; finishSearch() }) {
        AtlasSearchPanel(
          store: store, profile: s.profile, onOpen: { searchAction = .read($0) },
          onAsk: { searchAction = .ask($0) }, allowsRelationQuestion: true, initialQuery: fullSearchSeed
        ).environmentObject(s)
      }
      .overlay(alignment: .trailing) { reviewHubOverlay }
      .overlay(alignment: .top) { paletteOverlay }
      .overlay { quickCaptureOverlay }
      .overlay { if tableKanbanOpen { tableKanbanView.id(store.canvasID) } }
      .overlay { lensOverlay }
      .onChange(of: s.recallRequest) { _, _ in if isVisible { openLens(.recall) } }
      .onChange(of: s.graphRequest) { _, _ in if isVisible { openLens(.graph) } }
      .onChange(of: s.tableKanbanRequest) { _, _ in if isVisible { toggleTableKanban() } }

      .sheet(item: $quickReader, onDismiss: finishReader) { target in
        CanvasQuickReader {
          quickReadingContent(target)
        }
      }
      .sheet(item: $versionChoice) { choice in
        VStack(alignment: .leading, spacing: 10) {
          Text(AtlasL10n.Canvas.此卡片显示的PDF版本).font(.system(size: 16, weight: .medium, design: .serif))
          PaperRule()
          Button(AtlasL10n.Canvas.自动同步最新版) { changePDF(choice.id, to: nil) }.buttonStyle(PaperButton(compact: true))
          ForEach(choice.versions, id: \.versionID) { v in
            Button(AtlasL10n.Canvas.固定版本(String(v.ordinal))) { changePDF(choice.id, to: v) }.buttonStyle(PaperButton(compact: true))
          }
          HStack {
            Spacer()
            Button(AtlasL10n.Canvas.关闭) { versionChoice = nil }.buttonStyle(AtlasChipButtonStyle())
          }
        }.padding(20).frame(minWidth: 260).background(AtlasPalette.paper)
      }
      .sheet(isPresented: $showsDraftCitations) {
        if let draft = question {
          CanvasCitationPanel(store: store, citations: draft.citations, remove: { item in
            withSavedQuestion { current in
              guard current.id == draft.id else { return }
              question = try store.removeCanvasMaterial(item.id, from: current)
              drafts = try store.canvasDrafts()
            }
          })
        }
      }
      .sheet(item: $answerPage, onDismiss: {
        if let back = returnToFocusedAnswer { returnToFocusedAnswer = nil; openReader(.card(back)) }
      }) { page in
        AnswerSourcePanel(
          page: page, actionLabel: collecting ? AtlasL10n.Canvas.把回答选句加入本题 : nil,
          ask: { value in
            compose(from: entries.first(where: { $0.id == answerOrigin }), excerpt: value)
          })
      }
      .sheet(item: $openProjection) { node in
        ChatArchiveImportView(
          store: store, projectionNodeID: node.id,
          onQuestion: {
            openProjection = nil
            compose(from: entries.first(where: { $0.target == node.id }), reference: $0)
          })
      }
      .onChange(of: question?.id) { _, _ in
        waitingForQuestionInput = false
        collectingFor = nil
      }
      .onChange(of: question?.referenceID, initial: true) { _, reference in
        draftRelation = nil
        draftMarkdownSource = nil
        draftWholePDF = nil
        if let reference {
          s.perform {
            if let info = try store.writingSourceInfo(reference) {
              draftMarkdownSource = DraftMarkdownSource(label: AtlasL10n.Canvas.引自3(info.title, String(info.ordinal)),
                version: info.versionID, selection: try store.resolveWritingSource(reference, in: info.versionID))
            } else if let pdf = try store.wholePDFSourceInfo(reference) {
              draftWholePDF = pdf
            } else {
              draftRelation = try store.canvasRelationSource(reference: reference)
            }
          }
        }
      }
      .onChange(of: selectedRegions, initial: true) { _, ids in
        s.assistantGroup = ids.count == 1 ? ids.first : nil
        s.assistantUnpinned = false
      }
      .onChange(of: selection, initial: true) { _, ids in
        s.assistantUnpinned = false
        s.assistantSelectedEntrances = Set(ids)
        if !ids.isEmpty { offer(.move) }
      }
      .onChange(of: inspected?.id) { _, edgeID in
        edgePulseTask?.cancel()
        edgePulse = 0
        guard edgeID != nil, !reduceMotion else { return }
        edgePulseTask = Task { @MainActor in
          let steps = 22
          for step in 1 ... steps {
            if Task.isCancelled { return }
            edgePulse = CGFloat(step) / CGFloat(steps)
            try? await Task.sleep(for: .milliseconds(22))
          }
          edgePulse = 0
        }
      }
      .boardInlineAI(session: s, store: store)
      .environment(\.boardWikiLinkTargets, {
        .init(regions: regions, cards: entries, titles: boardCards,
              workspace: connections?.targets ?? [], currentCanvasID: store.canvasID)
      })
  }
}

// Keep the expensive projection out of the closed and frozen paths. The
// separate camera, ink and timer observers live in the audience window.
private struct StudentStageSync: View {
  @ObservedObject var stage: StudentStageHost
  let project: () -> StudentStageSnapshot
  let publish: (StudentStageSnapshot) -> Void

  var body: some View {
    if stage.isOpen && !stage.isFrozen {
      Color.clear.onChange(of: project(), initial: true) { _, snapshot in publish(snapshot) }
    }
  }
}

extension MapOverview {
  func syncStudentStage(_ snapshot: StudentStageSnapshot) {
    guard store.sharesWorkspace(with: s.store), store.canvasID == s.store?.canvasID else { return }
    s.studentStage.sync(snapshot, gestureCamera: gestureCamera, sketchController: sketchController,
      countdown: countdown, boardImages: boardImages, store: store)
  }

  var studentStageSnapshot: StudentStageSnapshot {
    var result = StudentStageSnapshot(canvasID: store.canvasID, teacherSize: canvasSize,
      camera: StudentStageCamera(camera), blackboard: blackboard)
    let inverse = CGAffineTransform(translationX: camera.x, y: camera.y)
      .scaledBy(x: camera.zoom, y: camera.zoom).inverted()
    if !blackboard.enabled {
      result.items = regions.compactMap { region in
        guard !regionTree.hides(region) else { return nil }
        return .init(id: region.id, bounds: regionFrame(region).applying(inverse), content: .region(region.title))
      }
    }
    for entry in entries {
      guard let meta = entry.board, showsEntrance(entry.id), regionTree.collapsedOwner(of: entry.regionID) == nil,
        focusedScope?.contains(entry.id) != false else { continue }
      let content: StudentStageSnapshot.Item.Content
      if let hash = meta.imageAsset {
        content = .image(hash)
      } else if let card = boardCards[entry.target], meta.presentation != .blackboardImage, meta.presentation != .imageCard {
        let markdown = BoardWidgetDescriptor.extract(from: card.body).displayMarkdown
        if blackboard.enabled || meta.presentation == .blackboardText {
          content = .text(markdown.isEmpty ? card.title : markdown, size: meta.lectureSize ?? 24,
            ink: meta.inkHex ?? BlackboardSettings.inks[0])
        } else {
          content = .card(title: card.title, markdown: markdown)
        }
      } else { continue }
      result.items.append(.init(id: entry.id, bounds: frame(entry).applying(inverse), content: content))
    }
    result.sketches = sketches
    result.lecturing = lecturing
    if lecturing {
      result.scratch = scratch
      let current = playback
      result.spotlight = current.spotlight
      if let stop = current.current {
        result.targetBounds = tourBounds(for: stop.targetKind)
        result.setCurtain(covered: current.covered, summary: stop.curtainSummary)
      }
    }
    result.pinQuestion = pinQuestion
    result.pinTop = pinInset
    if blackboard.enabled && pinQuestion && !result.veil {
      result.questions = pinnedItems.compactMap { item in
        if let boardTour, boardTour.current?.id != item.stop.id { return nil }
        return .init(title: item.stop.title, material: item.material, bounds: item.frame)
      }
    }
    return result
  }
}
