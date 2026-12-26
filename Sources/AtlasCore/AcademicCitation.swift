import Foundation
import PDFKit

public enum AcademicCitationStyle: String, CaseIterable, Identifiable, Sendable {
  case apa, mla, chicago, bibtex
  public var id: String { rawValue }
}

public struct AcademicCitationSource: Identifiable, Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case pdf, web, note }
  public let id: String
  public let kind: Kind
  public let title: String
  public let authors: [String]
  public let year, url, accessedDate: String?
  public let citeKey: String
  public let journal: String?

  public init(id: String, kind: Kind, title: String, authors: [String] = [], year: String? = nil,
              url: String? = nil, accessedDate: String? = nil, citeKey: String, journal: String? = nil) {
    self.id = id
    self.kind = kind
    self.title = title
    self.authors = authors
    self.year = year
    self.url = url
    self.accessedDate = accessedDate
    self.citeKey = citeKey
    self.journal = journal
  }
}

public enum AcademicCitationFormatter {
  public static func escapeBibTeX(_ raw: String) -> String {
    var result = ""
    for char in raw {
      switch char {
      case "\\": result += "\\textbackslash{}"
      case "{", "}", "&", "%", "$", "#", "_": result += "\\" + String(char)
      case "~": result += "\\textasciitilde{}"
      case "^": result += "\\textasciicircum{}"
      default: result.append(char)
      }
    }
    return result
  }

  private static func name(_ raw: String) -> (family: String, given: String) {
    let parts = raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    if parts.count > 1 { return (parts[0], parts[1]) }
    let words = raw.split(whereSeparator: \.isWhitespace)
    return (String(words.last ?? ""), words.dropLast().joined(separator: " "))
  }

