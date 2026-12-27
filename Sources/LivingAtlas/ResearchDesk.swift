import AtlasCore
import SwiftUI

struct ResearchDesk: View {
  let store: AtlasStore
  let ask: (String) -> Void
  @Environment(\.dismiss) var dismiss
  @ViewState private var query = ""
  @ViewState private var address = ""
  @ViewState private var pasted = ""
  @ViewState private var selection: NSRange?
  @ViewState private var log: ResearchLog?
  @ViewState private var page: ResearchPage?
  @ViewState private var running: Task<Void, Never>?
  @ViewState private var issue = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: AtlasL10n.Organize.外部研究, icon: "globe") {
        Button(AtlasL10n.Organize.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
      }
      AtlasTextField(AtlasL10n.Organize.搜索公开材料, text: $query, icon: "magnifyingglass", clearable: true)
      HStack(spacing: 8) {
        Button(AtlasL10n.Organize.搜索) { request(search: true, value: query) }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(
            query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || query.unicodeScalars.count > 128 || busy || count("Search") >= 2)
        Text(AtlasL10n.Organize.DeepSeek("\(count("Search"))", "\(count("Fetch"))"))
          .font(.system(size: 11.5))
          .foregroundStyle(AtlasPalette.umber)
        Spacer()
        if running != nil { Button(AtlasL10n.Organize.取消研究) { cancel() }.buttonStyle(PaperButton(compact: true)) }
        Button(AtlasL10n.Organize.新研究) {
          act {
            cancel()
            log = try store.createResearch()
            page = nil
            query = ""
            pasted = ""
            address = ""
            issue = ""
          }
        }.buttonStyle(AtlasChipButtonStyle())
      }
      if log?.cancelled == true {
        Text(AtlasL10n.Organize.本次研究已取消).font(.callout)
      } else if query.unicodeScalars.count > 128 {
        Text(AtlasL10n.Organize.搜索内容过长).font(.callout)
      } else if count("Search") >= 2 {
        Text(AtlasL10n.Organize.本次搜索次数已用完).font(.callout)
      }
      if let log {
        ForEach(log.candidates) { candidate in
          HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
              Text(candidate.title).font(AtlasTypeface.reading.font(14).weight(.medium)).lineLimit(1)
              Text(candidate.snippet).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber).lineLimit(2)
            }
            Spacer()
            Button(AtlasL10n.Organize.读取网页) {
              address = candidate.url.absoluteString
              request(search: false, value: address)
            }
            .buttonStyle(PaperButton(compact: true))
            .disabled(busy || count("Fetch") >= 3)
          }
          .padding(9)
          .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
          }
        }
        if !log.pages.isEmpty {
          Menu {
            ForEach(log.pages) { p in
              Button(p.title) {
                page = p
                selection = nil
              }
            }
          } label: {
            AtlasMenuPillLabel(title: AtlasL10n.Organize.已读取的网页, icon: "globe", compact: true)
          }
          .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
        }
      }
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Organize.网页地址, text: $address, icon: "link", clearable: true)
        Button(AtlasL10n.Organize.读取) { request(search: false, value: address) }
          .buttonStyle(PaperButton(compact: true))
          .disabled(address.isEmpty || busy || count("Fetch") >= 3)
      }
      if log?.cancelled != true && count("Fetch") >= 3 {
        Text(AtlasL10n.Organize.本次读取次数已用完).font(.callout)
      }
      AtlasDisclosureCard(title: AtlasL10n.Organize.手动粘贴正文, icon: "doc.on.clipboard") {
        VStack(alignment: .leading, spacing: 8) {
          AtlasTextArea(text: $pasted, placeholder: AtlasL10n.Organize.粘贴网页正文, label: AtlasL10n.Organize.网页正文).frame(height: 84)
          Button(AtlasL10n.Organize.使用粘贴的正文) {
            act {
              page = try ExternalResearch.pasted(pasted, url: ExternalResearch.address(address))
              selection = nil
            }
          }.buttonStyle(PaperButton(compact: true))
        }
      }
      if let page {
        PaperRule()
        Text(page.title).font(AtlasTypeface.reading.font(16).weight(.medium))
        Text(page.url.absoluteString).font(AtlasTypeface.code.font(11.5)).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
        SourceText(bodyText: page.text, initial: nil, changed: { selection = $0 }).id(page.id)
        HStack(spacing: 8) {
          Button(selection?.length ?? 0 > 0 ? AtlasL10n.Organize.用选段提问 : AtlasL10n.Organize.用全文提问) { adopt(page, save: false) }
            .buttonStyle(PaperButton(primary: true))
          Button(AtlasL10n.Organize.收藏到图谱) { adopt(page, save: true) }
            .buttonStyle(PaperButton())
        }
      } else {
        Spacer()
      }
      if !issue.isEmpty {
        Text(issue).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
      }
    }
    .padding(22)
    .frame(minWidth: 590, minHeight: 500)
    .background(AtlasPalette.paper)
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
      .onAppear {
        act {
          log = try store.latestResearch() ?? store.createResearch()
          page = log?.pages.last
        }
      }
      .onDisappear { if running != nil { cancel() } }
  }
  private var busy: Bool { running != nil || log?.cancelled == true }
  private func count(_ kind: String) -> Int { log?.attempts.filter { $0.kind == kind }.count ?? 0 }
  private func act(_ f: () throws -> Void) {
    do { try f() } catch { issue = error.localizedDescription }
  }
  private func cancel() {
    running?.cancel()
    running = nil
    issue = ""
    if let log { act { self.log = try store.cancelResearch(log.id) } }
  }
  private func request(search: Bool, value: String) {
    guard let log, !busy else { return }
    act {
      if !search { _ = try ExternalResearch.address(value) }
      let credentials = try ProviderProfile(address: "https://api.deepseek.com", model: "research")
      guard let key = try Credentials.read(credentials), !key.isEmpty else {
        throw AtlasStoreError.invalid(AtlasL10n.Organize.请在设置中保存DeepSeek的API密钥)
      }
      let a = try store.beginResearchAttempt(log.id, search: search, input: value)
      self.log = try store.latestResearch()
      let sourceQuery = log.candidates.first(where: { $0.url.absoluteString == value })?.query
      issue = search ? AtlasL10n.Organize.正在搜索 : AtlasL10n.Organize.正在读取
      running = Task { @MainActor in
        do {
          let candidates = search ? try await ExternalResearch.search(value, key: key) : []
          let fetched =
            search
            ? nil
            : try await ExternalResearch.fetch(
              ExternalResearch.address(value), query: sourceQuery, key: key)
          try Task.checkCancellation()
          let saved = try store.finishResearchAttempt(
            log.id, attempt: a.id, candidates: candidates, page: fetched)
          guard self.log?.id == log.id, !saved.cancelled else { return }
          self.log = saved
          if let fetched {
            page = fetched
            selection = nil
          }
          issue = search ? AtlasL10n.Organize.返回个候选("\(candidates.count)") : AtlasL10n.Organize.已取得网页正文
        } catch {
          guard !Task.isCancelled else { return }
          let msg = error.localizedDescription
          act { self.log = try store.finishResearchAttempt(log.id, attempt: a.id, error: msg) }
          issue = msg
        }
        if self.log?.id == log.id { running = nil }
      }
    }
  }
  private func adopt(_ p: ResearchPage, save: Bool) {
    act {
      var quote = p.text
      var offset = 0
      if !save, let selection, selection.length > 0, let range = Range(selection, in: p.text) {
        quote = String(p.text[range])
        offset = p.text[..<range.lowerBound].unicodeScalars.count
      }
      let ref = try store.freezeWeb(p, quote: quote, offset: offset, save: save)
      if save {
        issue = AtlasL10n.Organize.已收藏
      } else {
        dismiss()
        ask(ref)
      }
    }
  }
}
