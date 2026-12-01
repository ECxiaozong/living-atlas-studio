import AtlasCore
import SwiftUI

struct MaterialSettings: View {
  let store: AtlasStore
  let run: AtlasRun?
  @ViewState private var settings = ContextSettings()
  @ViewState private var manifest: [String: Any] = [:]
  @ViewState private var versionLabels: [String: String] = [:]
  @ViewState private var problem = ""
  @ViewState private var usage: RunUsage?
  private func versionDetails(_ version: String) -> some View {
    AtlasDisclosureCard(title: AtlasL10n.Settings.版本标识) {
      Text(version).font(AtlasTypeface.code.font(11.5)).textSelection(.enabled)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSectionCard(title: AtlasL10n.Settings.追问范围) {
        scopeCard(.branch, AtlasL10n.Settings.直接来源与更早讨论, AtlasL10n.Settings.提供母问题)
        scopeCard(.direct, AtlasL10n.Settings.仅直接来源, AtlasL10n.Settings.提供母问题和选中回答当时的语境)
        scopeCard(.selection, AtlasL10n.Settings.独立解读选段, AtlasL10n.Settings.仅提供明确选中的片段与所附材料)
        HStack(spacing: 8) {
          Text(AtlasL10n.Settings.每次请求上限).font(.system(size: 12.5))
          Spacer()
          AtlasTextField(AtlasL10n.Settings.每次请求上限, value: $settings.inputBudget, format: .number.grouping(.never))
            .frame(width: 96)
          Text(AtlasL10n.Settings.字节).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
        }.padding(.top, 3)
      }
      HStack {
        Spacer()
        Button(AtlasL10n.Settings.保存范围) {
          do {
            try store.setContextSettings(settings)
            problem = AtlasL10n.Navigation.已保存
          } catch { problem = error.localizedDescription }
        }
        .buttonStyle(PaperButton(primary: true))
      }
      if run != nil {
        PaperRule()
        AtlasSectionCard(title: AtlasL10n.Settings.模型用量) {
          AtlasFlowLayout {
            usagePill(AtlasL10n.Settings.输入, usage?.input, ink: AtlasPalette.blueInk)
            usagePill(AtlasL10n.Settings.输出, usage?.output, ink: AtlasPalette.sage)
            usagePill(AtlasL10n.Settings.缓存读取, usage?.cachedInput, ink: AtlasPalette.umber)
          }
        }
        Text(AtlasL10n.Settings.此次生成使用的材料)
          .font(AtlasTypeface.reading.font(15.5).weight(.medium))
        if let rows = manifest["materials"] as? [[String: Any]] {
          if rows.isEmpty {
            Text(AtlasL10n.Settings.仅发送了问题)
              .font(.system(size: 12.5))
              .foregroundStyle(AtlasPalette.umber)
          }
          Group {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                let source = row["source"] as? [String: Any]
                let provided = row["provided"] as? [String: Any]
                let kind = row["selection_kind"] as? String ?? ""
                let names = ["origin": AtlasL10n.Settings.追问原句, "history": AtlasL10n.Settings.此前讨论, "summary": AtlasL10n.Settings.较早讨论摘录, "explicit": AtlasL10n.Settings.所附材料]
                VStack(alignment: .leading, spacing: 4) {
                  let version = source?["version_id"] as? String
                  let page = (row["physical_page_index"] as? Int).map { AtlasL10n.Settings.第页(String($0 + 1)) }
                  Text([names[kind] ?? AtlasL10n.Settings.材料, version.flatMap { versionLabels[$0] }, page].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AtlasPalette.umber)
                  if let version { versionDetails(version) }
                  Text(provided?["text"] as? String ?? "")
                    .font(AtlasTypeface.reading.font(13.5))
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
                }
              }
            }
          }
          if let skipped = manifest["omitted_materials"] as? [[String: Any]], !skipped.isEmpty {
            Text(AtlasL10n.Settings.因预算省略的较早材料)
              .font(AtlasTypeface.reading.font(14.5).weight(.medium))
              .foregroundStyle(AtlasPalette.umber)
            ForEach(skipped.indices, id: \.self) { i in
              if let version = (skipped[i]["source"] as? [String: Any])?["version_id"] as? String {
                Text(versionLabels[version] ?? AtlasL10n.Settings.较早讨论).font(.caption)
                versionDetails(version)
              }
            }
          }
        } else {
          Text(AtlasL10n.Settings.这条历史记录没有保存材料清单)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      if !problem.isEmpty {
        Text(problem).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.terracotta)
      }
    }

    .background(AtlasPalette.paper)
    .foregroundStyle(AtlasPalette.ink)
    .onAppear {
      do {
        settings = try store.contextSettings()
        if let run { usage = try store.usage(for: run.id) }
        if let run, let json = try store.materialManifest(run.id) {
          manifest =
            (try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
          let rows = (manifest["materials"] as? [[String: Any]] ?? []) + (manifest["omitted_materials"] as? [[String: Any]] ?? [])
          let ids = rows.compactMap { ($0["source"] as? [String: Any])?["version_id"] as? String }
          versionLabels = try store.materialVersionLabels(Set(ids))
        }
      } catch { problem = error.localizedDescription }
    }
  }
  private func scopeCard(_ scope: ContextSettings.Scope, _ title: String, _ detail: String) -> some View {
    AtlasChoiceCard(title, subtitle: detail, selected: settings.scope == scope) { settings.scope = scope }
  }

  private func usagePill(_ title: String, _ value: Int?, ink: Color) -> some View {
    AtlasStamp(title: title + " " + (value?.formatted() ?? AtlasL10n.Settings.未知), ink: ink)
      .monospacedDigit()
  }

}
