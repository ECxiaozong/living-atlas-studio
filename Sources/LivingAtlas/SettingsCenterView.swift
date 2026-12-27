import AppKit
import AtlasCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
  case models, plugins, agent, backup, general
  var id: Self { self }
  var title: String {
    switch self {
    case .models: AtlasL10n.Center.models
    case .plugins: AtlasL10n.Center.plugins
    case .agent: AtlasL10n.Center.agent
    case .backup: AtlasL10n.Center.backup
    case .general: AtlasL10n.Center.general
    }
  }
  var icon: String {
    switch self {
    case .models: "sparkles"
    case .plugins: "puzzlepiece.extension"
    case .agent: "terminal"
    case .backup: "externaldrive"
    case .general: "keyboard"
    }
  }
}

struct SettingsCenterView: View {
  @EnvironmentObject private var session: Session
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @ViewState private var busy = false
  @ViewState private var modelDraft = APIModelDraft()
  @ViewState private var confirmModel = false
  @ViewState private var nextSection: SettingsSection?
  @ViewState private var saveError: String?

  private func leaveSection(for section: SettingsSection?) {
    nextSection = section
    if modelDraft.dirty { confirmModel = true }
    else { finishNavigation() }
  }

  private func finishNavigation() {
    modelDraft = APIModelDraft()
    if let nextSection { session.settingsSection = nextSection }
    else { dismiss() }
  }

