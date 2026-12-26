import Accelerate
import CoreML
import Foundation
import GRDB

/// Optional, offline retrieval over the same chunk IDs and permission set as the lexical index.
final class ChinesePassageSearch {
  static let shared = try? ChinesePassageSearch()
  private let vocabulary: [String: Int32]
  private let predictionLock = NSLock()
  private let model: MLModel
  private let compiledURL: URL
  private let length = 128
  static let minimumSimilarity: Float = 0.40

  private init() throws {
    guard let directory = Bundle.module.url(forResource: "ChineseSearch", withExtension: nil) else {
      throw CocoaError(.fileNoSuchFile)
    }
    let words = try String(contentsOf: directory.appendingPathComponent("vocab.txt"), encoding: .utf8)
    vocabulary = Dictionary(words.components(separatedBy: "\n").enumerated().map {
      (String($0.element), Int32($0.offset))
    }, uniquingKeysWith: { first, _ in first })
    compiledURL = try MLModel.compileModel(at: directory.appendingPathComponent("ChinesePassage.mlpackage"))
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    model = try MLModel(contentsOf: compiledURL, configuration: configuration)
  }

  deinit { try? FileManager.default.removeItem(at: compiledURL) }

  static func han(_ text: String) -> [String] {
    var seen = Set<Unicode.Scalar>()
    return text.unicodeScalars.compactMap {
      isHan($0) && seen.insert($0).inserted ? String($0) : nil
    }
  }

