import AppKit
import AtlasIPC
import CoreML
import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers
import Vision

public struct BoardImportedDocument {
  public let markdown: String
  let mime: String
  let images: [String: BoardImage]

  public static let extensions = Set(["pdf", "md", "markdown", "docx", "txt", "rtf", "html", "htm", "csv", "tsv", "mmd", "mermaid"] + Array(languages.keys))
  private static let languages = ["swift": "swift", "py": "python", "ts": "typescript", "tsx": "tsx",
    "js": "javascript", "cs": "csharp", "cpp": "cpp", "h": "c", "sql": "sql", "json": "json", "yaml": "yaml", "yml": "yaml"]

  public static func decode(_ data: Data, filename: String) throws -> Self {
    let ext = (filename as NSString).pathExtension.lowercased()
    switch ext {
    case "docx": return try word(data)
    case "rtf", "html", "htm":
      let rtf = ext == "rtf"
      let text: String
      if rtf {
        let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        text = rich.string
      } else {
        text = try html(decodeText(data))
      }
      return .init(markdown: normalize(text), mime: rtf ? "application/rtf" : "text/html", images: [:])
    case "csv", "tsv":
      let rows = try delimited(decodeText(data), delimiter: ext == "csv" ? "," : "\t")
      return .init(markdown: table(rows), mime: ext == "csv" ? "text/csv" : "text/tab-separated-values", images: [:])
    case "mmd", "mermaid":
      return .init(markdown: fenced(try decodeText(data), language: "mermaid"), mime: "text/plain", images: [:])
    default:
      guard extensions.contains(ext), ext != "pdf" else { throw AtlasStoreError.invalid(CoreL10n.Errors.此文件格式不能导入为文档) }
      let content = try decodeText(data)
      let language = languages[ext]
      return .init(markdown: language.map { fenced(content, language: $0) } ?? content,
                   mime: ["md", "markdown"].contains(ext) ? "text/markdown" : "text/plain", images: [:])
    }
  }

  private static func normalize(_ s: String) -> String {
    s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  }