  static func lectureShortcuts(defaults: UserDefaults, directory: URL = LocalPluginRegistry.defaultDirectory) -> [(String, String)] {
    guard LocalPluginRegistry.isLectureStudioEnabled(in: directory, defaults: defaults) else { return [] }
    return [
      (AtlasL10n.Blackboard.charcoal, "⌥1"), (AtlasL10n.Blackboard.vermilion, "⌥2"),
      (AtlasL10n.Classroom.penSlot(3), "⌥3"), (AtlasL10n.Classroom.penSlot(4), "⌥4"),
      (AtlasL10n.Blackboard.marker, "⌥5"), (AtlasL10n.Lecture.prompter, "⌥⌘T")
    ]
  }
  @AppStorage("writing.smoothCaret") private var smoothCaret = true
  @AppStorage(AtlasTypeface.readingStyleKey) private var readingFontStyleRaw = AtlasReadingFontStyle.wenkai.rawValue

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          AtlasCompassEmblem(size: 34)
          Text(AtlasL10n.Center.title).font(AtlasTypeface.reading.font(23))
        }.padding(.horizontal, 10).padding(.vertical, 18)
        ForEach(SettingsSection.allCases) { section in
          let selected = section == session.settingsSection
          Button {
            if !selected { leaveSection(for: section) }
          } label: {
            HStack(spacing: 11) {
              Image(systemName: section.icon).frame(width: 19)
                .foregroundStyle(selected ? (colorScheme == .dark ? AtlasPalette.cream : AtlasPalette.gold) : AtlasPalette.umber)
              Text(section.title).fixedSize(horizontal: true, vertical: false).font(.system(size: 14, weight: selected ? .semibold : .regular))
              Spacer(minLength: 0)
            }.padding(.horizontal, 12).frame(height: 40)
              .foregroundStyle(selected ? AtlasPalette.cream : AtlasPalette.ink)
              .background(selected ? AtlasPalette.blueInk : .clear, in: RoundedRectangle(cornerRadius: 8))
              .contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(busy)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        Spacer()
        AtlasArt.motifPeaks.resizable().scaledToFit().frame(maxWidth: .infinity)
          .opacity(0.65).accessibilityHidden(true)
      }
      .padding(.horizontal, 12).padding(.bottom, 18).frame(width: 196)
      .background(AtlasPalette.paperHeader)
      Rectangle().fill(AtlasPalette.line.opacity(0.65)).frame(width: 1)
      VStack(spacing: 0) {
        HStack {
          Text(session.settingsSection.title).font(AtlasTypeface.reading.font(25).weight(.medium))
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Button(AtlasL10n.Center.done) { leaveSection(for: nil) }.buttonStyle(PaperButton(compact: true))
            .keyboardShortcut(.cancelAction).disabled(busy)
        }.padding(.horizontal, 24).frame(height: 75)
        PaperRule()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            switch session.settingsSection {
            case .models: ModelSettings(draft: $modelDraft, testing: $busy)
            case .plugins: PluginManagerPanel(defaults: session.defaults)
            case .agent:
              AgentAccessPanel(store: session.store, service: session.agentAccess)
              AgentSkillSync(updater: session.updater)
            case .backup: backup
            case .general: general
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }.id(session.settingsSection)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.frame(minWidth: 760, idealWidth: 820, maxWidth: .infinity, minHeight: 540, idealHeight: 580, maxHeight: .infinity)
      .background {
        ZStack {
          AtlasPalette.barFill
          AtlasArt.paper.resizable().opacity(colorScheme == .dark ? 0.035 : 0.09).accessibilityHidden(true)
        }
        .ignoresSafeArea()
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
      .foregroundStyle(AtlasPalette.ink)
      .interactiveDismissDisabled(busy || modelDraft.dirty)
      .alert(modelDraft.needsKeyConfirmation ? AtlasL10n.Settings.confirmKey : AtlasL10n.Settings.saveChanges, isPresented: $confirmModel) {
        Button(AtlasL10n.Center.save) {
          do {
            try modelDraft.save(in: session)
            finishNavigation()
          } catch { saveError = error.localizedDescription }
        }
        Button(AtlasL10n.Canvas.放弃, role: .destructive) { finishNavigation() }
        Button(AtlasL10n.Common.cancel, role: .cancel) {}
      } message: { Text(modelDraft.address) }
      .alert(saveError ?? "", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
        Button(AtlasL10n.Common.cancel, role: .cancel) {}
      }
  }

  @ViewBuilder private var backup: some View {
    if let store = session.store {
      if session.settingsMaterialFirst { materials(store) }
      AtlasSectionCard(title: AtlasL10n.Center.location) {
        HStack {
          Text(store.directory.path).font(AtlasTypeface.code.font(12)).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          Button(AtlasL10n.Center.folder) { NSWorkspace.shared.activateFileViewerSelecting([store.directory]) }
            .buttonStyle(PaperButton(compact: true)).fixedSize()
        }
      }
      AtlasSectionCard() {
        ProjectProtectionPanel(store: store, defaults: session.defaults, onRestore: { url in session.perform { try session.open(url) } },
          onPurge: session.didPurgeProject, onChanged: { session.perform { try session.refreshAfterLifecycle(store) } }, busy: $busy)
      }
      if !session.settingsMaterialFirst { materials(store) }
    } else { Text(AtlasL10n.Center.noAtlas) }
  }

  private func materials(_ store: AtlasStore) -> some View {
    AtlasDisclosureCard(title: AtlasL10n.Settings.材料范围, icon: "doc.text.magnifyingglass",
      isExpanded: $session.showMaterialScope) {
      MaterialSettings(store: store, run: session.settingsRun)
    }
  }

  @ViewBuilder private var general: some View {
    UpdateSectionCard(updater: session.updater)
    AtlasSectionCard(title: AtlasL10n.Center.gestures) {
      shortcut(AtlasL10n.Center.zoom, AtlasL10n.Center.wheelZoom)
      shortcut(AtlasL10n.Center.pan, AtlasL10n.Center.wheelPan)
      shortcut(AtlasL10n.Center.smooth, AtlasL10n.Center.touch)
      shortcut(AtlasL10n.Center.horizontal, AtlasL10n.Center.shiftWheel)
    }
    AtlasSectionCard(title: AtlasL10n.Center.commands) {
      GlobalInboxShortcutSetting(hotKey: session.inboxHotKey)
      shortcut(AtlasL10n.Center.search, AtlasL10n.Center.shortcutK)
      shortcut(AtlasL10n.Center.assistant, AtlasL10n.Center.shortcutL)
      shortcut(AtlasL10n.Center.present, AtlasL10n.Center.shortcutP)
      shortcut(AtlasL10n.Table.view, "⌥⌘B")
      shortcut(AtlasL10n.Lens.recall, "⌥⌘R")
      shortcut(AtlasL10n.Lens.graph, "⇧⌘G")
    }
    AtlasSectionCard(title: AtlasL10n.Craft.sketchToggle) {
      ForEach(CanvasSketchTool.allCases) { tool in
        shortcut(tool.label, tool.shortcutLabel)
      }
      ForEach(Self.lectureShortcuts(defaults: session.defaults), id: \.1) { action, keys in
        shortcut(action, keys)
      }
    }
    AtlasSectionCard(title: AtlasL10n.Center.appearance) {
      AtlasSegmentedControl(
        selection: $session.appearancePreference,
        options: [
          .init(value: .light, title: AtlasAppearancePreference.light.title, icon: "sun.max"),
          .init(value: .dark, title: AtlasAppearancePreference.dark.title, icon: "moon.stars"),
          .init(value: .system, title: AtlasAppearancePreference.system.title, icon: "circle.lefthalf.filled")
        ]
      )
      .frame(maxWidth: 400)
    }
    AtlasSectionCard(title: AtlasL10n.Center.preferences) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(AtlasL10n.Center.readingFont).font(.system(size: 13.5, weight: .medium))
          Text(AtlasL10n.Center.readingFontHint).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
        }
        Spacer(minLength: 8)
        AtlasSegmentedControl(
          selection: $readingFontStyleRaw,
          options: AtlasReadingFontStyle.allCases.map { style in
            .init(value: style.rawValue, title: style.title)
          },
          compact: true
        )
        .frame(width: 224)
        .onChange(of: readingFontStyleRaw) { _, _ in
          BoardInlineAttributedCache.clear()
        }
      }
      PaperRule()
      Toggle(AtlasL10n.Navigation.平滑输入光标, isOn: $smoothCaret).toggleStyle(AtlasSwitchStyle())
    }
  }

  private func shortcut(_ action: String, _ keys: String) -> some View {
    HStack {
      Text(action).font(.system(size: 13))
      Spacer()
      Text(keys)
        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
        .foregroundStyle(AtlasPalette.blueInk)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.48), lineWidth: 0.65)
        }
    }
  }
}