  public static func makeCiteKey(authors: [String], year: String?, title: String, existing: inout Set<String>) -> String {
    func ascii(_ text: String) -> String {
      let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
      return latin.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
    let family = ascii(name(authors.first ?? "").family)
    let word = title.split(whereSeparator: \.isWhitespace).lazy.map { ascii(String($0)) }.first { !$0.isEmpty } ?? ""
    let base = (family.isEmpty && word.isEmpty ? "ref" : family) + ascii(year ?? "") + word
    var suffix = "", index = 0
    while !existing.insert(base + suffix).inserted {
      index += 1
      var value = index
      suffix = ""
      while value > 0 {
        value -= 1
        suffix = String(UnicodeScalar(97 + value % 26)!) + suffix
        value /= 26
      }
    }
    return base + suffix
  }

  private static func access(_ raw: String, style: AcademicCitationStyle) -> String {
    let input = DateFormatter()
    input.locale = Locale(identifier: "en_US_POSIX")
    input.dateFormat = "yyyy-MM-dd"
    guard let date = input.date(from: String(raw.prefix(10))) else { return raw }
    input.dateFormat = style == .mla ? "d MMM yyyy" : "MMMM d, yyyy"
    return input.string(from: date)
  }

  public static func format(_ source: AcademicCitationSource, style: AcademicCitationStyle) -> String {
    let authors = source.authors.filter { !$0.isEmpty }
    if style == .bibtex {
      // A PDF alone is insufficient evidence of journal publication.
      let type = source.kind == .web ? "online" : source.journal == nil ? "misc" : "article"
      var fields = ["title = {\(escapeBibTeX(source.title))}"]
      if !authors.isEmpty { fields.append("author = {\(authors.map(escapeBibTeX).joined(separator: " and "))}") }
      if let journal = source.journal { fields.append("journal = {\(escapeBibTeX(journal))}") }
      if let year = source.year { fields.append("year = {\(escapeBibTeX(year))}") }
      if let url = source.url { fields.append("url = {\(escapeBibTeX(url))}") }
      if let date = source.accessedDate { fields.append("urldate = {\(escapeBibTeX(date))}") }
      return "@\(type){\(source.citeKey),\n  " + fields.joined(separator: ",\n  ") + "\n}"
    }
    func period(_ text: String) -> String {
      text.isEmpty || ".!?。！？".contains(text.last!) ? text : text + "."
    }
    let names = authors.enumerated().map { i, author -> String in
      let (family, given) = name(author)
      guard !given.isEmpty else { return family }
      if style == .apa {
        return family + ", " + given.split(separator: " ").map { String($0.prefix(1)) + "." }.joined(separator: " ")
      }
      return i == 0 ? family + ", " + given : given + " " + family
    }
    let byline: String
    if names.count < 2 { byline = names.first ?? "" }
    else if style == .mla && names.count > 2 { byline = names[0] + ", et al." }
    else if style == .apa && names.count > 20 { byline = names.prefix(19).joined(separator: ", ") + ", … " + names.last! }
    else if style == .chicago && names.count > 10 { byline = names.prefix(7).joined(separator: ", ") + ", et al." }
    else {
      let join = style == .apa ? ", & " : names.count == 2 ? " and " : ", and "
      byline = names.dropLast().joined(separator: ", ") + join + names.last!
    }
    var pieces = [period(byline)]
    let date = source.accessedDate.map { access($0, style: style) }
    if style == .apa {
      let year = "(\(source.year ?? "n.d."))."
      pieces += byline.isEmpty ? [period(source.title), year] : [year, period(source.title)]
      if let journal = source.journal { pieces.append(period(journal)) }
      if let url = source.url {
        if let date, source.year == nil { pieces.append("Retrieved \(date), from") }
        pieces.append(url)
      }
    } else {
      let title = period(source.title)
      pieces.append(source.kind == .pdf && source.journal == nil ? title : "“\(title)”")
      if let journal = source.journal {
        pieces.append(style == .chicago ? journal + (source.year.map { " (\($0))." } ?? ".")
          : journal + (source.year.map { ", \($0)." } ?? "."))
      } else if let year = source.year {
        pieces.append(style == .mla && source.url != nil ? year + "," : period(year))
      }
      if style == .chicago, let date { pieces.append("Accessed \(date).") }
      if let url = source.url { pieces.append(period(url)) }
      if style == .mla, let date { pieces.append("Accessed \(date).") }
    }
    return pieces.filter { !$0.isEmpty }.joined(separator: " ")
  }

  public static func formatAll(_ sources: [AcademicCitationSource], style: AcademicCitationStyle) -> String {
    sources.map { format($0, style: style) }.joined(separator: "\n\n")
  }
}

extension AtlasStore {
  public func academicCitationSources(boardOnly: Bool = true) throws -> [AcademicCitationSource] {
    let boards = boardOnly ? [self] : try canvasViews().map { canvas($0.id) }
    let files = Dictionary(uniqueKeysWithValues: try pdfs().map { ($0.id, $0) })
    let notes = Dictionary(uniqueKeysWithValues: try writings().filter { $0.kind != .question }.map { ($0.id, $0.displayTitle) })
    var seen = Set<String>(), keys = Set<String>()
    var result: [AcademicCitationSource] = []
    for board in boards {
      let (entries, cards) = try board.canvasDatabase.read { db in
        (try Self.mapEntries(db), try Self.boardCards(db))
      }
      for entry in entries {
        try Task.checkCancellation()
        let id = entry.board?.pdfExcerptSource?.documentID ?? entry.target
        guard seen.insert(id).inserted else { continue }
        let kind: AcademicCitationSource.Kind, title: String
        var authors: [String] = []
        var year: String?, url: String?, accessed: String?, journal: String?
        if let file = files[id] {
          kind = .pdf
          let attrs = try? readablePDF(file).documentAttributes
          let raw = (attrs?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
          title = raw.flatMap { $0.isEmpty ? nil : $0 } ?? file.title
          if let subject = attrs?[PDFDocumentAttribute.subjectAttribute] as? String,
             let match = subject.firstMatch(of: #/(?i)\bjournal:\s*([^;\n]+)/#) {
            journal = String(match.1).trimmingCharacters(in: .whitespaces)
          }
          if let author = attrs?[PDFDocumentAttribute.authorAttribute] as? String {
            authors = author.split(separator: #/\s*(?:;|\n| and )\s*/#).map(String.init).filter { !$0.isEmpty }
          }
          if let date = attrs?[PDFDocumentAttribute.creationDateAttribute] as? Date {
            year = String(Calendar(identifier: .gregorian).component(.year, from: date))
          }
        } else if entry.kind == "document", let page = try frozenWeb(document: id) {
          kind = .web
          title = page.title
          url = page.url
          accessed = String(page.captured.prefix(10))
        } else if let name = cards[id]?.title ?? notes[id], entry.board?.imageAsset == nil, entry.board?.media == nil {
          kind = .note
          title = name
        } else { continue }
        let key = AcademicCitationFormatter.makeCiteKey(authors: authors, year: year, title: title, existing: &keys)
        result.append(.init(id: id, kind: kind, title: title, authors: authors, year: year, url: url,
          accessedDate: accessed, citeKey: key, journal: journal))
      }
    }
    return result.sorted { ($0.citeKey, $0.id) < ($1.citeKey, $1.id) }
  }
}