  static func decodeText(_ data: Data) throws -> String {
    let content: String?
    if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
      content = String(data: data, encoding: .utf16)
    } else {
      content = String(data: data, encoding: .utf8)
    }
    guard let content, !content.contains("\u{0}") else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.无法读取文件文字)
    }
    return normalize(content.hasPrefix("\u{feff}") ? String(content.dropFirst()) : content)
  }

  private static func fenced(_ body: String, language: String) -> String {
    let longest = body.split(separator: "`", omittingEmptySubsequences: false)
    var run = 0, maxRun = 0
    for part in longest.dropFirst() {
      run += 1
      maxRun = max(maxRun, run)
      if !part.isEmpty { run = 0 }
    }
    let marker = String(repeating: "`", count: max(3, maxRun + 1))
    return marker + language + "\n" + body + "\n" + marker
  }

  private static func delimited(_ text: String, delimiter: Character) throws -> [[String]] {
    var rows: [[String]] = [], row: [String] = [], field = ""
    var quoted = false, ended = false, input = text.makeIterator(), next = input.next()
    while let c = next {
      next = input.next()
      if quoted {
        if c != "\"" { field.append(c) }
        else if next == "\"" { field.append(c); next = input.next() }
        else { quoted = false; ended = true }
      } else if c == delimiter || c == "\n" {
        row.append(field)
        field = ""
        ended = false
        if c == "\n" { rows.append(row); row.removeAll() }
      } else if c == "\"" && field.isEmpty && !ended {
        quoted = true
      } else {
        guard !ended else { throw AtlasStoreError.invalid(CoreL10n.Errors.表格字段的引号后应为分隔符或换行) }
        field.append(c)
      }
    }
    guard !quoted else { throw AtlasStoreError.invalid(CoreL10n.Errors.表格中有未闭合的引号) }
    if !field.isEmpty || !row.isEmpty || ended { rows.append(row + [field]) }
    guard !rows.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.表格为空) }
    return rows
  }

  private static func table(_ rows: [[String]]) -> String {
    let count = rows.map(\.count).max() ?? 0
    guard count > 0, let first = rows.first else { return "" }
    func line(_ cells: [String]) -> String {
      let escaped = cells.map {
        $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
          .replacingOccurrences(of: "\n", with: " ⏎ ")
      }
      return "| " + (escaped + Array(repeating: "", count: count - cells.count)).joined(separator: " | ") + " |"
    }
    return ([line(first), line(Array(repeating: "---", count: count))] + rows.dropFirst().map(line)).joined(separator: "\n")
  }

  private static func xml(_ data: Data) throws -> XMLDocument {
    guard data.count <= 32_000_000,
      !String(decoding: data, as: UTF8.self).localizedCaseInsensitiveContains("<!DOCTYPE") else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.文档结构超出读取限制)
    }
    return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
  }

  private static func elements(_ node: XMLNode) -> [XMLElement] { (node.children ?? []).compactMap { $0 as? XMLElement } }
  private static func descendants(_ node: XMLNode, _ name: String) -> [XMLNode] {
    (try? node.nodes(forXPath: ".//*[local-name()='\(name)']")) ?? []
  }
  private static func attr(_ node: XMLNode?, _ name: String) -> String? {
    (node as? XMLElement)?.attributes?.first { $0.localName == name }?.stringValue
  }

  private static func word(_ data: Data) throws -> Self {
    let archive = try ChatExportZIP(data)
    let entries = Dictionary(uniqueKeysWithValues: archive.members.map { ($0.name, $0) })
    func part(_ name: String) throws -> XMLDocument? {
      guard let member = entries[name], member.expanded <= 32_000_000 else { return nil }
      return try xml(archive.bytes(member))
    }
    guard let main = try part("word/document.xml"), let body = descendants(main, "body").first else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.Word文档缺少正文)
    }
    let styles = try part("word/styles.xml").map { descendants($0, "style") } ?? []
    var headingLevels: [String: Int] = [:]
    for style in styles {
      guard let id = attr(style, "styleId") else { continue }
      if let raw = attr(descendants(style, "outlineLvl").first, "val"), let level = Int(raw), (0...5).contains(level) {
        headingLevels[id] = level + 1
      } else if let name = attr(descendants(style, "name").first, "val"), name.lowercased().hasPrefix("heading"),
                let end = name.last?.wholeNumberValue, (1...6).contains(end) { headingLevels[id] = end }
    }
    let numbering = try part("word/numbering.xml")
    var numberingKinds: [String: [String: String]] = [:]
    if let numbering {
      var definitions: [String: [String: String]] = [:]
      for abstract in descendants(numbering, "abstractNum") {
        guard let id = attr(abstract, "abstractNumId") else { continue }
        for level in descendants(abstract, "lvl") {
          if let i = attr(level, "ilvl"), let format = attr(descendants(level, "numFmt").first, "val") {
            definitions[id, default: [:]][i] = format
          }
        }
      }
      for num in descendants(numbering, "num") {
        if let id = attr(num, "numId"), let definition = attr(descendants(num, "abstractNumId").first, "val") {
          numberingKinds[id] = definitions[definition]
        }
      }
    }
    var aliases: [String: String] = [:]
    if let rel = try part("word/_rels/document.xml.rels") {
      for link in descendants(rel, "Relationship") {
        guard attr(link, "TargetMode")?.lowercased() != "external", attr(link, "Type")?.hasSuffix("/image") == true,
              let id = attr(link, "Id"), let target = attr(link, "Target")?.removingPercentEncoding else { continue }
        let path = target.hasPrefix("/") ? String(target.dropFirst()) : "word/" + target
        if path.hasPrefix("word/media/"), entries[path] != nil { aliases[id] = path }
      }
    }
    var images: [String: BoardImage] = [:], imageBytes = 0
    for path in Set(aliases.values).sorted() {
      guard let member = entries[path], member.expanded <= 50_000_000, imageBytes + member.expanded <= 200_000_000 else { continue }
      if let image = try? BoardImage.decode(archive.bytes(member), extensionHint: (path as NSString).pathExtension) {
        images[path] = image
        imageBytes += member.expanded
      }
    }
    func paragraph(_ node: XMLNode) -> String {
      func content(_ n: XMLNode) -> String {
        switch n.localName {
        case "t": return n.stringValue ?? ""
        case "tab": return "\t"
        case "br", "cr": return "\n"
        case "drawing", "pict":
          let ref = descendants(n, "blip").first ?? descendants(n, "imagedata").first
          guard let id = attr(ref, "embed") ?? attr(ref, "id"), let path = aliases[id], images[path] != nil else { return "" }
          let description = attr(descendants(n, "docPr").first, "descr") ?? CoreL10n.Status.插图
          return "![" + description.replacingOccurrences(of: "]", with: "）") + "](<" + path + ">)"
        default: return elements(n).map(content).joined()
        }
      }
      let body = content(node)
      guard !body.isEmpty else { return "" }
      let style = attr(descendants(node, "pStyle").first, "val") ?? ""
      let outline = attr(descendants(node, "outlineLvl").first, "val").flatMap(Int.init).map { $0 + 1 }
      let fallback = style.lowercased().hasPrefix("heading") ? style.last?.wholeNumberValue : nil
      if let level = outline ?? headingLevels[style] ?? fallback, (1...6).contains(level) {
        return String(repeating: "#", count: level) + " " + body.replacingOccurrences(of: "\n", with: " ")
      }
      if let num = attr(descendants(node, "numId").first, "val"), num != "0" {
        let raw = attr(descendants(node, "ilvl").first, "val") ?? "0"
        let indent = max(0, min(8, Int(raw) ?? 0))
        let format = numberingKinds[num]?[raw] ?? "bullet"
        return String(repeating: "    ", count: indent) + (format == "bullet" ? "- " : "1. ") +
          body.replacingOccurrences(of: "\n", with: "\n" + String(repeating: "    ", count: indent + 1))
      }
      return body
    }
    var chunks: [String] = [], list: [String] = []
    for child in elements(body) {
      let isList = child.localName == "p" && descendants(child, "numId").first != nil
      if isList { list.append(paragraph(child)); continue }
      if !list.isEmpty { chunks.append(list.joined(separator: "\n")); list.removeAll() }
      if child.localName == "p" { chunks.append(paragraph(child)) }
      if child.localName == "tbl" {
        let rows = elements(child).filter { $0.localName == "tr" }.map { row in
          elements(row).filter { $0.localName == "tc" }.map { cell in
            elements(cell).filter { $0.localName == "p" }.map(paragraph).joined(separator: "\n")
          }
        }
        chunks.append(table(rows))
      }
    }
    if !list.isEmpty { chunks.append(list.joined(separator: "\n")) }
    return .init(markdown: chunks.joined(separator: "\n\n"), mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document", images: images)
  }

  private static func html(_ source: String) throws -> String {
    // Remove active and externally sourced HTML before handing text to the native reader.
    let inert = source.replacingOccurrences(of: #"(?is)<(script|style|iframe|object|head)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
    let structure = inert.replacingOccurrences(of: #"(?i)<h([1-6])\b[^>]*>"#, with: "\n\nATLASHEADING$1 ", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)<li\b[^>]*>"#, with: "\n- ", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)<(?:br|/p|/div|/h[1-6])\b[^>]*>"#, with: "\n\n", options: .regularExpression)
      .replacingOccurrences(of: #"(?s)<[^>]*>"#, with: "", options: .regularExpression)
    // The only markup supplied to AppKit is local, inert text with preserved whitespace.
    let escaped = structure.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    let rich = try NSAttributedString(data: Data(("<pre>" + escaped + "</pre>").utf8),
      options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    return rich.string.components(separatedBy: "\n").map { line in
      guard let match = line.firstMatch(of: #/^ATLASHEADING([1-6]) /#), let level = Int(match.1) else { return line }
      return String(repeating: "#", count: level) + " " + line[match.range.upperBound...]
    }.joined(separator: "\n")
  }
}

public struct BoardImage: Sendable {
  public static let extensions = BoardMarkdownMedia.extensions
  // ImageIO identifies these formats from their bytes, including when the OS MIME registry is unavailable.
  private static let nativeMIMETypes = [
    UTType.png.identifier: "image/png", UTType.jpeg.identifier: "image/jpeg",
    UTType.gif.identifier: "image/gif", UTType.webP.identifier: "image/webp"
  ]
  public let bytes: Data
  public let mime: String
  public let aspect: Double

  public static func decode(_ data: Data, extensionHint: String? = nil) throws -> Self {
    guard !data.isEmpty, data.count <= 100_000_000 else { throw AtlasStoreError.invalid(CoreL10n.Errors.图片为空或超过100MB) }
    if extensionHint?.lowercased() == "svg" {
      let clean = try BoardSVG.passive(data)
      guard let image = NSImage(data: clean), image.size.width > 0, image.size.height > 0 else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.无法读取SVG图片)
      }
      return .init(bytes: clean, mime: "image/svg+xml", aspect: image.size.width / image.size.height)
    }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let type = CGImageSourceGetType(source),
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = props[kCGImagePropertyPixelWidth] as? Double, let height = props[kCGImagePropertyPixelHeight] as? Double,
      width > 0, height > 0, width * height <= 100_000_000
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法读取这张图片) }
    let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
    let aspect = (5...8).contains(orientation) ? height / width : width / height
    if let mime = nativeMIMETypes[type as String] {
      return .init(bytes: data, mime: mime, aspect: aspect)
    }
    guard let ut = UTType(type as String) else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法读取这张图片) }
    if let mime = ut.preferredMIMEType, nativeMIMETypes.values.contains(mime) {
      return .init(bytes: data, mime: mime, aspect: aspect)
    }
    guard ut.conforms(to: .heic) || ut.conforms(to: .heif) || ut.conforms(to: .tiff),
      let image = thumbnail(source, maxDimension: Int(max(width, height))) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.此图片编码不能导入)
    }
    let target = NSMutableData()
    guard let encoder = CGImageDestinationCreateWithData(target, UTType.png.identifier as CFString, 1, nil) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.无法保存图片)
    }
    CGImageDestinationAddImage(encoder, image, nil)
    guard CGImageDestinationFinalize(encoder) else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法保存图片) }
    return .init(bytes: target as Data, mime: "image/png", aspect: aspect)
  }

  private static func thumbnail(_ source: CGImageSource, maxDimension: Int) -> CGImage? {
    CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxDimension,
    ] as CFDictionary)
  }

  public func recognizeText() throws -> String {
    guard mime != "image/svg+xml",
      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let image = Self.thumbnail(source, maxDimension: 4096) else { return "" }
    func recognize(revision: Int, cpuOnly: Bool) throws -> String {
      let request = VNRecognizeTextRequest()
      request.revision = revision
      request.recognitionLevel = .accurate
      request.automaticallyDetectsLanguage = true
      let supported = try request.supportedRecognitionLanguages()
      let desired = ["zh-Hans", "zh-Hant", "en-US"].filter(supported.contains)
      if !desired.isEmpty { request.recognitionLanguages = desired }
      if cpuOnly {
        for (stage, devices) in try request.supportedComputeStageDevices {
          if let cpu = devices.first(where: { device in
            if case .cpu = device { return true }
            return false
          }) { request.setComputeDevice(cpu, for: stage) }
        }
      }
      try VNImageRequestHandler(cgImage: image).perform([request])
      return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    let current = VNRecognizeTextRequest.defaultRevision
    do {
      return try recognize(revision: current, cpuOnly: false)
    } catch {
      // Revision 2 retains accurate Chinese and English when the current
      // Vision model cannot build its compute operation, even on the CPU.
      let legacy = VNRecognizeTextRequestRevision2
      let fallback = current > legacy && VNRecognizeTextRequest.supportedRevisions.contains(legacy) ? legacy : current
      return try recognize(revision: fallback, cpuOnly: true)
    }
  }
}