private struct UpdateSectionCard: View {
  @ObservedObject var updater: AppUpdateController
  @ViewState private var previewedRelease: AppUpdateRelease?

  private var statusLine: String {
    switch updater.state {
    case .idle: AtlasL10n.Updates.idleHint
    case .checking: AtlasL10n.Updates.checking
    case .upToDate: AtlasL10n.Updates.upToDate
    case .available(let release): AtlasL10n.Updates.available(release.version)
    case .downloading(let release): AtlasL10n.Updates.downloading(release.version)
    case .readyToInstall(let release, _): AtlasL10n.Updates.ready(release.version)
    case .failed(let message): message
    }
  }

  var body: some View {
    AtlasSectionCard(title: AtlasL10n.Updates.title) {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 8) {
            Text(AtlasL10n.Updates.current(updater.currentVersion)).font(.system(size: 14, weight: .semibold))
            Button(AtlasL10n.Updates.releaseNotes) {
              previewedRelease = nil
              updater.showingReleaseNotes = true
            }
            .buttonStyle(PaperButton(compact: true))
            .fixedSize()
          }
          Text(statusLine).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.umber)
        }
        Spacer(minLength: 8)
        if let release = updater.availableRelease {
          Button(AtlasL10n.Updates.reviewUpdate) {
            previewedRelease = release
            updater.showingReleaseNotes = true
          }
          .buttonStyle(PaperButton(primary: true, compact: true)).fixedSize()
        } else {
          Button(AtlasL10n.Updates.checkNow) { updater.checkForUpdates(manual: true) }
            .buttonStyle(PaperButton(compact: true))
            .disabled(updater.state == .checking)
        }
      }
      if let release = updater.availableRelease, !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Text(UpdateReleaseNotesSheet.readableNotes(release.notes))
          .font(.system(size: 12.5))
          .lineSpacing(3).lineLimit(3)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 7))
          .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.75) }
      }
      PaperRule()
      Toggle(AtlasL10n.Updates.autoCheck, isOn: $updater.autoCheck).toggleStyle(AtlasSwitchStyle())
      Toggle(AtlasL10n.Updates.autoDownload, isOn: $updater.autoDownload).toggleStyle(AtlasSwitchStyle())
    }
    .sheet(isPresented: $updater.showingReleaseNotes, onDismiss: { previewedRelease = nil }) {
      UpdateReleaseNotesSheet(mode: previewedRelease.map(UpdateReleaseNotesSheet.Mode.available) ?? .history,
        updater: updater)
    }
  }
}


private struct GlobalInboxShortcutSetting: View {
  @ObservedObject var hotKey: GlobalInboxHotKey
  @AppStorage(GlobalInboxHotKey.preferenceKey) private var enabled = true

  var body: some View {
    Toggle(AtlasL10n.Inbox.globalShortcut, isOn: $enabled)
      .toggleStyle(AtlasSwitchStyle())
      .onChange(of: enabled) { _, value in hotKey.setEnabled(value) }
    if hotKey.unavailable {
      Text(AtlasL10n.Inbox.shortcutUnavailable).font(.caption).foregroundStyle(AtlasPalette.umber)
    }
  }
}

private struct AgentSkillSync: View {
  @ObservedObject var updater: AppUpdateController

  var body: some View {
    AtlasSectionCard {
      HStack(spacing: 10) {
        Text(updater.skillSyncStatus.isEmpty ? "SKILL.md · ~/.agents/skills/living-atlas-board/" : updater.skillSyncStatus)
          .font(.system(size: 12)).foregroundStyle(AtlasPalette.umber).lineLimit(2)
        Spacer(minLength: 8)
        Button(AtlasL10n.Updates.syncSkill) { updater.syncExternalSkill() }
          .buttonStyle(PaperButton(compact: true)).fixedSize()
      }
    }
  }
}
