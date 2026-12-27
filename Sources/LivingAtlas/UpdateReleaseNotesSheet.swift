import AtlasCore
import SwiftUI

struct UpdateReleaseNotesSheet: View {
  enum Mode {
    case installed(InstalledUpdateNotice)
    case available(AppUpdateRelease)
    case history

    var height: CGFloat {
      if case .history = self { return 508 }
      return 452
    }

    var title: String {
      switch self {
      case .installed(let notice): AtlasL10n.Updates.installed(notice.version)
      case .available(let release): AtlasL10n.Updates.available(release.version)
      case .history: AtlasL10n.Updates.releaseNotes
      }
    }
  }

  let mode: Mode
  @ObservedObject var updater: AppUpdateController
  @Environment(\.dismiss) private var dismiss
  @ViewState private var showsHistory = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      AtlasSheetHeader(title: mode.title, icon: "doc.text") {
        if case .installed(let notice) = mode, notice.automatic {
          AtlasStamp(title: AtlasL10n.Updates.automaticallyInstalled, ink: AtlasPalette.blueInk)
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          entries
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 12)
        .padding(.vertical, 2)
        .textSelection(.enabled)
      }
      .defaultScrollAnchor(.top)
      .scrollIndicators(.visible)
      PaperRule()
      footer
    }
    .padding(24)
    .frame(width: 560, height: mode.height)
    .foregroundStyle(AtlasPalette.ink)
    .background {
      AtlasPalette.barFill
      AtlasArt.paper.resizable().opacity(0.08).accessibilityHidden(true)
    }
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
  }

  @ViewBuilder private var entries: some View {
    switch mode {
    case .installed(let notice):
      if let entry = ReleaseNotesCatalog.entry(for: notice.version), entry.formattedNotes == notice.notes {
        ReleaseNotesEntryView(entry: entry, showVersion: false)
      } else {
        notesText(notice.notes)
      }
      if showsHistory {
        ForEach(ReleaseNotesCatalog.entries.filter {
          AppUpdateClient.isNewer(remote: notice.version, current: $0.version)
        }) { entry in
          PaperRule()
          ReleaseNotesEntryView(entry: entry)
        }
      }
    case .available(let release):
      if !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        notesText(release.notes)
      } else if let entry = ReleaseNotesCatalog.entry(for: release.version) {
        ReleaseNotesEntryView(entry: entry, showVersion: false)
      } else {
        notesText("")
      }
    case .history:
      ForEach(Array(ReleaseNotesCatalog.entries.enumerated()), id: \.element.id) { index, entry in
        ReleaseNotesEntryView(entry: entry, isLatest: index == 0)
      }
    }
  }

  private func notesText(_ notes: String) -> some View {
    let text = Self.readableNotes(notes)
    return Text(text.isEmpty ? AtlasL10n.Updates.noNotes : text)
      .font(AtlasTypeface.reading.font(14.5))
      .lineSpacing(5)
      .fixedSize(horizontal: false, vertical: true)
  }

  static func readableNotes(_ notes: String) -> String {
    BoardInlineMarkdown.plainText(notes)
      .replacingOccurrences(of: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @ViewBuilder private var footer: some View {
    switch mode {
    case .installed:
      HStack {
        Button {
          showsHistory.toggle()
        } label: {
          Label(showsHistory ? AtlasL10n.Updates.hideHistory : AtlasL10n.Updates.fullHistory,
            systemImage: showsHistory ? "chevron.up" : "chevron.down")
        }
        .buttonStyle(PaperButton(compact: true))
        Spacer()
        Button(AtlasL10n.Updates.understood) { updater.dismissRecentUpdateNotice() }
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.defaultAction)
      }
      .onExitCommand { updater.dismissRecentUpdateNotice() }
    case .available(let release):
      HStack(spacing: 12) {
        Button(AtlasL10n.Updates.later) { dismiss() }
          .buttonStyle(PaperButton())
          .keyboardShortcut(.cancelAction)
        Spacer()
        releaseAction(for: release)
      }
    case .history:
      HStack {
        Spacer()
        Button(AtlasL10n.Navigation.关闭) { dismiss() }
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.cancelAction)
      }
    }
  }

  @ViewBuilder private func releaseAction(for release: AppUpdateRelease) -> some View {
    switch updater.state {
    case .available(let current) where current == release:
      Button(AtlasL10n.Updates.download) { Task { await updater.download(release) } }
        .buttonStyle(PaperButton(primary: true))
    case .downloading(let current) where current == release:
      ProgressView().controlSize(.small).accessibilityHidden(true)
      Text(AtlasL10n.Updates.downloading(release.version))
        .font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
    case .readyToInstall(let current, _) where current == release:
      Button(AtlasL10n.Updates.installRestart) { updater.installAndRelaunch() }
        .buttonStyle(PaperButton(primary: true))
    case .failed(let message):
      Text(message).font(.system(size: 12)).foregroundStyle(AtlasPalette.terracotta)
        .fixedSize(horizontal: false, vertical: true)
    default:
      EmptyView()
    }
  }
}

