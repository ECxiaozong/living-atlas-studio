import AppKit
import SwiftUI

/// The canvas owns this cache. Active native views own their current document
/// independently, and neither view objects nor full PDF documents enter the cache.
@MainActor final class CanvasPreviewCache {
  private struct Entry {
    let value: Any
    let cost: Int
  }

  let countLimit: Int
  let byteLimit: Int
  private var values: [String: Entry] = [:]
  private var oldestFirst: [String] = []
  private(set) var cost = 0
  var count: Int { values.count }

  init(countLimit: Int = 96, byteLimit: Int = 16 * 1024 * 1024) {
    self.countLimit = max(1, countLimit)
    self.byteLimit = max(1, byteLimit)
  }

  func value<Value>(for key: String) -> Value? {
    guard let value = values[key]?.value as? Value else { return nil }
    oldestFirst.removeAll { $0 == key }
    oldestFirst.append(key)
    return value
  }

  func insert<Value>(_ value: Value, for key: String, cost bytes: Int) {
    guard bytes > 0, bytes <= byteLimit else { return }
    oldestFirst.removeAll { $0 == key }
    cost -= values.removeValue(forKey: key)?.cost ?? 0
    while (values.count >= countLimit || cost > byteLimit - bytes), let oldest = oldestFirst.first {
      oldestFirst.removeFirst()
      cost -= values.removeValue(forKey: oldest)?.cost ?? 0
    }
    values[key] = Entry(value: value, cost: bytes)
    oldestFirst.append(key)
    cost += bytes
  }

  func clear() {
    values.removeAll()
    oldestFirst.removeAll()
    cost = 0
  }
}

private struct CanvasPreviewCacheKey: EnvironmentKey {
  static let defaultValue: CanvasPreviewCache? = nil
}

extension EnvironmentValues {
  var canvasPreviews: CanvasPreviewCache? {
    get { self[CanvasPreviewCacheKey.self] }
    set { self[CanvasPreviewCacheKey.self] = newValue }
  }
}

/// The extra margin prevents repeated mounts from subpixel movement near the
/// viewport. Gesture updates may release old readers, and defer new mounts.
enum CanvasHydration {
  static let margin: CGFloat = 112
  static let gestureMargin: CGFloat = 288
  static let automaticLimit = 6

  static func readers(eligible: [String], protected: Set<String>, resumed: Set<String>,
                      whileMoving frozen: Set<String>?) -> Set<String> {
    if let frozen { return protected.union(frozen.intersection(eligible)) }
    var mounted = protected
    for id in eligible where mounted.count < automaticLimit || resumed.contains(id) {
      mounted.insert(id)
    }
    return mounted
  }
}
