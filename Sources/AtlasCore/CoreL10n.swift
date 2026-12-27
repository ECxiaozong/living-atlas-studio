import AtlasIPC
import Foundation

public enum CoreL10n {
  enum Table {
    static let excerpt = tr("table.excerpt")
    static let synthesis = tr("table.synthesis")
  }

  struct Recall {
    let isChinese: Bool
    private func tr(_ key: String) -> String { catalog.text(key, language: isChinese ? "zh-Hans" : "en") }
    var minutes: String { tr("recall.minutes") }
    var hours: String { tr("recall.hours") }
    var days: String { tr("recall.days") }
    var weeks: String { tr("recall.weeks") }
  }

  struct Journal {
    let isChinese: Bool
    private func tr(_ key: String) -> String { catalog.text(key, language: isChinese ? "zh-Hans" : "en") }
    var due: String { tr("journal.dueLocks") }
    var focus: String { tr("journal.focus") }
    var captures: String { tr("journal.captures") }
    var reflections: String { tr("journal.reflections") }
    var tag: String { tr("journal.tag") }
    var batch: String { tr("journal.batch") }
  }

  struct InlineAI {
    let language: String
    private func tr(_ key: String) -> String { catalog.text(key, language: language) }
    var polish: String { tr("inlineAI.polish") }
    var concise: String { tr("inlineAI.concise") }
    var expand: String { tr("inlineAI.expand") }
    var translate: String { tr("inlineAI.translate") }
    var explain: String { tr("inlineAI.explain") }
    var fixGrammar: String { tr("inlineAI.fixGrammar") }
    var makeCloze: String { tr("inlineAI.makeCloze") }
    var keyPoints: String { tr("inlineAI.keyPoints") }
    var policy: String { tr("inlineAI.policy") }
  }

  enum Excerpt {
    static let create = tr("excerpt.create")
    static func source(_ title: String, _ page: Int) -> String { tr("excerpt.source", title, page) }
  }

  enum Plot {
    static let toc = tr("plot.toc")
    static let theme = tr("plot.theme")
    static func page(_ number: Int) -> String { tr("plot.page", number) }
    static let empty = tr("plot.empty")
    static let syntax = tr("plot.syntax")
    static let function = tr("plot.function")
    static let complex = tr("plot.complex")
    static let range = tr("plot.range")
    static let replay = tr("plot.replay")
    static let play = tr("plot.play")
    static let pause = tr("plot.pause")
    static let back = tr("plot.back")
    static let forward = tr("plot.forward")
    static let speed = tr("plot.speed")
    static let step = tr("plot.step")
  }

  enum SynthesisActions {
    static let custom = tr("synthesis.custom")
    static let placeholder = tr("synthesis.placeholder")
    static let again = tr("synthesis.again")
    static let rerun = tr("synthesis.rerun")
    static let submit = tr("synthesis.submit")
    static func sources(_ count: Int) -> String { tr("synthesis.sources", count) }
    static let explicit = tr("graph.explicit")
    static let backlinks = tr("graph.backlinks")
    static let presence = tr("graph.presence")
    static func breakdown(_ links: Int, _ backlinks: Int, _ boards: Int) -> String {
      tr("graph.breakdown", links, backlinks, boards)
    }
  }

  struct Synthesis {
    let language: String?
    private func tr(_ key: String) -> String { catalog.text(key, language: language) }
    var analogy: String { tr("synthesis.analogy") }
    var analogyPrompt: String { tr("synthesis.analogyPrompt") }
    var mapping: String { tr("synthesis.mapping") }
    var lens: String { tr("synthesis.lens") }
    var transfer: String { tr("synthesis.transfer") }
    static func unlock(_ key: String, _ lock: String, language: String?) -> String {
      let tr: (String, String, String) -> String = { catalog.text($0, arguments: [$1, $2], language: language) }
      return tr("synthesis.unlock", key, lock)
    }
    var consensus: String { tr("synthesis.consensus") }
    var brief: String { tr("synthesis.brief") }
    var actions: String { tr("synthesis.actions") }
    var customPrompt: String { tr("synthesis.customPrompt") }
    var evidence: String { tr("synthesis.evidence") }
    var comparePrompt: String { tr("synthesis.comparePrompt") }
    var briefPrompt: String { tr("synthesis.briefPrompt") }
    var actionsPrompt: String { tr("synthesis.actionsPrompt") }
    var policy: String { tr("synthesis.policy") }
    var note: String { tr("synthesis.note") }
    var sticky: String { tr("synthesis.sticky") }
    var turn: String { tr("synthesis.turn") }
    var document: String { tr("synthesis.document") }
    var missing: String { tr("synthesis.missing") }
    var table: String { tr("synthesis.table") }
    var repeated: String { tr("synthesis.repeated") }
    var compare: String { tr("synthesis.compare") }
    var review: String { tr("synthesis.review") }
    var next: String { tr("synthesis.next") }
    var gaps: String { tr("synthesis.gaps") }
    var gapQuestion: String { tr("synthesis.gapQuestion") }
    var archive: String { tr("synthesis.archive") }
  }

  static let markdownLabels = [
    "note": tr("markdown.note"),
    "tip": tr("markdown.tip"),
    "warning": tr("markdown.warning"),
    "question": tr("markdown.question"),
    "image": tr("markdown.image"),
    "untitledImage": tr("markdown.untitledImage"),
    "missing": tr("markdown.missing"),
  ]

  enum Lecture {
    static let notes = tr("handout.notes")
    static let handout = tr("handout.complete")
    static let ink = tr("handout.ink")
    static let emptyHandout = tr("handout.empty")
    static let supplement = tr("handout.supplement")
    static func problem(_ n: Int) -> String { tr("handout.problem", n) }
    static func continued(_ title: String, _ page: Int, _ total: Int) -> String { tr("handout.continued", title, page, total) }
    static let studioName = tr("lecture.studioName")
    static let studioSummary = tr("lecture.studioSummary")
    static let segment = tr("lecture.segment")
    static let predict = tr("lecture.predict")
    static let explain = tr("lecture.explain")
    static let practice = tr("lecture.practice")
    static let recap = tr("lecture.recap")
    static let pacing = tr("lecture.pacing")
    static let quickNote = tr("lecture.quickNote")
    static let mark = tr("lecture.mark")
    static let unbound = tr("lecture.unbound")
    static let saved = tr("lecture.saved")
    static let failed = tr("lecture.failed")
    static let frame = tr("lecture.frame")
    static let insertSpace = tr("lecture.insertSpace")
    static func missingTarget(_ query: String) -> String { tr("lecture.missingTarget", query) }
  }

  enum Inbox {
    static let photoNote = tr("globalInbox.photoNote")
    static let emptyNote = tr("globalInbox.emptyNote")
    static let missingNote = tr("globalInbox.missingNote")
    static let invalidImage = tr("globalInbox.invalidImage")
    static let unsupportedVersion = tr("globalInbox.unsupportedVersion")
  }

  package enum ReadingStats {
    package static func template(singular: Bool, language: String?) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return singular ? tr("readingStats.single") : tr("readingStats.multiple")
    }

