import AtlasCore
import SwiftUI

struct GitHubSyncPill: View {
  private typealias Copy = AtlasL10n.GitHubSync
  @ObservedObject var model: GitHubSyncModel
  let open: () -> Void
  let sync: () -> Void
  @ViewState private var showingActions = false

  private var needsAttention: Bool { model.conflict != nil || model.problem != nil }
  private var hint: String {
    if model.busy { return model.phase.isEmpty ? Copy.working : model.phase }
    if needsAttention { return model.problem ?? Copy.conflict }
    guard model.ready else { return Copy.openWorkbench }
    return model.cursor.map { Copy.lastSync(gitHubDisplayDate($0.lastSyncedAt)) } ?? Copy.neverSynced
  }

  private var stamp: AtlasStamp {
    if model.busy { return AtlasStamp(title: Copy.working, ink: AtlasPalette.blueInk) }
    if model.conflict != nil { return AtlasStamp(title: Copy.diverged, ink: AtlasPalette.terracotta) }
    if model.problem != nil { return AtlasStamp(title: Copy.failed, ink: AtlasPalette.terracotta) }
    if model.ready, model.cursor != nil { return AtlasStamp(title: Copy.didSync, ink: AtlasPalette.sage) }
    return AtlasStamp(title: model.status)
  }

  var body: some View {
    Button { showingActions.toggle() } label: {
      ZStack(alignment: .topTrailing) {
        if model.busy {
          ProgressView().controlSize(.mini)
        } else {
          Image(systemName: model.ready ? "arrow.triangle.2.circlepath" : "icloud")
            .font(.system(size: 12, weight: .medium))
            .opacity(model.ready ? 1 : 0.7)
          if needsAttention {
            Circle().fill(AtlasPalette.terracotta).frame(width: 6, height: 6).offset(x: 3, y: -2)
          }
        }
      }.frame(width: 18)
    }
    .buttonStyle(TopBarPillButtonStyle(active: showingActions))
    .help(hint)
    .accessibilityLabel(model.ready && !needsAttention ? Copy.command : Copy.openWorkbench)
    .accessibilityValue(hint)
    .popover(isPresented: $showingActions, arrowEdge: .bottom) { actions }
    .contextMenu {
      Button(Copy.syncNow) {
        showingActions = true
        sync()
      }.disabled(model.busy || !model.ready)
      Button(Copy.openWorkbench, action: open)
    }
  }

  private var actions: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(CoreL10n.Plugins.githubSyncName)
          .font(AtlasTypeface.reading.font(16, weight: .semibold))
        Spacer(minLength: 4)
        stamp
      }
      PaperRule()
      VStack(alignment: .leading, spacing: 6) {
        if let repo = model.config.normalizedRepository {
          Text("\(repo.owner)/\(repo.repo) · \(model.config.branch)")
        } else {
          Text(Copy.noRepository)
        }
        if let cursor = model.cursor, let repo = model.repoURL {
          HStack(spacing: 6) {
            Text(Copy.lastSync(gitHubDisplayDate(cursor.lastSyncedAt)))
            Link(String(cursor.lastCommitSHA.prefix(8)), destination: repo.appendingPathComponent("commit/" + cursor.lastCommitSHA))
              .font(AtlasTypeface.code.font(11)).foregroundStyle(AtlasPalette.blueInk)
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
              .fixedSize()
          }
        } else {
          Text(Copy.noPreviousSync)
        }
        Text(model.config.autoSyncEnabled ? Copy.autoEvery(model.config.autoSyncIntervalMinutes) : Copy.autoOff)
      }
      .font(.caption).foregroundStyle(AtlasPalette.umber)
      if let conflict = model.conflict {
        let shape = RoundedRectangle(cornerRadius: 7)
        VStack(alignment: .leading, spacing: 6) {
          Text(Copy.uniqueBoards(conflict.localOnlyBoards.count, conflict.remoteOnlyBoards.count))
            .font(.caption).foregroundStyle(AtlasPalette.umber)
          Button(Copy.reviewConflict, action: openWorkbench)
            .buttonStyle(PaperButton(primary: true, compact: true))
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(AtlasPalette.terracotta.opacity(0.08), in: shape)
        .overlay { shape.strokeBorder(AtlasPalette.terracotta.opacity(0.28)).allowsHitTesting(false) }
      }
      if let problem = model.problem {
        Text(problem).font(.caption).foregroundStyle(AtlasPalette.terracotta)
          .lineLimit(3).help(problem)
      }
      PaperRule()
      HStack {
        Button(Copy.syncNow, action: sync)
          .buttonStyle(PaperButton(primary: true, compact: true)).disabled(model.busy || !model.ready)
        Button(Copy.workbenchAction, action: openWorkbench).buttonStyle(PaperButton(compact: true))
      }
    }
    .padding(14).frame(width: 280, alignment: .leading)
    .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
  }

  private func openWorkbench() {
    showingActions = false
    open()
  }
}