private struct ReleaseNotesEntryView: View {
  let entry: AppChangelogEntry
  var showVersion = true
  var isLatest = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        if showVersion {
          AtlasStamp(title: "v\(entry.version)", ink: isLatest ? AtlasPalette.gold : AtlasPalette.blueInk)
        }
        Text(entry.date).font(.system(size: 11.5)).monospacedDigit()
          .foregroundStyle(AtlasPalette.umber)
        Spacer(minLength: 0)
      }
      Text(entry.headline)
        .font(.system(size: 17, weight: .semibold, design: .serif))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      ForEach(entry.highlights.indices, id: \.self) { index in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("•").foregroundStyle(AtlasPalette.linkGold).accessibilityHidden(true)
          Text(entry.highlights[index])
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(AtlasTypeface.reading.font(14))
        .lineSpacing(4)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AtlasPalette.paper.opacity(isLatest ? 0.96 : 0.72), in: shape)
    .overlay {
      shape.strokeBorder(
        isLatest ? AtlasPalette.gold.opacity(0.45) : AtlasPalette.line.opacity(0.38),
        lineWidth: isLatest ? 1.0 : 0.75
      )
    }
  }
}

struct InstalledUpdatePresentation: ViewModifier {
  @ObservedObject var updater: AppUpdateController

  func body(content: Content) -> some View {
    content.sheet(item: Binding(
      get: { updater.recentUpdateNotice },
      set: { if $0 == nil { updater.dismissRecentUpdateNotice() } }
    ), onDismiss: updater.dismissRecentUpdateNotice) { notice in
      UpdateReleaseNotesSheet(mode: .installed(notice), updater: updater)
    }
  }
}

struct UpdateReadyBanner: View {
  @ObservedObject var updater: AppUpdateController
  let compact: Bool
  @ViewState private var previewedRelease: AppUpdateRelease?

  var body: some View {
    Group {
      if case .readyToInstall(let release, _) = updater.state, updater.dismissedBannerVersion != release.version {
        let title = AtlasL10n.Updates.readyBanner(release.version)
        let dismissTitle = AtlasL10n.Updates.dismissBanner(release.version)
        HStack(spacing: 0) {
          Button {
            previewedRelease = release
            updater.showingReleaseNotes = true
          } label: {
            Label(compact ? "v\(release.version)" : title, systemImage: "arrow.down.circle")
              .padding(.leading, 10).padding(.trailing, 7)
              .frame(height: 28).contentShape(Rectangle())
          }
          .accessibilityLabel(title)
          .help(title)
          Rectangle().fill(AtlasPalette.brass.opacity(0.45)).frame(width: 1, height: 12)
          Button {
            updater.dismissBanner(for: release.version)
          } label: {
            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
              .frame(width: 25, height: 28).contentShape(Rectangle())
          }
          .accessibilityLabel(dismissTitle)
          .help(dismissTitle)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(AtlasPalette.blueInk)
        .background(AtlasPalette.stickyPaper, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.brass, lineWidth: 0.85).allowsHitTesting(false) }
        .fixedSize()
      }
    }
    .sheet(isPresented: Binding(
      get: { previewedRelease != nil && updater.showingReleaseNotes },
      set: { updater.showingReleaseNotes = $0 }
    ), onDismiss: { previewedRelease = nil }) {
      if let previewedRelease {
        UpdateReleaseNotesSheet(mode: .available(previewedRelease), updater: updater)
      }
    }
  }
}
