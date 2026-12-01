import AtlasCore
import SwiftUI

/// A row names a particular spatial entrance, even when several entrances share their content.
enum CanvasDirectory {
  enum Destination: Hashable {
    case region(String)
    case entry(String)
  }
  struct Row: Identifiable {
    let id: Destination
    let title, detail, path, icon: String
    var label: String { [title, detail, path].filter { !$0.isEmpty }.joined(separator: " · ") }
  }
}
