import AtlasIPC

public enum BoardQueryMarkdown {
  private typealias Copy = CoreL10n.BoardQuery

  public static func renderSearch(query: String, results: [AgentValue]) -> String {
    let bullets = results.map { result in
      let fields = result.fields
      let title = BoardInlineMarkdown.oneLine(fields?["title"]?.text ?? "")
      let kind = fields?["kind"]?.text.flatMap(AtlasSearchKind.init(rawValue:))?.label
      let snippet = BoardInlineMarkdown.oneLine(fields?["text"]?.text ?? "")
      let label = [title.isEmpty ? CoreL10n.Titles.未命名内容 : title, kind]
        .compactMap { $0 }.joined(separator: " · ")
      return "- " + label + (snippet.isEmpty ? "" : " — " + snippet)
    }
    return ["# " + Copy.search(BoardInlineMarkdown.oneLine(query)), Copy.matches(results.count),
            bullets.isEmpty ? CoreL10n.Errors.当前范围没有匹配结果 : bullets.joined(separator: "\n")]
      .joined(separator: "\n\n") + "\n"
  }

  public static func renderCanvases(_ canvases: [AtlasCanvasView], activeID: String? = nil) -> String {
    let bullets = canvases.map { canvas in
      let title = BoardInlineMarkdown.oneLine(canvas.title)
      let labels = [title.isEmpty ? canvas.id : title,
                    canvas.id == activeID ? Copy.active : nil, canvas.isDefault ? Copy.defaultCanvas : nil]
      return "- " + labels.compactMap { $0 }.joined(separator: " · ")
    }
    return ["# " + Copy.canvases, Copy.total(canvases.count),
            bullets.isEmpty ? Copy.noCanvases : bullets.joined(separator: "\n")]
      .joined(separator: "\n\n") + "\n"
  }
}
