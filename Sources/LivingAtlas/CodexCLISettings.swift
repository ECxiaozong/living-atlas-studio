import AppKit
import AtlasCore
import SwiftUI

struct CodexCLISettings: View {
  let onSave: (ProviderProfile) throws -> Void
  @ViewState private var model: String?
  @ViewState private var status = AtlasL10n.Settings.正在检测本机CodexCLI
  @ViewState private var revision = 0
  @ViewState private var checking = true
  @ViewState private var initialPath: String?
  @ViewState private var pathChanged = false
  @ViewState private var saved = false

  private func restoreIfUnsaved() {
    guard pathChanged, !saved else { return }
    if let initialPath {
      UserDefaults.standard.set(initialPath, forKey: CodexCLI.pathPreference)
    } else {
      UserDefaults.standard.removeObject(forKey: CodexCLI.pathPreference)
    }
    pathChanged = false
  }

  var body: some View {
    Text(AtlasL10n.Settings.使用这台Mac上已登录的官方CodexCLI)
      .font(.system(size: 12.5))
      .foregroundStyle(AtlasPalette.ink.opacity(0.86))
    HStack(spacing: 8) {
      if checking {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: model != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
          .font(.system(size: 13))
          .foregroundStyle(model != nil ? AtlasPalette.blueInk : AtlasPalette.terracotta)
      }
      Text(status)
        .font(.system(size: 12.5))
        .foregroundStyle(model != nil || checking ? AtlasPalette.ink : AtlasPalette.terracotta)
        .textSelection(.enabled)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AtlasPalette.paperInset.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.75)
    }
    PaperRule()
    HStack {
      Button(AtlasL10n.Settings.选择CLI文件) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let file = panel.url {
          if !pathChanged {
            initialPath = UserDefaults.standard.string(forKey: CodexCLI.pathPreference)
            pathChanged = true
          }
          UserDefaults.standard.set(file.path, forKey: CodexCLI.pathPreference)
          refresh()
        }
      }.buttonStyle(PaperButton(compact: true))
      Button(AtlasL10n.Settings.重新检测) { refresh() }.buttonStyle(PaperButton(compact: true)).disabled(checking)
      Spacer()
      Button(AtlasL10n.Settings.使用此连接) {
        guard let model else { return }
        do {
          try onSave(ProviderProfile(codexModel: model))
          saved = true
          pathChanged = false
          status = AtlasL10n.Center.saved
        } catch {
          saved = false
          status = error.localizedDescription
        }
      }.buttonStyle(PaperButton(primary: true)).disabled(model == nil || checking)
    }
    .onDisappear { restoreIfUnsaved() }
    .task(id: revision) {
      do {
        let detected = try await CodexCLI.inspect()
        try Task.checkCancellation()
        model = detected
        status = AtlasL10n.Settings.已安装(detected)
      } catch {
        guard !Task.isCancelled else { return }
        model = nil
        status = error.localizedDescription
      }
      checking = false
    }
  }

  private func refresh() {
    model = nil
    checking = true
    status = AtlasL10n.Settings.正在检测本机CodexCLI
    revision += 1
  }
}