  private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
    (0x3400...0x9fff).contains(scalar.value) || (0x20000...0x323af).contains(scalar.value)
  }

  private func vector(_ text: String) throws -> [Float]? {
    var tokens: [Int32] = [101]
    var word = ""
    func finishWord() {
      defer { word = "" }
      guard !word.isEmpty, tokens.count < length - 1 else { return }
      if let id = vocabulary[word] { tokens.append(id); return }
      guard word.count <= 100 else { tokens.append(100); return }
      var pieces = [Int32]()
      var start = word.startIndex
      while start < word.endIndex {
        var end = word.endIndex
        while end > start {
          let piece = (start == word.startIndex ? "" : "##") + word[start..<end]
          if let id = vocabulary[piece] { pieces.append(id); break }
          end = word.index(before: end)
        }
        guard end > start else { tokens.append(100); return }
        start = end
      }
      tokens.append(contentsOf: pieces.prefix(length - 1 - tokens.count))
    }
    for ch in text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).unicodeScalars {
      if Self.isHan(ch) || CharacterSet.punctuationCharacters.contains(ch) {
        finishWord()
        if tokens.count < length - 1 { tokens.append(vocabulary[String(ch)] ?? 100) }
      } else if CharacterSet.whitespacesAndNewlines.contains(ch) || CharacterSet.controlCharacters.contains(ch) {
        finishWord()
      } else {
        word.unicodeScalars.append(ch)
      }
      if tokens.count >= length - 1 { break }
    }
    finishWord()
    tokens.append(102)
    let input = try MLMultiArray(shape: [1, NSNumber(value: length)], dataType: .int32)
    let ptr = input.dataPointer.assumingMemoryBound(to: Int32.self)
    for i in 0..<length { ptr[i] = i < tokens.count ? tokens[i] : 0 }
    let features = try MLDictionaryFeatureProvider(dictionary: ["tokens": MLFeatureValue(multiArray: input)])
    let prediction = try predictionLock.withLock { try model.prediction(from: features) }
    guard let out = prediction.featureValue(for: "embedding")?.multiArrayValue,
      out.count == 512 else { return nil }
    // Copy contiguous model output directly instead of boxing every component.
    let values: [Float]
    if out.dataType == .float32, out.shape.last == 512, out.strides.last == 1 {
      values = out.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(out.count)) }
    } else {
      values = (0..<out.count).map { out[$0].floatValue }
    }
    let norm = sqrt(vDSP.sumOfSquares(values))
    guard norm.isFinite && norm > 0 else { return nil }
    return vDSP.divide(values, norm)
  }

  struct Match {
    let chunk: Int64, key: String, score: Float
    let windowStart: Int
  }

  // Reserve two special tokens and up to 16 tokens for the title and separator.
  // Adjacent samples overlap on medium passages. On longer ones sample at most
  // three positions so cold inference stays bounded even for a 1,200-character chunk.
  private func windowStarts(count: Int, width: Int) -> [Int] {
    guard count > width else { return [0] }
    let last = count - width
    return last < width ? [0, last] : [0, last / 2, last]
  }

  package func passageVector(title: String, body: String) -> [Float]? {
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let titleLength = 15
    let width = length - titleLength - 3
    let titleSlice = trimmedTitle.prefix(titleLength)
    let sample: String
    if trimmedBody.isEmpty {
      guard !titleSlice.isEmpty else { return nil }
      sample = String(titleSlice)
    } else if titleSlice.isEmpty || trimmedBody.hasPrefix(titleSlice) {
      sample = String(trimmedBody.prefix(width))
    } else {
      sample = String(titleSlice) + "。" + String(trimmedBody.prefix(width))
    }
    guard !sample.isEmpty else { return nil }
    return try? vector(sample)
  }

  func rankedChunks(query: String, lexical: [Int64], db: Database) throws -> [Match] {
    guard let question = try? vector("为这个句子生成表示以用于检索相关文章：" + String(query.prefix(160))) else { return [] }
    let chars = Self.han(String(query.prefix(160)))
    guard !chars.isEmpty else { return [] }
    let allowed = "FROM search_chunk c JOIN search_allowed a ON a.key=c.source_reference_id"
    // Exhaust small scopes. In large workspaces bound cold inference as well as candidate memory.
    let small = try Int64.fetchAll(db, sql: "SELECT c.id " + allowed + " ORDER BY c.id LIMIT 97")
    var ids = small
    if small.count > 96 {
      let alternatives = chars.map { "\"" + $0 + "\"" }.joined(separator: " OR ")
      ids = Array(lexical.prefix(24)) + (try Int64.fetchAll(db, sql: """
        SELECT c.id FROM search_han JOIN search_chunk c ON c.id=search_han.rowid
        JOIN search_allowed a ON a.key=c.source_reference_id WHERE search_han MATCH ?
        ORDER BY bm25(search_han),c.id LIMIT 72
        """, arguments: [alternatives]))
    }
    let fetch = try db.cachedStatement(sql: "SELECT c.source_reference_id,c.folded_title,c.text,c.embedding " + allowed + " WHERE c.id=?")
    let save = try db.cachedStatement(sql: "UPDATE search_chunk SET embedding=? WHERE id=?")
    let dimension = question.count
    let titleLength = 15
    let width = length - titleLength - 3 // CLS, title separator, SEP
    var scored = [Match]()
    for id in Set(ids).sorted() {
      try Task.checkCancellation()
      guard let row = try Row.fetchOne(fetch, arguments: [id]) else { continue }
      let text: String = row["text"]
      let starts = windowStarts(count: text.count, width: width)
      let vectors: [Float]
      if let data: Data = row["embedding"],
        data.count == starts.count * dimension * MemoryLayout<Float>.size {
        var values = [Float](repeating: 0, count: starts.count * dimension)
        _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        vectors = values
      } else {
        let title = (row["folded_title"] as String).prefix(titleLength)
        // A generated title copied from the opening line would bias every
        // window back toward the head of the chunk.
        let prefix = title.isEmpty || text.hasPrefix(title) ? "" : String(title) + "。"
        var encoded = [Float]()
        for start in starts {
          try Task.checkCancellation()
          let window = text.dropFirst(start).prefix(width)
          guard let values = try? vector(prefix + window) else { break }
          encoded.append(contentsOf: values)
        }
        guard encoded.count == starts.count * dimension else { continue }
        vectors = encoded
        try save.execute(arguments: [encoded.withUnsafeBytes { Data($0) }, id])
      }
      // Max-pool cosine scores so a single relevant passage survives unrelated
      // material elsewhere in the chunk. Keep its position for source previews.
      var best: Match?
      for (i, start) in starts.enumerated() {
        let similarity = vDSP.dot(question, vectors[(i * dimension)..<((i + 1) * dimension)])
        if similarity >= Self.minimumSimilarity, similarity > (best?.score ?? 0) {
          best = Match(chunk: id, key: row["source_reference_id"], score: similarity, windowStart: start)
        }
      }
      if let best { scored.append(best) }
    }
    return scored.sorted { $0.score == $1.score ? $0.chunk < $1.chunk : $0.score > $1.score }
  }
}