private enum BoardSVG {
  static func passive(_ data: Data) throws -> Data {
    guard let text = String(data: data, encoding: .utf8),
      !text.localizedCaseInsensitiveContains("<!DOCTYPE"), !text.localizedCaseInsensitiveContains("<!ENTITY"),
      !text.localizedCaseInsensitiveContains("<?xml-stylesheet")
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.SVG包含外部资源或不支持的编码) }
    let xml = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
    guard let root = xml.rootElement(), root.localName == "svg" else { throw AtlasStoreError.invalid(CoreL10n.Errors.文件不是SVG图片) }
    let forbidden = Set(["script", "foreignobject", "iframe", "object", "animate", "animatetransform", "set"])
    let elements = [root] + ((try root.nodes(forXPath: ".//*")).compactMap { $0 as? XMLElement })
    for node in elements {
      guard !forbidden.contains(node.localName?.lowercased() ?? "") else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.SVG包含动态内容)
      }
      let values = (node.attributes ?? []).map { ($0.localName?.lowercased() ?? "", $0.stringValue ?? "") }
        + (node.localName == "style" ? [("style", node.stringValue ?? "")] : [])
      for (key, value) in values {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let external = ["href", "src"].contains(key) && !cleaned.hasPrefix("#")
        let css = cleaned.localizedCaseInsensitiveContains("@import") ||
          cleaned.range(of: #"(?i)url\s*\(\s*['"]?(?!#)"#, options: .regularExpression) != nil
        guard !key.hasPrefix("on"), !external, !css else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.SVG引用了外部资源)
        }
      }
    }
    return data
  }
}