    static func summary(_ count: Int, _ minutes: Int, language: String?) -> String {
      template(singular: count == 1, language: language)
        .replacingOccurrences(of: "{count}", with: count.formatted())
        .replacingOccurrences(of: "{minutes}", with: minutes.formatted())
    }
  }

  public enum ShareReader {
    public static let previous = tr("shareReader.previous")
    public static let next = tr("shareReader.next")
    public static let headings = tr("shareReader.headings")
    public static let copyCode = tr("shareReader.copyCode")
    public static let copied = tr("shareReader.copied")
    public static let locate = tr("shareReader.locate")
    public static let backToTop = tr("shareReader.backToTop")
    public static let frameMatches = tr("shareReader.frameMatches")
    package static let shortcuts = tr("shareReader.shortcuts")
    package static let searchCards = tr("shareReader.searchCards")
    package static let fitBoard = tr("shareReader.fitBoard")
    package static let actualSize = tr("shareReader.actualSize")
    package static let zoomInOut = tr("shareReader.zoomInOut")
    package static let clearFilters = tr("shareReader.clearFilters")
    package static let previousNextCard = tr("shareReader.previousNextCard")
    package static func toggleZoom(language: String) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("shareReader.toggleZoom")
    }
    package static func fitZoom(language: String) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("shareReader.fitZoom")
    }
  }

  enum BoardQuery {
    static func search(_ query: String) -> String { tr("boardQuery.search", query) }
    static func matches(_ count: Int) -> String { tr("boardQuery.matches", count) }
    static let canvases = tr("boardQuery.canvases")
    static func total(_ count: Int) -> String { tr("boardQuery.total", count) }
    static let noCanvases = tr("boardQuery.noCanvases")
    static let active = tr("boardQuery.active")
    static let defaultCanvas = tr("boardQuery.defaultCanvas")
  }

  public enum Outline {
    public static let looseCards = tr("outline.looseCards")
    static let title = tr("outline.title")
    static let empty = tr("outline.empty")
    static func counts(_ regions: Int, _ cards: Int) -> String { tr("outline.counts", regions, cards) }
    static func reviews(_ count: Int) -> String { tr("outline.reviews", count) }
  }

  public enum LAN {
    public static let preview = tr("lan.preview")
    public static let tailscale = tr("lan.tailscale")
    public static let running = tr("lan.running")
    public static let startFailed = tr("lan.startFailed")
    public static let noAddress = tr("lan.noAddress")
    public static let capture = tr("lan.capture")
    public static let refresh = tr("lan.refresh")
    public static let title = tr("lan.title")
    public static let body = tr("lan.body")
    public static let review = tr("lan.review")
    public static let none = tr("lan.none")
    public static let save = tr("lan.save")
    public static let cancel = tr("lan.cancel")
    public static let empty = tr("lan.empty")
    public static let saved = tr("lan.saved")
    public static let refreshFailed = tr("lan.refreshFailed")
    public static let saveFailed = tr("lan.saveFailed")
  }

  public enum Vault {
    static let destination = tr("vault.destination")
    static let links = tr("vault.links")
    static func counts(_ boards: Int, _ cards: Int, _ assets: Int) -> String { tr("vault.counts", boards, cards, assets) }
  }

  public enum CardLinks {
    static let contradicts = tr("cardLinks.contradicts")
    static let sameCard = tr("cardLinks.sameCard")
    static let missingCard = tr("cardLinks.missingCard")
    static let missingLink = tr("cardLinks.missingLink")
    static let restoreConflict = tr("cardLinks.restoreConflict")
    static let untitled = tr("cardLinks.untitled")
    static let invalidPosition = tr("cardLinks.invalidPosition")
    static let convertMention = tr("cardLinks.convertMention")
    static let capture = tr("cardLinks.capture")
    public static let help = tr("cardLinks.help")
    public static let listHelp = tr("cardLinks.listHelp")
    public static let connectHelp = tr("cardLinks.connectHelp")
    public static let disconnectHelp = tr("cardLinks.disconnectHelp")
  }

  public enum BoardTemplates {
    static func missing(_ ids: String) -> String { tr("boardTemplates.missing", ids) }
    static func unknown(_ id: String, _ ids: String) -> String { tr("boardTemplates.unknown", id, ids) }
    static let conflict = tr("boardTemplates.conflict")
    static func missingInput(_ ids: String) -> String { tr("boardTemplates.missingInput", ids) }
    public static let listHelp = tr("boardTemplates.listHelp")
    public static let createHelp = tr("boardTemplates.createHelp")

    static func title(_ kind: BoardTemplateCatalog.Kind, language: String?) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return switch kind {
      case .systemDesign: tr("boardTemplates.systemDesign.title")
      case .productSpec: tr("boardTemplates.productSpec.title")
      case .meetingReview: tr("boardTemplates.meetingReview.title")
      case .researchSynthesis: tr("boardTemplates.researchSynthesis.title")
      case .creativePrototype: tr("boardTemplates.creativePrototype.title")
      case .lectureCourse: tr("boardTemplates.lectureCourse.title")
      }
    }

    static func summary(_ kind: BoardTemplateCatalog.Kind, language: String?) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return switch kind {
      case .systemDesign: tr("boardTemplates.systemDesign.summary")
      case .productSpec: tr("boardTemplates.productSpec.summary")
      case .meetingReview: tr("boardTemplates.meetingReview.summary")
      case .researchSynthesis: tr("boardTemplates.researchSynthesis.summary")
      case .creativePrototype: tr("boardTemplates.creativePrototype.summary")
      case .lectureCourse: tr("boardTemplates.lectureCourse.summary")
      }
    }

    static func markdown(_ kind: BoardTemplateCatalog.Kind, language: String?) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return switch kind {
      case .systemDesign: tr("boardTemplates.systemDesign.markdown")
      case .productSpec: tr("boardTemplates.productSpec.markdown")
      case .meetingReview: tr("boardTemplates.meetingReview.markdown")
      case .researchSynthesis: tr("boardTemplates.researchSynthesis.markdown")
      case .creativePrototype: tr("boardTemplates.creativePrototype.markdown")
      case .lectureCourse: tr("boardTemplates.lectureCourse.markdown")
      }
    }
  }

  public enum RevisionDiff {
    static let title = tr("revisionDiff.title")
    static func since(_ summary: String) -> String {
      tr("revisionDiff.since", summary)
    }
    static func counts(_ added: Int, _ modified: Int, _ removed: Int, _ regions: Int, _ edges: Int) -> String {
      tr("revisionDiff.counts", added, modified, removed, regions, edges)
    }
    static let noChanges = tr("revisionDiff.noChanges")
    static let addedCards = tr("revisionDiff.addedCards")
    static let modifiedCards = tr("revisionDiff.modifiedCards")
    static let removedCards = tr("revisionDiff.removedCards")
    static let addedRegions = tr("revisionDiff.addedRegions")
    static let renamedRegions = tr("revisionDiff.renamedRegions")
    static let removedRegions = tr("revisionDiff.removedRegions")
    static let addedEdges = tr("revisionDiff.addedEdges")
    static let removedEdges = tr("revisionDiff.removedEdges")
    static let noTags = tr("revisionDiff.noTags")
    static func movement(_ x: Double, _ y: Double) -> String {
      tr("revisionDiff.movement", x, y)
    }
    static let regrouped = tr("revisionDiff.regrouped")
    static func lines(_ added: Int, _ removed: Int) -> String {
      tr("revisionDiff.lines", added, removed)
    }
    static let batchUnavailable = tr("revisionDiff.batchUnavailable")
    static let boardUnavailable = tr("revisionDiff.boardUnavailable")
    static let untitledCard = tr("revisionDiff.untitledCard")
    public static let help = tr("revisionDiff.help")
  }

  public enum BoardTags {
    static let title = tr("boardTags.title")
    static let statuses = tr("boardTags.statuses")
    static let customTags = tr("boardTags.customTags")
    static let empty = tr("boardTags.empty")
    static func summary(_ cards: Int, _ tags: Int) -> String { tr("boardTags.summary", cards, tags) }
    public static let help = tr("boardTags.help")
  }

  public enum BoardDoctor {
    static let boardUnavailable = tr("boardDoctor.boardUnavailable")
    public static let help = tr("boardDoctor.help")
  }

  public enum ReviewSummary {
    static func openReviewsHeading(_ title: String, _ count: Int, language: String) -> String {
      let tr: (String, String, Int) -> String = { catalog.text($0, arguments: [$1,$2], language: language) }
      return tr("reviewHub.openReviewsHeading", title, count)
    }
    static func healthChecklistHeading(_ title: String, _ count: Int, language: String) -> String {
      let tr: (String, String, Int) -> String = { catalog.text($0, arguments: [$1,$2], language: language) }
      return tr("reviewHub.healthChecklistHeading", title, count)
    }
    static let title = tr("reviewSummary.title")
    static let openReviews = tr("reviewSummary.openReviews")
    static func counts(_ finalized: Int, _ pending: Int, _ risk: Int, _ cut: Int) -> String {
      tr("reviewSummary.counts", finalized, pending, risk, cut)
    }
    public static let health = tr("reviewHub.health")
    public static let decisions = tr("reviewHub.decisions")
    public static let noDecisions = tr("reviewHub.noDecisions")
    public static let noReviews = tr("reviewHub.noReviews")
    public static let healthy = tr("reviewHub.healthy")
    public static let orphanedMark = finding(.orphanedMark)

    public static func finding(_ kind: BoardHealthFinding.Kind) -> String {
      finding(kind, language: nil)
    }

    package static func finding(_ kind: BoardHealthFinding.Kind, language: String?) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return switch kind {
      case .overlappingCards: tr("reviewHub.overlappingCards")
      case .emptyRegion: tr("reviewHub.emptyRegion")
      case .ungroupedStickyNote: tr("reviewHub.ungroupedStickyNote")
      case .ungroupedCard: tr("reviewHub.ungroupedCard")
      case .missingWidgetPlugin: tr("reviewHub.missingWidgetPlugin")
      case .missingWidgetFile: tr("reviewHub.missingWidgetFile")
      case .missingMediaFile: tr("media.missingFileLabel")
      case .orphanedMark: tr("reviewHub.orphanedMark")
      }
    }
  }

  public enum ActionBrief {
    public static let title = tr("actionBrief.title")
    static let decisions = tr("actionBrief.decisions")
    static let openReviews = tr("actionBrief.openReviews")
    static let stickers = tr("actionBrief.stickers")
    static let draftTag = tr("actionBrief.draftTag")
  }

  enum Craft {
    static let align = tr("craft.align")
    static let duplicate = tr("craft.duplicate")
    static let bookmark = tr("craft.bookmark")
    static let style = tr("craft.style")
    static let linked = tr("craft.linked")
    static let sketch = tr("craft.sketch")
    static let eraseSketch = tr("craft.eraseSketch")
    static let clearSketch = tr("craft.clearSketch")
  }

  enum OAuth {
    static let random = tr("oauth.random")
    static let redirect = tr("oauth.redirect")
    static let parameters = tr("oauth.parameters")
    static let state = tr("oauth.state")
    static let denied = tr("oauth.denied")
    static let registration = tr("oauth.registration")
    static let identity = tr("oauth.identity")
    static let listener = tr("oauth.listener")
    static let callback = tr("oauth.callback")
    static let browser = tr("oauth.browser")
    static let jwks = tr("oauth.jwks")
    static let credentials = tr("oauth.credentials")
    static let session = tr("oauth.session")
    static let lock = tr("oauth.lock")
    static let signIn = tr("oauth.signIn")
    static let permission = tr("oauth.permission")
    static let expired = tr("oauth.expired")
    static let disabled = tr("oauth.disabled")
    static let noModels = tr("oauth.noModels")
    static let response = tr("oauth.response")
    static let limit = tr("oauth.limit")
    static let eligibility = tr("oauth.eligibility")
    static let unsupported = tr("oauth.unsupported")
    static let unavailable = tr("oauth.unavailable")
    static let unauthorized = tr("oauth.unauthorized")
    static let forbidden = tr("oauth.forbidden")
    static let limited = tr("oauth.limited")
    static let offline = tr("oauth.offline")
    static let failed = tr("oauth.failed")
    static let event = tr("oauth.event")
    static let delta = tr("oauth.delta")
    static let callbackReceived = tr("oauth.callbackReceived")
    static let callbackInvalid = tr("oauth.callbackInvalid")
    static let callbackReturn = tr("oauth.callbackReturn")
  }

  enum Collaborator {
    static func pageMarker(_ number: Int) -> String { tr("collaborator.pageMarker", number) }
    static let toolLimit = tr("collaborator.toolLimit")
    static let invalid = tr("collaborator.invalid")
    static let stale = tr("collaborator.stale")
    static let batch = tr("collaborator.batch")
  }

  enum Tag {
    static let core = tr("tag.core")
    static let cut = cutName()
    static func cutName(language: String? = nil) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("tag.cut")
    }
    static let dedup = tr("tag.dedup")
    static let boundary = tr("tag.boundary")
    static let knowledge = tr("tag.knowledge")
    static let combo = tr("tag.combo")
    static let advanced = tr("tag.advanced")
    static let confirmed = tr("tag.confirmed")
    static let priority = tr("tag.priority")
  }

  public enum GitHubSync {
    public static let invalidConfig = tr("githubSync.invalidConfig")
    public static let permission = tr("githubSync.permission")
    public static let notFound = tr("githubSync.notFound")
    public static let refConflict = tr("githubSync.refConflict")
    public static let rejected = tr("githubSync.rejected")
    public static let offline = tr("githubSync.offline")
    public static let invalidData = tr("githubSync.invalidData")
    public static let remoteMissing = tr("githubSync.remoteMissing")
    public static func largeAsset(_ path: String) -> String { tr("githubSync.largeAsset", path) }
    public static func missingAsset(_ path: String) -> String { tr("githubSync.missingAsset", path) }
    public static func http(_ code: Int) -> String { tr("githubSync.http", code) }
    public static let incompleteTree = tr("githubSync.incompleteTree")
    public static let snapshot = tr("githubSync.snapshot")
    public static let compare = tr("githubSync.compare")
    public static let upload = tr("githubSync.upload")
    public static let download = tr("githubSync.download")
    public static let backup = tr("githubSync.backup")
    public static let readme = tr("githubSync.readme")
    public static func commit(_ title: String) -> String { tr("githubSync.commit", title) }
    public static let busy = tr("githubSync.busy")
    public static let localChanged = tr("githubSync.localChanged")
  }

  public enum Plugins {
    public static let githubSyncName = githubSyncText(language: nil).name
    public static let githubSyncShort = tr("plugins.githubSyncShort")
    public static let githubSyncSummary = githubSyncText(language: nil).summary
    static func githubSyncText(language: String?) -> (name: String, summary: String) {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return (tr("plugins.githubSyncName"), tr("plugins.githubSyncSummary"))
    }
    public static let packageFile = tr("plugins.packageFile")
    public static let packageLimit = tr("plugins.packageLimit")
    public static let packageDigest = tr("plugins.packageDigest")
    public static let packageRoot = tr("plugins.packageRoot")
    public static let packageVersion = tr("plugins.packageVersion")
    public static let packagePath = tr("plugins.packagePath")
    public static let expandedLimit = tr("plugins.expandedLimit")
    public static let httpsRequired = tr("plugins.httpsRequired")
    public static let downloadFailed = tr("plugins.downloadFailed")
    public static let transferLimit = tr("plugins.transferLimit")
    public static let registryInvalid = tr("plugins.registryInvalid")
    public static let studioAuthor = tr("plugins.studioAuthor")
    public static let timerName = tr("plugins.timerName")
    public static let timerShort = tr("plugins.timerShort")
    public static let timerSummary = tr("plugins.timerSummary")
    public static let timerTopic = tr("plugins.timerTopic")
    public static let timerDefaultTopic = tr("plugins.timerDefaultTopic")
    public static let timerMinutes = tr("plugins.timerMinutes")
    public static let timerStart = tr("plugins.timerStart")
    public static let timerPause = tr("plugins.timerPause")
    public static let timerReset = tr("plugins.timerReset")
    public static let timerScore = tr("plugins.timerScore")
    public static let timerConclusion = tr("plugins.timerConclusion")
    public static let timerRecord = tr("plugins.timerRecord")
    public static let timerUnbound = tr("plugins.timerUnbound")
    public static let timerRecorded = tr("plugins.timerRecorded")
    public static let timerRecordFailed = tr("plugins.timerRecordFailed")
    public static let sampleWidgetName = tr("boards.sampleWidgetName")
    public static let sampleWidgetDescription = tr("plugins.sampleWidgetDescription")
    public static let sampleCommandName = tr("plugins.sampleCommandName")
    public static let sampleCommandDescription = tr("plugins.sampleCommandDescription")
    static func summaryResult(_ boards: String, _ regions: String, _ cards: String) -> String { tr("plugins.summaryResult", boards, regions, cards) }
    static let summaryUnavailable = tr("plugins.summaryUnavailable")
    static let invalidPlugin = tr("plugins.invalidPlugin")
    static let overlappingFolders = tr("plugins.overlappingFolders")
    static let installationChanged = tr("plugins.installationChanged")
    static let timedOut = tr("plugins.timedOut")
    static let completed = tr("plugins.completed")
    static let doctorInvalidID = tr("plugins.doctorInvalidID")
    static func doctorDirectoryMissing(_ path: String) -> String { tr("plugins.doctorDirectoryMissing", path) }
    static let doctorManifest = tr("plugins.doctorManifest")
    static func doctorManifestID(_ actual: String, _ expected: String) -> String { tr("plugins.doctorManifestID", actual, expected) }
    static let doctorName = tr("plugins.doctorName")
    static let doctorCapability = tr("plugins.doctorCapability")
    static func doctorLocalFile(_ path: String) -> String { tr("plugins.doctorLocalFile", path) }
    static let doctorAssets = tr("plugins.doctorAssets")
    static func doctorLoopback(_ url: String) -> String { tr("plugins.doctorLoopback", url) }
    static let doctorSidebarMode = tr("plugins.doctorSidebarMode")
    static let doctorSidebarAppearance = tr("plugins.doctorSidebarAppearance")
    public static let sidebarUnsupported = tr("plugins.sidebarUnsupported")
    static func doctorInlineSize(_ size: String) -> String { tr("plugins.doctorInlineSize", size) }
    static func runFailed(_ code: Int) -> String { tr("plugins.runFailed", code) }
  }

  enum Media {
    static let unavailable = tr("media.unavailable")
    static let invalidMarkdown = tr("media.invalidMarkdown")
    static let importFiles = tr("media.importFiles")
    static func missingFile(_ path: String) -> String { tr("media.missingFile", path) }
  }

  enum Boards {
    static let deleteRegion = tr("boards.deleteRegion")
    static func retainedGroup(_ title: String) -> String { tr("boards.retainedGroup", title) }
    static func unresolvedBeforeRemoval(_ count: Int) -> String { tr("boards.unresolvedBeforeRemoval", count) }
    static let widgetUnavailable = tr("boards.widgetUnavailable")
    static let widgetCardNotFound = tr("boards.widgetCardNotFound")
    static func widgetNotInstalled(_ id: String) -> String { tr("boards.widgetNotInstalled", id) }
    static func widgetDisabled(_ id: String) -> String { tr("boards.widgetDisabled", id) }
    static let widgetParamsTooLarge = tr("boards.widgetParamsTooLarge")
    static let widgetSave = tr("boards.widgetSave")
    static let sampleWidgetCell = tr("boards.sampleWidgetCell")
    static let sampleWidgetAction = tr("boards.sampleWidgetAction")
    static func outputOutsideWorkspace(_ path: String) -> String { tr("boards.outputOutsideWorkspace", path) }
    static func snapshotRegionNotFound(_ query: String) -> String { tr("boards.snapshotRegionNotFound", query) }
    static func snapshotCardNotFound(_ query: String) -> String { tr("boards.snapshotCardNotFound", query) }
    static let editStatus = tr("boards.editStatus")
    static let invalidStatus = tr("boards.invalidStatus")
    static let batchTagLimit = tr("boards.batchTagLimit")
    static let snapshotFailed = tr("boards.snapshotFailed")
    static let pinConflict = tr("boards.pinConflict")
    static func comparison(_ name: String) -> String { tr("boards.comparison", name) }
    static let rollback = tr("boards.rollback")
    static let ungroup = tr("boards.ungroup")
    static let main = tr("boards.main")
    static let name = tr("boards.name")
    static let keep = tr("boards.keep")
  }

  private static let catalog: LocalizationCatalog = {
    if let binary = Bundle.main.executableURL?.resolvingSymlinksInPath(),
      binary.deletingLastPathComponent().lastPathComponent == "Helpers",
      let bundle = Bundle(url: binary.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/LivingAtlasMac_AtlasCore.bundle")) {
      return LocalizationCatalog(bundle: bundle)
    }
    return LocalizationCatalog(bundle: .module)
  }()

  static var language: String { catalog.language }

  private static func tr(_ key: String, _ args: CVarArg...) -> String {
    catalog.text(key, arguments: args)
  }

  public static func verifyResources(inside directory: URL? = nil, language: String? = nil) throws -> Int {
    try catalog.verify(inside: directory, language: language)
  }

  enum Errors {
    static let 不能生成设备授权 = tr("errors.不能生成设备授权")
    static let 本机接口支持版本1 = tr("errors.本机接口支持版本1")
    static let 操作未完成 = tr("errors.操作未完成")
    static let 此命令未开放 = tr("errors.此命令未开放")
    static func 请在LivingAtlas中确认这批修改(_ value1: String) -> String { tr("errors.请在LivingAtlas中确认这批修改", value1) }
    static let 批次依据已经变化 = tr("errors.批次依据已经变化")
    static let 该批次仍有依赖或已发生修改 = tr("errors.该批次仍有依赖或已发生修改")
    static let 画板名称已改变 = tr("errors.画板名称已改变")
    static let 请在应用中授权撤回 = tr("errors.请在应用中授权撤回")
    static let 请在应用中允许将卡片移出画布 = tr("errors.请在应用中允许将卡片移出画布")
    static let 请在应用中授权应用画板提案 = tr("errors.请在应用中授权应用画板提案")
    static let 画板提案已处理 = tr("errors.画板提案已处理")
    static let 画板的回来源文档已移除 = tr("errors.画板的回来源文档已移除")
    static let 这项画板修改会将卡片移出画布 = tr("errors.这项画板修改会将卡片移出画布")
    static let 请在应用中授权修改评审疑问 = tr("errors.请在应用中授权修改评审疑问")
    static let 该requestid已绑定不同载荷 = tr("errors.该requestid已绑定不同载荷")
    static let 搜索结果已更新 = tr("errors.搜索结果已更新")
    static let 这项内容已撤回或移除 = tr("errors.这项内容已撤回或移除")
    static let 请选择回答中的一段原文 = tr("errors.请选择回答中的一段原文")
    static let 片段与历史版本不一致 = tr("errors.片段与历史版本不一致")
    static let 画布位置无效 = tr("errors.画布位置无效")
    static let 页码超出原件范围 = tr("errors.页码超出原件范围")
    static let 无法取得纸页尺寸 = tr("errors.无法取得纸页尺寸")
    static let 来源版本与文档不符 = tr("errors.来源版本与文档不符")
    static let 请选择两份不同的材料 = tr("errors.请选择两份不同的材料")
    static let 这次建立关系的操作已用不同材料或说明提交 = tr("errors.这次建立关系的操作已用不同材料或说明提交")
    static let 选中的画布卡片已改变 = tr("errors.选中的画布卡片已改变")
    static let 画布卡片已改变 = tr("errors.画布卡片已改变")
    static let 请选择两个仍在画布上的不同卡片 = tr("errors.请选择两个仍在画布上的不同卡片")
    static let 这个位置已有卡片 = tr("errors.这个位置已有卡片")
    static let 请选择问答卡片 = tr("errors.请选择问答卡片")
    static let 阅读窗的位置或尺寸无效 = tr("errors.阅读窗的位置或尺寸无效")
    static let 卡片尺寸无效 = tr("errors.卡片尺寸无效")
    static let 请先选择目标分组 = tr("errors.请先选择目标分组")
    static let 有卡片已发生其他变更 = tr("errors.有卡片已发生其他变更")
    static func 不是普通文件(_ value1: String) -> String { tr("errors.不是普通文件", value1) }
    static func 文件校验失败(_ value1: String) -> String { tr("errors.文件校验失败", value1) }
    static func 清单中的文件记录无效(_ value1: String) -> String { tr("errors.清单中的文件记录无效", value1) }
    static func 缺失附件(_ value1: String) -> String { tr("errors.缺失附件", value1) }
    static let 请选择图谱目录之外的备份位置 = tr("errors.请选择图谱目录之外的备份位置")
    static let 目标文件已存在 = tr("errors.目标文件已存在")
    static let 同名文件已存在 = tr("errors.同名文件已存在")
    static func 附件路径包含链接(_ value1: String) -> String { tr("errors.附件路径包含链接", value1) }
    static let 恢复目标已存在 = tr("errors.恢复目标已存在")
    static let 恢复内容总量超出支持范围 = tr("errors.恢复内容总量超出支持范围")
    static let 新副本的索引目录已存在 = tr("errors.新副本的索引目录已存在")
    static let manifestjson长度无效 = tr("errors.manifestjson长度无效")
    static let 图谱备份缺少manifestjson = tr("errors.图谱备份缺少manifestjson")
    static let 不支持的图谱备份格式 = tr("errors.不支持的图谱备份格式")
    static let 备份中的扩展信息格式有误 = tr("errors.备份中的扩展信息格式有误")
    static let 图谱备份目录与清单不一致 = tr("errors.图谱备份目录与清单不一致")
    static let 读取期间图谱备份已改变 = tr("errors.读取期间图谱备份已改变")
    static func 成员或长度与清单不符(_ value1: String) -> String { tr("errors.成员或长度与清单不符", value1) }
    static func 无法写入恢复文件(_ value1: String) -> String { tr("errors.无法写入恢复文件", value1) }
    static func SHA256校验失败(_ value1: String) -> String { tr("errors.SHA256校验失败", value1) }
    static let 图谱备份缺少清单内的文件 = tr("errors.图谱备份缺少清单内的文件")
    static let 缺少本机数据库规格 = tr("errors.缺少本机数据库规格")
    static let 数据库结构与已支持的版本不符 = tr("errors.数据库结构与已支持的版本不符")
    static let 数据库完整性或外键校验失败 = tr("errors.数据库完整性或外键校验失败")
    static let 数据库与清单中的图谱 = tr("errors.数据库与清单中的图谱")
    static let 分组操作字段无效 = tr("errors.分组操作字段无效")
    static let 画布卡片已移除 = tr("errors.画布卡片已移除")
    static let 分组操作为空 = tr("errors.分组操作为空")
    static let 相关内容已变更 = tr("errors.相关内容已变更")
    static let 分组不能包含自己或祖先 = tr("errors.分组不能包含自己或祖先")
    static let 分组操作标识无效 = tr("errors.分组操作标识无效")
    static let 分组操作更新范围无效 = tr("errors.分组操作更新范围无效")
    static let 分组操作类型无效 = tr("errors.分组操作类型无效")
    static let 分组操作快照无效 = tr("errors.分组操作快照无效")
    static let 请输入分组名 = tr("errors.请输入分组名")
    static let 画布视图不存在 = tr("errors.画布视图不存在")
    static let 分组不存在 = tr("errors.分组不存在")
    static let 所选卡片已离开当前图谱 = tr("errors.所选卡片已离开当前图谱")
    static let 分组与画布不匹配 = tr("errors.分组与画布不匹配")
    static let 分组边界无效 = tr("errors.分组边界无效")
    static let 请输入分组名称 = tr("errors.请输入分组名称")
    static let 分组已改变 = tr("errors.分组已改变")
    static let 画布位移无效 = tr("errors.画布位移无效")
    static let 选中的分组或卡片已改变 = tr("errors.选中的分组或卡片已改变")
    static let 画布卡片不存在 = tr("errors.画布卡片不存在")
    static let 卡片引用无效 = tr("errors.卡片引用无效")
    static let 卡片视图无效 = tr("errors.卡片视图无效")
    static let 这个分组缺少归属信息 = tr("errors.这个分组缺少归属信息")
    static let 卡片位置无效 = tr("errors.卡片位置无效")
    static let 所选卡片已改变 = tr("errors.所选卡片已改变")
    static let 卡片范围已发生变化 = tr("errors.卡片范围已发生变化")
    static let 原卡片已变更 = tr("errors.原卡片已变更")
    static let 目标分组不存在 = tr("errors.目标分组不存在")
    static let 找不到原卡片 = tr("errors.找不到原卡片")
    static let 粘贴位置超出画布 = tr("errors.粘贴位置超出画布")
    static let 未知的画布卡片 = tr("errors.未知的画布卡片")
    static let 引用的材料已移除 = tr("errors.引用的材料已移除")
    static let 引用的回答版本无法打开 = tr("errors.引用的回答版本无法打开")
    static let 引用的材料版本无法打开 = tr("errors.引用的材料版本无法打开")
    static let 无法复制这一页的来源版本 = tr("errors.无法复制这一页的来源版本")
    static let 卡片布局已发生变化 = tr("errors.卡片布局已发生变化")
    static let 检索片段不存在 = tr("errors.检索片段不存在")
    static let 请先在LivingAtlas中应用画板提案 = tr("errors.请先在LivingAtlas中应用画板提案")
    static let 画板条目有后续修改 = tr("errors.画板条目有后续修改")
    static let 画布图片已移除 = tr("errors.画布图片已移除")
    static let 图片内容未通过校验 = tr("errors.图片内容未通过校验")
    static let 请选择大纲条目 = tr("errors.请选择大纲条目")
    static let 请输入有效的标题 = tr("errors.请输入有效的标题")
    static let 条目已移除 = tr("errors.条目已移除")
    static let 此文件格式不能导入为文档 = tr("errors.此文件格式不能导入为文档")
    static let 无法读取文件文字 = tr("errors.无法读取文件文字")
    static let 表格字段的引号后应为分隔符或换行 = tr("errors.表格字段的引号后应为分隔符或换行")
    static let 表格中有未闭合的引号 = tr("errors.表格中有未闭合的引号")
    static let 表格为空 = tr("errors.表格为空")
    static let 文档结构超出读取限制 = tr("errors.文档结构超出读取限制")
    static let Word文档缺少正文 = tr("errors.Word文档缺少正文")
    static let 图片为空或超过100MB = tr("errors.图片为空或超过100MB")
    static let 无法读取SVG图片 = tr("errors.无法读取SVG图片")
    static let 无法读取这张图片 = tr("errors.无法读取这张图片")
    static let 此图片编码不能导入 = tr("errors.此图片编码不能导入")
    static let 无法保存图片 = tr("errors.无法保存图片")
    static let SVG包含外部资源或不支持的编码 = tr("errors.SVG包含外部资源或不支持的编码")
    static let 文件不是SVG图片 = tr("errors.文件不是SVG图片")
    static let SVG包含动态内容 = tr("errors.SVG包含动态内容")
    static let SVG引用了外部资源 = tr("errors.SVG引用了外部资源")
    static let 分组周围的手摆卡片挡住了新条目 = tr("errors.分组周围的手摆卡片挡住了新条目")
    static let 疑问对应的卡片或分组已移除 = tr("errors.疑问对应的卡片或分组已移除")
    static let 疑问和结论需有正文 = tr("errors.疑问和结论需有正文")
    static let 疑问已修改 = tr("errors.疑问已修改")
    static let 这份PDF没有可提取的文字 = tr("errors.这份PDF没有可提取的文字")
    static let 这份资料还没有可用的文字版本 = tr("errors.这份资料还没有可用的文字版本")
    static let 当前画板已改变 = tr("errors.当前画板已改变")
    static let 原文已改变 = tr("errors.原文已改变")
    static let 预览后画板已改变 = tr("errors.预览后画板已改变")
    static let 请先保留仍有子条目的父条目 = tr("errors.请先保留仍有子条目的父条目")
    static let 请同时选择这些条目依赖的父条目或连线两端的卡片 = tr("errors.请同时选择这些条目依赖的父条目或连线两端的卡片")
    static let 条目的分组已改变 = tr("errors.条目的分组已改变")
    static let 找不到条目的父节点 = tr("errors.找不到条目的父节点")
    static let 分组内仍有条目 = tr("errors.分组内仍有条目")
    static let 这份画板提案已处理 = tr("errors.这份画板提案已处理")
    static let 关系缺少连线所引用的版本 = tr("errors.关系缺少连线所引用的版本")
    static let 请选择PDF = tr("errors.请选择PDF")
    static let 回答选区与冻结原文不一致 = tr("errors.回答选区与冻结原文不一致")
    static let 同一草稿已使用不同内容提交 = tr("errors.同一草稿已使用不同内容提交")
    static let 画布位置或来源无效 = tr("errors.画布位置或来源无效")
    static let 找不到引用 = tr("errors.找不到引用")
    static let 这份材料的版本已无法打开 = tr("errors.这份材料的版本已无法打开")
    static let 本题已引用这段原文 = tr("errors.本题已引用这段原文")
    static let 这份草稿已另行提交 = tr("errors.这份草稿已另行提交")
    static let 问题为空或草稿已改变 = tr("errors.问题为空或草稿已改变")
    static let 草稿已改变 = tr("errors.草稿已改变")
    static let 草稿已改变2 = tr("errors.草稿已改变2")
    static let 该问题或灵感的版本无法打开 = tr("errors.该问题或灵感的版本无法打开")
    static let 回答需要先生成并保存一个版本 = tr("errors.回答需要先生成并保存一个版本")
    static let PDF选区来自另一版本 = tr("errors.PDF选区来自另一版本")
    static let 请先保存问题或灵感的当前版本 = tr("errors.请先保存问题或灵感的当前版本")
    static let 这份材料的指定版本已无法打开 = tr("errors.这份材料的指定版本已无法打开")
    static let 找不到建立连线时引用的内容 = tr("errors.找不到建立连线时引用的内容")
    static let 无法读取建立连线时保存的引文 = tr("errors.无法读取建立连线时保存的引文")
    static let 找不到此版本的关系 = tr("errors.找不到此版本的关系")
    static let 这条关系没有可修改的版本 = tr("errors.这条关系没有可修改的版本")
    static let 关系已改变 = tr("errors.关系已改变")
    static let 只能移除连线 = tr("errors.只能移除连线")
    static let 卡片缩放超出可用范围 = tr("errors.卡片缩放超出可用范围")
    static let 移动命令与已保存记录冲突 = tr("errors.移动命令与已保存记录冲突")
    static let 请选择导出文件或目录本身 = tr("errors.请选择导出文件或目录本身")
    static let 文件超过本次1GiB读取上限 = tr("errors.文件超过本次1GiB读取上限")
    static let 请先粘贴文本 = tr("errors.请先粘贴文本")
    static let 请填写可区分导出来源的名称 = tr("errors.请填写可区分导出来源的名称")
    static let 粘贴文本超出读取范围 = tr("errors.粘贴文本超出读取范围")
    static let 单个JSON超过512MiB = tr("errors.单个JSON超过512MiB")
    static let 选择包含当前预览以外的会话 = tr("errors.选择包含当前预览以外的会话")
    static func 暂存原件校验失败(_ value1: String) -> String { tr("errors.暂存原件校验失败", value1) }
    static func 原件字节校验不一致(_ value1: String) -> String { tr("errors.原件字节校验不一致", value1) }
    static let 找不到聊天档案 = tr("errors.找不到聊天档案")
    static let 原件不存在 = tr("errors.原件不存在")
    static func 聊天记录缺少成员(_ value1: String) -> String { tr("errors.聊天记录缺少成员", value1) }
    static func 原消息定位不匹配(_ value1: String) -> String { tr("errors.原消息定位不匹配", value1) }
    static let 聊天记录摘要无效 = tr("errors.聊天记录摘要无效")
    static func 原件校验失败(_ value1: String) -> String { tr("errors.原件校验失败", value1) }
    static let 无法定位原消息版本 = tr("errors.无法定位原消息版本")
    static let 选区必须落在完整字符边界 = tr("errors.选区必须落在完整字符边界")
    static let 该版本片段无法精确定位 = tr("errors.该版本片段无法精确定位")
    static let ZIP目录不完整 = tr("errors.ZIP目录不完整")
    static let ZIP尾部目录损坏 = tr("errors.ZIP尾部目录损坏")
    static let 无法读取分盘 = tr("errors.无法读取分盘")
    static let ZIP成员目录损坏 = tr("errors.ZIP成员目录损坏")
    static let ZIP包含无法识别的文件名 = tr("errors.ZIP包含无法识别的文件名")
    static func ZIP路径(_ value1: String) -> String { tr("errors.ZIP路径", value1) }
    static func 不支持的加密或ZIP64成员(_ value1: String) -> String { tr("errors.不支持的加密或ZIP64成员", value1) }
    static func ZIP超出解压限制(_ value1: String) -> String { tr("errors.ZIP超出解压限制", value1) }
    static let ZIP目录长度不一致 = tr("errors.ZIP目录长度不一致")
    static let 文件头损坏或超出单个成员512MiB限制 = tr("errors.文件头损坏或超出单个成员512MiB限制")
    static let 成员头与目录不一致 = tr("errors.成员头与目录不一致")
    static let 无法初始化解压缩 = tr("errors.无法初始化解压缩")
    static let 压缩数据不完整或解压长度不一致 = tr("errors.压缩数据不完整或解压长度不一致")
    static let 不支持此压缩方法 = tr("errors.不支持此压缩方法")
    static let 大小或CRC校验失败 = tr("errors.大小或CRC校验失败")
    static let 无法读取所选导出目录 = tr("errors.无法读取所选导出目录")
    static func 目录中包含链接(_ value1: String) -> String { tr("errors.目录中包含链接", value1) }
    static func 无法归档目录成员(_ value1: String) -> String { tr("errors.无法归档目录成员", value1) }
    static let 目录中没有JSON文件 = tr("errors.目录中没有JSON文件")
    static func 归档目录超过1GiB(_ value1: String) -> String { tr("errors.归档目录超过1GiB", value1) }
    static let 一次转换需包含1至64项 = tr("errors.一次转换需包含1至64项")
    static let 来源超出本次选定的消息 = tr("errors.来源超出本次选定的消息")
    static let 摘录须与一个精确原句一致 = tr("errors.摘录须与一个精确原句一致")
    static let 此建议已关闭 = tr("errors.此建议已关闭")
    static let 只可放弃尚未应用的建议 = tr("errors.只可放弃尚未应用的建议")
    static let 这份建议尚未应用 = tr("errors.这份建议尚未应用")
    static func 已有后续引用或改动(_ value1: String) -> String { tr("errors.已有后续引用或改动", value1) }
    static let 找不到这项转换 = tr("errors.找不到这项转换")
    static let 引文无法定位到原消息版本 = tr("errors.引文无法定位到原消息版本")
    static let 找不到这份聊天转换建议 = tr("errors.找不到这份聊天转换建议")
    static let 未找到CodexCLI = tr("errors.未找到CodexCLI")
    static let 已选的CodexCLI不可执行 = tr("errors.已选的CodexCLI不可执行")
    static let 请求失败 = tr("errors.请求失败")
    static let 请在终端运行codexlogin = tr("errors.请在终端运行codexlogin")
    static let CodexCLI未返回默认模型 = tr("errors.CodexCLI未返回默认模型")
    static let CodexCLI提前结束 = tr("errors.CodexCLI提前结束")
    static let 本机CodexCLI连接中断 = tr("errors.本机CodexCLI连接中断")
    static let 请选择新的Markdown导出目录 = tr("errors.请选择新的Markdown导出目录")
    static func 无法在导出目录中重现图片路径(_ value1: String) -> String { tr("errors.无法在导出目录中重现图片路径", value1) }
    static let 图片路径与正文冲突 = tr("errors.图片路径与正文冲突")
    static let 两张图片使用了相同的文件名 = tr("errors.两张图片使用了相同的文件名")
    static let 为保留现有文件 = tr("errors.为保留现有文件")
    static let PDF副本写入失败 = tr("errors.PDF副本写入失败")
    static let 导出PDF页数校验失败 = tr("errors.导出PDF页数校验失败")
    static let 所选历史版本无法打开 = tr("errors.所选历史版本无法打开")
    static let 画板需包含1至1200个条目 = tr("errors.画板需包含1至1200个条目")
    static let 画板条目 = tr("errors.画板条目")
    static let 画板条目需要归入分组 = tr("errors.画板条目需要归入分组")
    static let 画板父条目缺失 = tr("errors.画板父条目缺失")
    static let 画板关系无效 = tr("errors.画板关系无效")
    static let 模型返回了无效的画板结构 = tr("errors.模型返回了无效的画板结构")
    static let 墨迹版面无法打开 = tr("errors.墨迹版面无法打开")
    static let PDF页码无效 = tr("errors.PDF页码无效")
    static let 无法保存这张Markdown版面 = tr("errors.无法保存这张Markdown版面")
    static let 需要实际的Markdown正式版本 = tr("errors.需要实际的Markdown正式版本")
    static let 该版面没有快照 = tr("errors.该版面没有快照")
    static let 版面附件校验失败 = tr("errors.版面附件校验失败")
    static let 笔迹超出版面或坐标无效 = tr("errors.笔迹超出版面或坐标无效")
    static let 这笔墨迹已变更 = tr("errors.这笔墨迹已变更")
    static let 授权超出所选动作或材料 = tr("errors.授权超出所选动作或材料")
    static let 授权材料已经改变 = tr("errors.授权材料已经改变")
    static let 卡片位置已改变 = tr("errors.卡片位置已改变")
    static let 缺少卡片位置 = tr("errors.缺少卡片位置")
    static let 排布位置已改变 = tr("errors.排布位置已改变")
    static let 卡片已经分开 = tr("errors.卡片已经分开")
    static let 布局意图超出所选材料 = tr("errors.布局意图超出所选材料")
    static let 模型整理仅接受布局意图 = tr("errors.模型整理仅接受布局意图")
    static let 相邻布局需要另一张所选卡片 = tr("errors.相邻布局需要另一张所选卡片")
    static let 该卡片已固定 = tr("errors.该卡片已固定")
    static let 选择可写入的分组 = tr("errors.选择可写入的分组")
    static let 该语义修改不能提供布局坐标 = tr("errors.该语义修改不能提供布局坐标")
    static func 尚未读取所选版本的PDF文字(_ value1: String) -> String { tr("errors.尚未读取所选版本的PDF文字", value1) }
    static let 所选材料超出本次整理范围 = tr("errors.所选材料超出本次整理范围")
    static let 整理响应缺字段 = tr("errors.整理响应缺字段")
    static let 整理操作类型 = tr("errors.整理操作类型")
    static let 前置操作不存在或形成循环 = tr("errors.前置操作不存在或形成循环")
    static let 提案含有未授权字段或坐标 = tr("errors.提案含有未授权字段或坐标")
    static let 建议中有一张卡片不在所选范围内 = tr("errors.建议中有一张卡片不在所选范围内")
    static let 每张卡片只能移动一次 = tr("errors.每张卡片只能移动一次")
    static let 关系类型无法识别 = tr("errors.关系类型无法识别")
    static let 该材料不能以这种方式修订 = tr("errors.该材料不能以这种方式修订")
    static let 分组超出所选范围 = tr("errors.分组超出所选范围")
    static let 原件与卡片的文档身份不一致 = tr("errors.原件与卡片的文档身份不一致")
    static let 所选页码超出原件 = tr("errors.所选页码超出原件")
    static func 无法打开文件第页(_ value1: String) -> String { tr("errors.无法打开文件第页", value1) }
    static let PDF文字超过本次整理输入预算 = tr("errors.PDF文字超过本次整理输入预算")
    static let 所选版本没有可提取的PDF文字 = tr("errors.所选版本没有可提取的PDF文字")
    static let 所选PDF文字超过本次整理输入预算 = tr("errors.所选PDF文字超过本次整理输入预算")
    static let 找不到卡片上显示的回答记录 = tr("errors.找不到卡片上显示的回答记录")
    static let 请选择1至64张卡片 = tr("errors.请选择1至64张卡片")
    static let 只读材料超出所选卡片 = tr("errors.只读材料超出所选卡片")
    static func 卡片已移除(_ value1: String) -> String { tr("errors.卡片已移除", value1) }
    static let 找不到选定分组 = tr("errors.找不到选定分组")
    static let 请先打开图谱 = tr("errors.请先打开图谱")
    static let 需要提案来源与名称 = tr("errors.需要提案来源与名称")
    static let 同一请求标识已对应其他修改 = tr("errors.同一请求标识已对应其他修改")
    static let 只能调整待决定的提案 = tr("errors.只能调整待决定的提案")
    static let 当前状态无法放弃 = tr("errors.当前状态无法放弃")
    static let 请选择1至64项修改 = tr("errors.请选择1至64项修改")
    static let 选定范围含重复卡片 = tr("errors.选定范围含重复卡片")
    static let 修改超出范围 = tr("errors.修改超出范围")
    static let 移动需要有效的新位置 = tr("errors.移动需要有效的新位置")
    static let 仅能修订已选解释或笔记 = tr("errors.仅能修订已选解释或笔记")
    static let 关系需选定范围内两个不同版本 = tr("errors.关系需选定范围内两个不同版本")
    static let 分组卡片位置无效 = tr("errors.分组卡片位置无效")
    static let 新卡片必须在已选分组中 = tr("errors.新卡片必须在已选分组中")
    static let 同一项修改重复出现 = tr("errors.同一项修改重复出现")
    static let 整理提案不存在 = tr("errors.整理提案不存在")
    static let 无法完整匹配这段描述 = tr("errors.无法完整匹配这段描述")
    static let 此提案已经结束或过时 = tr("errors.此提案已经结束或过时")
    static let 这份资料还没有可引用的版本 = tr("errors.这份资料还没有可引用的版本")
    static let 来源超出本次整理 = tr("errors.来源超出本次整理")
    static let 此修改没有可引用的正式结果 = tr("errors.此修改没有可引用的正式结果")
    static let 正文版本不存在 = tr("errors.正文版本不存在")
    static let 只能撤回已应用的整理 = tr("errors.只能撤回已应用的整理")
    static let 请选择本批次内的操作 = tr("errors.请选择本批次内的操作")
    static let 其他修改依赖所选步骤 = tr("errors.其他修改依赖所选步骤")
    static let 所选页面不属于当前原件 = tr("errors.所选页面不属于当前原件")
    static let 选区截断了字符或超出页面范围 = tr("errors.选区截断了字符或超出页面范围")
    static let 此处没有可选文字 = tr("errors.此处没有可选文字")
    static let 这一版本未能精确定位引文 = tr("errors.这一版本未能精确定位引文")
    static let 选区与保存的引文不一致 = tr("errors.选区与保存的引文不一致")
    static let 此PDF需要密码 = tr("errors.此PDF需要密码")
    static let 密码未能解锁此PDF = tr("errors.密码未能解锁此PDF")
    static let 无法解析PDF = tr("errors.无法解析PDF")
    static let PDF没有可读取的页 = tr("errors.PDF没有可读取的页")
    static let 请先停止这个问题正在进行的生成 = tr("errors.请先停止这个问题正在进行的生成")
    static let 内容状态已变更 = tr("errors.内容状态已变更")
    static let 无法识别这个图谱 = tr("errors.无法识别这个图谱")
    static let 恢复点目录须位于当前图谱之外 = tr("errors.恢复点目录须位于当前图谱之外")
    static let 恢复点目录不能是链接 = tr("errors.恢复点目录不能是链接")
    static let 恢复点目录包含无效清单 = tr("errors.恢复点目录包含无效清单")
    static let 保留数量应在1到365之间 = tr("errors.保留数量应在1到365之间")
    static let 请先停止正在生成的回答 = tr("errors.请先停止正在生成的回答")
    static let 输入的图谱名称不匹配 = tr("errors.输入的图谱名称不匹配")
    static let 图谱文件夹里还有其他文件 = tr("errors.图谱文件夹里还有其他文件")
    static func 附件文件夹里还有其他内容(_ value1: String) -> String { tr("errors.附件文件夹里还有其他内容", value1) }
    static func 附件文件夹里还有其他文件(_ value1: String) -> String { tr("errors.附件文件夹里还有其他文件", value1) }
    static let 恢复点已被外部修改 = tr("errors.恢复点已被外部修改")
    static func 解压长度超过目录记录(_ value1: String) -> String { tr("errors.解压长度超过目录记录", value1) }
    static func ZIP成员不完整(_ value1: String) -> String { tr("errors.ZIP成员不完整", value1) }
    static func ZIP路径2(_ value1: String) -> String { tr("errors.ZIP路径2", value1) }
    static func 附件不可读(_ value1: String) -> String { tr("errors.附件不可读", value1) }
    static func 写入时附件长度发生变化(_ value1: String) -> String { tr("errors.写入时附件长度发生变化", value1) }
    static let 请输入HTTPS服务地址 = tr("errors.请输入HTTPS服务地址")
    static let 模型或账号已改变 = tr("errors.模型或账号已改变")
    static let 请在服务允许的范围内设置正数输出预算 = tr("errors.请在服务允许的范围内设置正数输出预算")
    static let 请输入服务中的模型名称 = tr("errors.请输入服务中的模型名称")
    static let 服务未接受凭据 = tr("errors.服务未接受凭据")
    static let 当前账号无权使用这项服务 = tr("errors.当前账号无权使用这项服务")
    static let 服务限制了本次请求 = tr("errors.服务限制了本次请求")
    static func 暂时连不上模型服务(_ value1: String) -> String { tr("errors.暂时连不上模型服务", value1) }
    static func 请求未完成(_ value1: String) -> String { tr("errors.请求未完成", value1) }
    static let 服务返回的内容不符合ChatCompletion = tr("errors.服务返回的内容不符合ChatCompletion")
    static let 模型已结束生成 = tr("errors.模型已结束生成")
    static let 模型服务在生成途中返回了错误 = tr("errors.模型服务在生成途中返回了错误")
    static let 模型服务报告余额或可用额度不足 = tr("errors.模型服务报告余额或可用额度不足")
    static let 模型服务未接受本次身份验证 = tr("errors.模型服务未接受本次身份验证")
    static let 模型服务暂时限制请求频率 = tr("errors.模型服务暂时限制请求频率")
    static let 连接在生成结束前中断 = tr("errors.连接在生成结束前中断")
    static let 服务提前结束了回答 = tr("errors.服务提前结束了回答")
    static func 钥匙串操作失败(_ value1: String) -> String { tr("errors.钥匙串操作失败", value1) }
    static let 本机CodexCLI = tr("errors.本机CodexCLI")
    static let ChatGPT套餐 = tr("errors.ChatGPT套餐")
    static let 旧套餐连接已停用 = tr("errors.旧套餐连接已停用")
    static let 普通问答输入预算为1至16000 = tr("errors.普通问答输入预算为1至16000")
    static let 生成记录不存在 = tr("errors.生成记录不存在")
    static let 指定的来源暂无法读取 = tr("errors.指定的来源暂无法读取")
    static let 问题 = tr("errors.问题")
    static let 保存的命令行输入未通过完整性检查 = tr("errors.保存的命令行输入未通过完整性检查")
    static let 无法读取生成时的模型配置 = tr("errors.无法读取生成时的模型配置")
    static let 保存的请求未通过完整性检查 = tr("errors.保存的请求未通过完整性检查")
    static let 描述超过查询扩展预算 = tr("errors.描述超过查询扩展预算")
    static func 扩展服务未完成(_ value1: String) -> String { tr("errors.扩展服务未完成", value1) }
    static let 扩展结果无法解析 = tr("errors.扩展结果无法解析")
    static let 当前范围没有匹配结果 = tr("errors.当前范围没有匹配结果")
    static let 已扩展查询 = tr("errors.已扩展查询")
    static let 候选发送范围已改变 = tr("errors.候选发送范围已改变")
    static let 部分来源无法打开 = tr("errors.部分来源无法打开")
    static func 未能重新排序(_ value1: String) -> String { tr("errors.未能重新排序", value1) }
    static let 模型返回了重复或无法识别的结果 = tr("errors.模型返回了重复或无法识别的结果")
    static let 候选权限已改变 = tr("errors.候选权限已改变")
    static let 该结果属于另一个图谱 = tr("errors.该结果属于另一个图谱")
    static let 来源已变更或无法在当前范围内打开 = tr("errors.来源已变更或无法在当前范围内打开")
    static let 请选择当前图谱中的连线 = tr("errors.请选择当前图谱中的连线")
    static let 关系已变化或超出当前搜索范围 = tr("errors.关系已变化或超出当前搜索范围")
    static let 有卡片超出可读范围 = tr("errors.有卡片超出可读范围")
    static let 可以打开分组查看内容 = tr("errors.可以打开分组查看内容")
    static let 来源范围已变化 = tr("errors.来源范围已变化")
    static let 当前范围内无法打开原版本 = tr("errors.当前范围内无法打开原版本")
    static let 图谱正在另一个窗口或进程中使用 = tr("errors.图谱正在另一个窗口或进程中使用")
    static let 该数据库无法识别 = tr("errors.该数据库无法识别")
    static let 此图谱版本不兼容 = tr("errors.此图谱版本不兼容")
    static let 请先输入问题 = tr("errors.请先输入问题")
    static let 画布草稿和提交内容不一致 = tr("errors.画布草稿和提交内容不一致")
    static let 画布草稿已改变 = tr("errors.画布草稿已改变")
    static let 追问选区与父回答不符 = tr("errors.追问选区与父回答不符")
    static let 引用的材料不可读 = tr("errors.引用的材料不可读")
    static let 问题不存在 = tr("errors.问题不存在")
    static let 这次历史运行未保存完整的模型输入 = tr("errors.这次历史运行未保存完整的模型输入")
    static let 模型或材料权限已变更 = tr("errors.模型或材料权限已变更")
    static let 结束生成时必须提供终止状态 = tr("errors.结束生成时必须提供终止状态")
    static let 没有这次生成记录 = tr("errors.没有这次生成记录")
    static let 无法读取这次生成 = tr("errors.无法读取这次生成")
    static let 原回答尚无文字 = tr("errors.原回答尚无文字")
    static let 选区不属于这次回答 = tr("errors.选区不属于这次回答")
    static let 找不到原来的回答记录 = tr("errors.找不到原来的回答记录")
    static let 待更新的PDF不存在 = tr("errors.待更新的PDF不存在")
    static let PDF卡片来源无效 = tr("errors.PDF卡片来源无效")
    static let 找不到这份PDF的历史版本 = tr("errors.找不到这份PDF的历史版本")
    static let 找不到此版本保存的PDF原件 = tr("errors.找不到此版本保存的PDF原件")
    static let 历史原件实际内容与记录不一致 = tr("errors.历史原件实际内容与记录不一致")
    static let 附件记录缺少合法的SHA256 = tr("errors.附件记录缺少合法的SHA256")
    static let 请输入带主机名的http或https网页地址 = tr("errors.请输入带主机名的http或https网页地址")
    static let 请先在模型设置中保存DeepSeek凭据 = tr("errors.请先在模型设置中保存DeepSeek凭据")
    static let 研究查询限1至128个字符 = tr("errors.研究查询限1至128个字符")
    static let 网页读取未返回正文 = tr("errors.网页读取未返回正文")
    static let 请粘贴实际取得的正文 = tr("errors.请粘贴实际取得的正文")
    static let 这项研究不存在 = tr("errors.这项研究不存在")
    static let 本次研究已取消或已用完调用次数 = tr("errors.本次研究已取消或已用完调用次数")
    static let 所选引文必须来自已读取的网页正文 = tr("errors.所选引文必须来自已读取的网页正文")
    static let 请先保存Markdown草稿 = tr("errors.请先保存Markdown草稿")
    static let 写作材料已无法打开 = tr("errors.写作材料已无法打开")
    static let 这份草稿或正式版本已在别处修改 = tr("errors.这份草稿或正式版本已在别处修改")
    static let 此Markdown版本无法打开 = tr("errors.此Markdown版本无法打开")
    static let 该文件不是UTF8Markdown = tr("errors.该文件不是UTF8Markdown")
    static let 回来源文档未保存 = tr("errors.回来源文档未保存")
    static let 草稿为空或已改变 = tr("errors.草稿为空或已改变")
    static let Markdown块范围与当前草稿不一致 = tr("errors.Markdown块范围与当前草稿不一致")
    static let 请先选择正式版本中的文字 = tr("errors.请先选择正式版本中的文字")
    static let 这个选区与文档版本不一致 = tr("errors.这个选区与文档版本不一致")
    static let 选区无法逐字对应当前版面 = tr("errors.选区无法逐字对应当前版面")
    static let 请填写批注内容 = tr("errors.请填写批注内容")
    static let 无法确定批注的文档 = tr("errors.无法确定批注的文档")
    static let 此批注没有文字选区 = tr("errors.此批注没有文字选区")
    static let 批注已经改变 = tr("errors.批注已经改变")
    static let 请在该文档的当前正式版本中重新选择 = tr("errors.请在该文档的当前正式版本中重新选择")
    static let 找不到原先引用的文字 = tr("errors.找不到原先引用的文字")
    static let 未能打开这一页 = tr("errors.未能打开这一页")
    static let 所选区域不在原页 = tr("errors.所选区域不在原页")
    static let 临时附件未通过校验 = tr("errors.临时附件未通过校验")
    static let 已有附件未通过校验 = tr("errors.已有附件未通过校验")
    static let 图像地址无效 = tr("errors.图像地址无效")
    static let 此版本未附带该图像 = tr("errors.此版本未附带该图像")
    static let 图像内容未通过校验 = tr("errors.图像内容未通过校验")
  }

  enum Titles {
    static let coreMechanic = tr("titles.tag.coreMechanic")
    static let pending = pendingName()
    static func pendingName(language: String? = nil) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("titles.tag.pending")
    }
    static let approved = approvedName()
    static func approvedName(language: String? = nil) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("titles.tag.approved")
    }
    static let risk = riskName()
    static func riskName(language: String? = nil) -> String {
      let tr: (String) -> String = { catalog.text($0, language: language) }
      return tr("titles.tag.risk")
    }

    static let 未命名分组 = tr("titles.未命名分组")
    static func 新建分组(_ value1: String) -> String { tr("titles.新建分组", value1) }
    static let 来源标题或类型匹配 = tr("titles.来源标题或类型匹配")
    static let 新建追问 = tr("titles.新建追问")
    static let 未命名Markdown = tr("titles.未命名Markdown")
    static let 未命名会话 = tr("titles.未命名会话")
    static let 未命名内容 = tr("titles.未命名内容")
    static let 未命名图谱 = tr("titles.未命名图谱")
    static func 未命名(_ value1: String) -> String { tr("titles.未命名", value1) }
  }

  enum Relations {
    static let 比较 = tr("relations.比较")
    static let 依赖 = tr("relations.依赖")
    static let 相关 = tr("relations.相关")
    static let 支持 = tr("relations.支持")
    static let 质疑 = tr("relations.质疑")
    static let 类比 = tr("relations.类比")
    static let 重新解释 = tr("relations.重新解释")
  }

  enum Status {
    static func referenceChanged(_ title: String) -> String {
      tr("status.referenceChanged", title)
    }

    static func cardChanged(_ title: String) -> String {
      tr("status.cardChanged", title)
    }

    static func canvasCopy(_ title: String) -> String { tr("status.canvasCopy", title) }
    static let 设计画板 = tr("status.设计画板")
    static func 第页(_ value1: String) -> String { tr("status.第页", value1) }
    static func 第张(_ value1: String, _ value2: String) -> String { tr("status.第张", value1, value2) }
    static let 上方 = tr("status.上方")
    static let 下方 = tr("status.下方")
    static let 左侧 = tr("status.左侧")
    static let 右侧 = tr("status.右侧")
    static let 放到画布 = tr("status.放到画布")
    static let 引用 = tr("status.引用")
    static let 提问时引用的材料 = tr("status.提问时引用的材料")
    static let 追问 = tr("status.追问")
    static let 引自 = tr("status.引自")
    static let 从当时的回答继续提问 = tr("status.从当时的回答继续提问")
    static let 提问时绑定的原文版本 = tr("status.提问时绑定的原文版本")
    static let 关系 = tr("status.关系")
    static let 从所选版本手动留下问题 = tr("status.从所选版本手动留下问题")
    static let 建立连线 = tr("status.建立连线")
    static let 移动卡片 = tr("status.移动卡片")
    static let 移出分组 = tr("status.移出分组")
    static let 随回答长高 = tr("status.随回答长高")
    static let 固定阅读窗 = tr("status.固定阅读窗")
    static let 调整阅读窗 = tr("status.调整阅读窗")
    static let 正在创建数据库一致快照 = tr("status.正在创建数据库一致快照")
    static func 校验附件(_ value1: String, _ value2: String) -> String { tr("status.校验附件", value1, value2) }
    static let 正在写入并检查备份 = tr("status.正在写入并检查备份")
    static let 正在保存已核验的备份 = tr("status.正在保存已核验的备份")
    static let 检查图谱备份与清单 = tr("status.检查图谱备份与清单")
    static func 校验并恢复(_ value1: String) -> String { tr("status.校验并恢复", value1) }
    static let 正在检查图谱数据和附件 = tr("status.正在检查图谱数据和附件")
    static let 重建恢复副本的检索索引 = tr("status.重建恢复副本的检索索引")
    static let 登记恢复副本 = tr("status.登记恢复副本")
    static let 此版本缺少图谱备份必须的能力 = tr("status.此版本缺少图谱备份必须的能力")
    static let 编辑分组名称与边界 = tr("status.编辑分组名称与边界")
    static let 调整分组边界 = tr("status.调整分组边界")
    static let 折叠分组 = tr("status.折叠分组")
    static let 展开分组 = tr("status.展开分组")
    static let 改变分组嵌套 = tr("status.改变分组嵌套")
    static let 整体移动分组与卡片 = tr("status.整体移动分组与卡片")
    static let 移入分组 = tr("status.移入分组")
    static let 归入分组 = tr("status.归入分组")
    static let 移出分组并保留卡片 = tr("status.移出分组并保留卡片")
    static let 在分组中添加引用卡片 = tr("status.在分组中添加引用卡片")
    static let 粘贴卡片引用 = tr("status.粘贴卡片引用")
    static let 移出画布 = tr("status.移出画布")
    static let 未分组 = tr("status.未分组")
    static let 相关词项匹配 = tr("status.相关词项匹配")
    static let 原文词项匹配 = tr("status.原文词项匹配")
    static let 本机语义匹配 = tr("status.本机语义匹配")
    static let 设计资料 = tr("status.设计资料")
    static let 流程图 = tr("status.流程图")
    static let 代码 = tr("status.代码")
    static let 数值表 = tr("status.数值表")
    static let 参考图 = tr("status.参考图")
    static let 插入图片 = tr("status.插入图片")
    static let 插入流程图 = tr("status.插入流程图")
    static let 便签 = tr("status.便签")
    static let 添加便签 = tr("status.添加便签")
    static let 新条目 = tr("status.新条目")
    static let 添加子条目 = tr("status.添加子条目")
    static let 添加同级条目 = tr("status.添加同级条目")
    static let 编辑画布条目 = tr("status.编辑画布条目")
    static let 插图 = tr("status.插图")
    static let 待确认 = tr("status.待确认")
    static let 有风险 = tr("status.有风险")
    static let 待修改 = tr("status.待修改")
    static let 已定稿 = tr("status.已定稿")
    static let 记疑问 = tr("status.记疑问")
    static let 编辑疑问 = tr("status.编辑疑问")
    static let 删除疑问 = tr("status.删除疑问")
    static let 解决疑问 = tr("status.解决疑问")
    static let 重开疑问 = tr("status.重开疑问")
    static let 待确认与风险项 = tr("status.待确认与风险项")
    static let 待修改项 = tr("status.待修改项")
    static let 已解决与结论 = tr("status.已解决与结论")
    static func 会议纪要(_ value1: String) -> String { tr("status.会议纪要", value1) }
    static func 结论(_ value1: String) -> String { tr("status.结论", value1) }
    static let 更新设计画板 = tr("status.更新设计画板")
    static let 展开设计画板 = tr("status.展开设计画板")
    static let 切换阅读 = tr("status.切换阅读")
    static let 腾出阅读空间 = tr("status.腾出阅读空间")
    static let 折叠追问 = tr("status.折叠追问")
    static let 展开追问 = tr("status.展开追问")
    static let 整理排版 = tr("status.整理排版")
    static let 原文 = tr("status.原文")
    static let 保存问题 = tr("status.保存问题")
    static func 版本(_ value1: String) -> String { tr("status.版本", value1) }
    static let 关联整份文档 = tr("status.关联整份文档")
    static func 第页2(_ value1: String) -> String { tr("status.第页2", value1) }
    static let 修改连线 = tr("status.修改连线")
    static let 移除连线 = tr("status.移除连线")
    static let 目录快照zip = tr("status.目录快照zip")
    static let 粘贴文本txt = tr("status.粘贴文本txt")
    static func 未识别会话结构原字段随原件保存(_ value1: String) -> String { tr("status.未识别会话结构原字段随原件保存", value1) }
    static func 无法识别会话原字段保留在原件(_ value1: String, _ value2: String) -> String { tr("status.无法识别会话原字段保留在原件", value1, value2) }
    static func 包内会话标识重复未覆盖先前会话(_ value1: String, _ value2: String) -> String { tr("status.包内会话标识重复未覆盖先前会话", value1, value2) }
    static func 未找到支持的会话记录可仅保存原件(_ value1: String) -> String { tr("status.未找到支持的会话记录可仅保存原件", value1) }
    static func 无法识别消息记录(_ value1: String) -> String { tr("status.无法识别消息记录", value1) }
    static func 消息结构无法识别(_ value1: String, _ value2: String) -> String { tr("status.消息结构无法识别", value1, value2) }
    static func 重复消息标识原始两项保留在文件中(_ value1: String, _ value2: String) -> String { tr("status.重复消息标识原始两项保留在文件中", value1, value2) }
    static let 原文摘录 = tr("status.原文摘录")
    static let 手写综合解释 = tr("status.手写综合解释")
    static let 手写补充问题 = tr("status.手写补充问题")
    static func 导出自LivingAtlas(_ value1: String, _ value2: String) -> String { tr("status.导出自LivingAtlas", value1, value2) }
    static let 原聊天消息 = tr("status.原聊天消息")
    static let 来源内容 = tr("status.来源内容")
    static func 第页3(_ value1: String) -> String { tr("status.第页3", value1) }
    static let 已授权范围 = tr("status.已授权范围")
    static let 待决定范围 = tr("status.待决定范围")
    static let 排开重叠卡片 = tr("status.排开重叠卡片")
    static let 排开重叠 = tr("status.排开重叠")
    static let 最新 = tr("status.最新")
    static let 固定 = tr("status.固定")
    static let 历史 = tr("status.历史")
    static func 张卡片共用正文(_ value1: String) -> String { tr("status.张卡片共用正文", value1) }
    static let 移开重叠卡片 = tr("status.移开重叠卡片")
    static let 修订解释 = tr("status.修订解释")
    static let 添加到分组 = tr("status.添加到分组")
    static let 建立关系 = tr("status.建立关系")
    static let 由当时选取的回答继续 = tr("status.由当时选取的回答继续")
    static let 修订 = tr("status.修订")
    static let 授权已变更 = tr("status.授权已变更")
    static let 卡片位置或状态已经改变 = tr("status.卡片位置或状态已经改变")
    static let 正文版本已经改变 = tr("status.正文版本已经改变")
    static let 有活动草稿 = tr("status.有活动草稿")
    static let 连线引用的内容已变更 = tr("status.连线引用的内容已变更")
    static let 分组已经改变 = tr("status.分组已经改变")
    static let 分组已有此内容的卡片 = tr("status.分组已有此内容的卡片")
    static let 移动后卡片有新编辑 = tr("status.移动后卡片有新编辑")
    static let 原卡片标识已被重新使用 = tr("status.原卡片标识已被重新使用")
    static let 原分组已经移除 = tr("status.原分组已经移除")
    static let 正文有后续修改 = tr("status.正文有后续修改")
    static let 正文有活动草稿 = tr("status.正文有活动草稿")
    static let 这个版本已被后续问题或其他内容引用 = tr("status.这个版本已被后续问题或其他内容引用")
    static let 关系已经更新 = tr("status.关系已经更新")
    static let 关系版本已有后续引用 = tr("status.关系版本已有后续引用")
    static let 新增卡片或成员已被修改 = tr("status.新增卡片或成员已被修改")
    static let 同一归属还有后续卡片 = tr("status.同一归属还有后续卡片")
    static func 撤回(_ value1: String) -> String { tr("status.撤回", value1) }
    static let 聊天记录 = tr("status.聊天记录")
    static let ZIP处理失败 = tr("status.ZIP处理失败")
    static let 未知错误 = tr("status.未知错误")
    static func 版本2(_ value1: String) -> String { tr("status.版本2", value1) }
    static let 版本3 = tr("status.版本3")
    static func 模型重排(_ value1: String) -> String { tr("status.模型重排", value1) }
    static let 模型未找到可靠匹配 = tr("status.模型未找到可靠匹配")
    static let 模型已完成候选重排 = tr("status.模型已完成候选重排")
    static let 问答与灵感 = tr("status.问答与灵感")
    static let 网页来源 = tr("status.网页来源")
    static let 档案消息 = tr("status.档案消息")
    static let 文字批注 = tr("status.文字批注")
    static let 连线 = tr("status.连线")
    static let 分组 = tr("status.分组")
    static let 提交时的搜索引文 = tr("status.提交时的搜索引文")
    static let 网页 = tr("status.网页")
    static let 灵感 = tr("status.灵感")
    static let 问题 = tr("status.问题")
    static let 无法打开固定版本 = tr("status.无法打开固定版本")
    static func 最新2(_ value1: String) -> String { tr("status.最新2", value1) }
    static let 草稿 = tr("status.草稿")
    static let 草稿2 = tr("status.草稿2")
    static func 独立副本(_ value1: String) -> String { tr("status.独立副本", value1) }
    static let 高亮 = tr("status.高亮")
    static let 划线 = tr("status.划线")
    static func 第页的框选范围(_ value1: String) -> String { tr("status.第页的框选范围", value1) }
  }
}
