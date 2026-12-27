import AtlasCore

struct AppChangelogEntry: Identifiable, Equatable {
  let version: String
  let date: String
  let headline: String
  let highlights: [String]

  var id: String { version }

  var formattedNotes: String {
    headline + "\n\n" + highlights.map { "• \($0)" }.joined(separator: "\n")
  }
}

enum ReleaseNotesCatalog {
  static let entries: [AppChangelogEntry] = [
    AppChangelogEntry(
      version: "0.74.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0740Headline,
      highlights: [
        AtlasL10n.Changelog.v0740SwitcherDueBadges,
        AtlasL10n.Changelog.v0740ArchivalBoardSheets,
      ]
    ),
    AppChangelogEntry(
      version: "0.73.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0730Headline,
      highlights: [
        AtlasL10n.Changelog.v0730BoardSummaryCLI,
        AtlasL10n.Changelog.v0730OutlineRecallFilter,
      ]
    ),
    AppChangelogEntry(
      version: "0.72.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0720Headline,
      highlights: [
        AtlasL10n.Changelog.v0720StudySpotlight,
        AtlasL10n.Changelog.v0720RelationsLockCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.71.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0710Headline,
      highlights: [
        AtlasL10n.Changelog.v0710SearchToRecall,
        AtlasL10n.Changelog.v0710RecallSessionFluidity,
      ]
    ),
    AppChangelogEntry(
      version: "0.70.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0700Headline,
      highlights: [
        AtlasL10n.Changelog.v0700InAppClozeProgress,
        AtlasL10n.Changelog.v0700MilestoneSweep,
      ]
    ),
    AppChangelogEntry(
      version: "0.69.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0690Headline,
      highlights: [
        AtlasL10n.Changelog.v0690OfflineClozeProgress,
        AtlasL10n.Changelog.v0690HTMLBrassCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.68.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0680Headline,
      highlights: [
        AtlasL10n.Changelog.v0680MenuBarQuickSend,
        AtlasL10n.Changelog.v0680StorefrontRefresh,
      ]
    ),
    AppChangelogEntry(
      version: "0.67.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0670Headline,
      highlights: [
        AtlasL10n.Changelog.v0670InboxClozePromotion,
        AtlasL10n.Changelog.v0670CaptureSegmentedCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.66.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0660Headline,
      highlights: [
        AtlasL10n.Changelog.v0660TableBatchSelectAll,
        AtlasL10n.Changelog.v0660GraphRadarCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.65.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0650Headline,
      highlights: [
        AtlasL10n.Changelog.v0650BacklinksCLI,
        AtlasL10n.Changelog.v0650MilestoneSweep,
      ]
    ),
    AppChangelogEntry(
      version: "0.64.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0640Headline,
      highlights: [
        AtlasL10n.Changelog.v0640WritingBacklinks,
        AtlasL10n.Changelog.v0640TwinFolioCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.63.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0630Headline,
      highlights: [
        AtlasL10n.Changelog.v0630BoardClozeLock,
        AtlasL10n.Changelog.v0630ReadingPaperCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.62.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0620Headline,
      highlights: [
        AtlasL10n.Changelog.v0620ClozeAuthoring,
        AtlasL10n.Changelog.v0620StorefrontShowcase,
      ]
    ),
    AppChangelogEntry(
      version: "0.61.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0610Headline,
      highlights: [
        AtlasL10n.Changelog.v0610SegmentedCraft,
        AtlasL10n.Changelog.v0610BlackboardGuide,
      ]
    ),
    AppChangelogEntry(
      version: "0.60.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0600Headline,
      highlights: [
        AtlasL10n.Changelog.v0600WritingClozeStudy,
        AtlasL10n.Changelog.v0600MilestoneHealth,
      ]
    ),
    AppChangelogEntry(
      version: "0.59.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0590Headline,
      highlights: [
        AtlasL10n.Changelog.v0590JournalCLI,
        AtlasL10n.Changelog.v0590FinalCraftClosure,
      ]
    ),
    AppChangelogEntry(
      version: "0.58.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0580Headline,
      highlights: [
        AtlasL10n.Changelog.v0580CitationsCLI,
        AtlasL10n.Changelog.v0580PresentationShortcuts,
      ]
    ),
    AppChangelogEntry(
      version: "0.57.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0570Headline,
      highlights: [
        AtlasL10n.Changelog.v0570CircularPills,
        AtlasL10n.Changelog.v0570RegressionGuard,
      ]
    ),
    AppChangelogEntry(
      version: "0.56.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0560Headline,
      highlights: [
        AtlasL10n.Changelog.v0560BoardTableCLI,
        AtlasL10n.Changelog.v0560TeleprompterCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.55.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0550Headline,
      highlights: [
        AtlasL10n.Changelog.v0550RelationsHistory,
        AtlasL10n.Changelog.v0550InboxFolio,
      ]
    ),
    AppChangelogEntry(
      version: "0.54.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0540Headline,
      highlights: [
        AtlasL10n.Changelog.v0540TableExport,
        AtlasL10n.Changelog.v0540LensesComplete,
      ]
    ),
    AppChangelogEntry(
      version: "0.53.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0530Headline,
      highlights: [
        AtlasL10n.Changelog.v0530BlackboardWelcome,
        AtlasL10n.Changelog.v0530SettingsKeycaps,
      ]
    ),
    AppChangelogEntry(
      version: "0.52.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0520Headline,
      highlights: [
        AtlasL10n.Changelog.v0520OfflineClozeStudy,
        AtlasL10n.Changelog.v0520GraphHairline,
      ]
    ),
    AppChangelogEntry(
      version: "0.51.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0510Headline,
      highlights: [
        AtlasL10n.Changelog.v0510HTMLClozeTime,
        AtlasL10n.Changelog.v0510ObsidianSkill,
      ]
    ),
    AppChangelogEntry(
      version: "0.50.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0500Headline,
      highlights: [
        AtlasL10n.Changelog.v0500RecallExport,
        AtlasL10n.Changelog.v0500MilestoneBaseline,
      ]
    ),
    AppChangelogEntry(
      version: "0.49.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0490Headline,
      highlights: [
        AtlasL10n.Changelog.v0490LectureInkCraft,
        AtlasL10n.Changelog.v0490StorefrontThesisSync,
      ]
    ),
    AppChangelogEntry(
      version: "0.48.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0480Headline,
      highlights: [
        AtlasL10n.Changelog.v0480QuickCaptureRecall,
        AtlasL10n.Changelog.v0480FloatingCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.47.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0470Headline,
      highlights: [
        AtlasL10n.Changelog.v0470BoardEssayCLI,
        AtlasL10n.Changelog.v0470ColophonJump,
        AtlasL10n.Changelog.v0470SpotlightCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.46.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0460Headline,
      highlights: [
        AtlasL10n.Changelog.v0460HeadingJump,
        AtlasL10n.Changelog.v0460SheetsFinal,
      ]
    ),
    AppChangelogEntry(
      version: "0.45.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0450Headline,
      highlights: [
        AtlasL10n.Changelog.v0450PaletteRecall,
        AtlasL10n.Changelog.v0450WelcomeStorefront,
      ]
    ),
    AppChangelogEntry(
      version: "0.44.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0440Headline,
      highlights: [
        AtlasL10n.Changelog.v0440VideoShortcut,
        AtlasL10n.Changelog.v0440GalleryMediaCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.43.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0430Headline,
      highlights: [
        AtlasL10n.Changelog.v0430InlineAICloze,
        AtlasL10n.Changelog.v0430MinimapAtelier,
      ]
    ),
    AppChangelogEntry(
      version: "0.42.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0420Headline,
      highlights: [
        AtlasL10n.Changelog.v0420WritingColophon,
        AtlasL10n.Changelog.v0420DesksCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.41.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0410Headline,
      highlights: [
        AtlasL10n.Changelog.v0410BatchRecall,
        AtlasL10n.Changelog.v0410GalleryStoryboard,
      ]
    ),
    AppChangelogEntry(
      version: "0.40.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0400Headline,
      highlights: [
        AtlasL10n.Changelog.v0400AgentBridgesRecall,
        AtlasL10n.Changelog.v0400ArchivalUnification,
      ]
    ),
    AppChangelogEntry(
      version: "0.39.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0390Headline,
      highlights: [
        AtlasL10n.Changelog.v0390AudioPin,
        AtlasL10n.Changelog.v0390UtilitySheets,
      ]
    ),
    AppChangelogEntry(
      version: "0.38.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0380Headline,
      highlights: [
        AtlasL10n.Changelog.v0380Timestamps,
        AtlasL10n.Changelog.v0380ArchivalCraft,
      ]
    ),
    AppChangelogEntry(
      version: "0.37.0", date: "2026-12-27", headline: AtlasL10n.Changelog.v0370Headline,
      highlights: [
        AtlasL10n.Changelog.v0370SemanticBridge,
        AtlasL10n.Changelog.v0370TrailEssay,
        AtlasL10n.Changelog.v0370CraftHardening,
      ]
    ),
    AppChangelogEntry(
      version: "0.36.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0360Headline,
      highlights: [
        AtlasL10n.Changelog.v0360TableKanban,
        AtlasL10n.Changelog.v0360RecallGraph,
        AtlasL10n.Changelog.v0360Hardening,
      ]
    ),
    AppChangelogEntry(
      version: "0.35.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0350Headline,
      highlights: [
        AtlasL10n.Changelog.v0350LocalGraph,
        AtlasL10n.Changelog.v0350DailyJournal,
        AtlasL10n.Changelog.v0350CitationsGrid,
      ]
    ),
    AppChangelogEntry(
      version: "0.34.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0340Headline,
      highlights: [
        AtlasL10n.Changelog.v0340InlineAI,
        AtlasL10n.Changelog.v0340AnalogyUnlinked,
        AtlasL10n.Changelog.v0340ReadingStudio,
      ]
    ),
    AppChangelogEntry(
      version: "0.33.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0330Headline,
      highlights: [
        AtlasL10n.Changelog.v0330WritingExcerpt,
        AtlasL10n.Changelog.v0330BacklinksSynthesis,
        AtlasL10n.Changelog.v0330StemResizeReplay,
      ]
    ),
    AppChangelogEntry(
      version: "0.32.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0320Headline,
      highlights: [
        AtlasL10n.Changelog.v0320SynthesisLayouts,
        AtlasL10n.Changelog.v0320SlashSnap,
        AtlasL10n.Changelog.v0320StemReplay,
      ]
    ),
    AppChangelogEntry(
      version: "0.31.1", date: "2026-12-26", headline: AtlasL10n.Changelog.v0311Headline,
      highlights: [
        AtlasL10n.Changelog.v0311LectureVision,
        AtlasL10n.Changelog.v0311DarkPolish,
      ]
    ),
    AppChangelogEntry(
      version: "0.31.0", date: "2026-12-26", headline: AtlasL10n.Changelog.v0310Headline,
      highlights: [
        AtlasL10n.Changelog.v0310Workspace,
        AtlasL10n.Changelog.v0310Workflows,
        AtlasL10n.Changelog.v0310Lecture,
        AtlasL10n.Changelog.v0310SearchPerf,
      ]
    ),
    AppChangelogEntry(
      version: "0.30.0", date: "2026-12-02", headline: AtlasL10n.Changelog.v0300Headline,
      highlights: [
        AtlasL10n.Changelog.v0300RichMedia,
        AtlasL10n.Changelog.v0300Lightbox,
      ]
    ),
    AppChangelogEntry(
      version: "0.29.0", date: "2026-12-02", headline: AtlasL10n.Changelog.v0290Headline,
      highlights: [
        AtlasL10n.Changelog.v0290MinimapBatch,
        AtlasL10n.Changelog.v0290LinksCapture,
      ]
    ),
    AppChangelogEntry(
      version: "0.28.0", date: "2026-12-02", headline: AtlasL10n.Changelog.v0280Headline,
      highlights: [
        AtlasL10n.Changelog.v0280ReviewHub,
        AtlasL10n.Changelog.v0280Templates,
        AtlasL10n.Changelog.v0280Diff,
      ]
    ),
    AppChangelogEntry(
      version: "0.27.0", date: "2026-12-02", headline: AtlasL10n.Changelog.v0270Headline,
      highlights: [
        AtlasL10n.Changelog.v0270DarkTheme,
        AtlasL10n.Changelog.v0270SpotlightTour,
        AtlasL10n.Changelog.v0270Marketplace,
        AtlasL10n.Changelog.v0270Pupu,
        AtlasL10n.Changelog.v0270BoardSync,
        AtlasL10n.Changelog.v0270ExportLocale,
      ]
    ),
    AppChangelogEntry(
      version: "0.26.6", date: "2026-12-02", headline: AtlasL10n.Changelog.v0266Headline,
      highlights: [
        AtlasL10n.Changelog.v0266Workbench,
        AtlasL10n.Changelog.v0266KeepAlive,
        AtlasL10n.Changelog.v0266CLI,
      ]
    ),
    AppChangelogEntry(
      version: "0.26.5", date: "2026-12-02", headline: AtlasL10n.Changelog.v0265Headline,
      highlights: [
        AtlasL10n.Changelog.v0265Pupu,
        AtlasL10n.Changelog.v0265Trackpad,
        AtlasL10n.Changelog.v0265ExportAll,
      ]
    ),
    AppChangelogEntry(
      version: "0.26.4", date: "2026-12-01", headline: AtlasL10n.Changelog.v0264Headline,
      highlights: [AtlasL10n.Changelog.v0264MarksCrash]
    ),
    AppChangelogEntry(
      version: "0.26.3", date: "2026-12-01", headline: AtlasL10n.Changelog.v0263Headline,
      highlights: [
        AtlasL10n.Changelog.v0263Plugins, AtlasL10n.Changelog.v0263Sketch,
        AtlasL10n.Changelog.v0263Navigation, AtlasL10n.Changelog.v0263Widget,
        AtlasL10n.Changelog.v0263Snapshot, AtlasL10n.Changelog.v0263Status,
      ]
    ),
    AppChangelogEntry(
      version: "0.26.2", date: "2026-12-01", headline: AtlasL10n.Changelog.v0262Headline,
      highlights: [
        AtlasL10n.Changelog.v0262Sidebar,
        AtlasL10n.Changelog.v0262LocalExport,
        AtlasL10n.Changelog.v0262Share,
        AtlasL10n.Changelog.v0262UpdateNotes,
      ]
    ),
    AppChangelogEntry(
      version: "0.26.1", date: "2026-12-01", headline: AtlasL10n.Changelog.v0261Headline,
      highlights: [AtlasL10n.Changelog.v0261Performance, AtlasL10n.Changelog.v0261Verification]
    ),
    AppChangelogEntry(
      version: "0.26.0", date: "2026-11-30", headline: AtlasL10n.Changelog.v0260Headline,
      highlights: [AtlasL10n.Changelog.v0260Updater, AtlasL10n.Changelog.v0260Integrations]
    ),
  ]

  static func entry(for version: String) -> AppChangelogEntry? {
    guard let normalized = SemanticVersion(version)?.description else { return nil }
    return entries.first { $0.version == normalized }
  }

  static func formattedNotes(for version: String) -> String {
    entry(for: version)?.formattedNotes ?? ""
  }
}
