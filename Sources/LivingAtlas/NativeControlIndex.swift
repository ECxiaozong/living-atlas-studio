import AppKit
import AtlasIPC
import CryptoKit

/// Resolve only the mounted workspace's own window. Querying NSView directly
/// misses SwiftUI's virtual controls. Never read editor values or web content.
@MainActor struct NativeControlIndex {
  private struct Item {
    let id, role, label, identifier: String
    let element: AXUIElement
    let actions: [String]
    var enabled: Bool { element.attribute("AXEnabled") as? Bool == true }
  }
  private var items: [Item] = []

  init(window: NSWindow, scope: String) {
    let app = AXUIElementCreateApplication(getpid())
    let original = window.accessibilityIdentifier()
    let key = UUID().uuidString
    window.setAccessibilityIdentifier(key)
    defer { window.setAccessibilityIdentifier(original) }
    guard let windows = app.attribute("AXWindows") as? [AXUIElement],
      let root = windows.first(where: { $0.attribute("AXIdentifier") as? String == key }) else { return }
    var count = 0
    let enabledRoles: Set<String> = ["AXButton","AXCheckBox","AXSwitch","AXRadioButton","AXMenuButton",
      "AXPopUpButton","AXDisclosureTriangle","AXSlider","AXIncrementor","AXColorWell","AXTab"]
    let excluded: Set<String> = ["AXWebArea","AXSheet","AXWindow","AXTextField","AXTextArea","AXSecureTextField"]
    func visit(_ node: AXUIElement, path: String, depth: Int) {
      guard depth < 48, count < 12000 else { return }
      count += 1
      let role = node.attribute("AXRole") as? String ?? ""
      guard !excluded.contains(role) else { return }
      if enabledRoles.contains(role) {
        let subrole = node.attribute("AXSubrole") as? String ?? ""
        guard !["AXCloseButton","AXMinimizeButton","AXZoomButton","AXFullScreenButton"].contains(subrole) else { return }
        let label = node.attribute("AXDescription") as? String ?? ""
        let title = label.isEmpty ? node.attribute("AXTitle") as? String ?? "" : label
        let identifier = node.attribute("AXIdentifier") as? String ?? ""
        let data = [scope,path,role,title,identifier].joined(separator: "\u{1f}")
        let hash = SHA256.hash(data: Data(data.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        var available: CFArray?
        AXUIElementCopyActionNames(node, &available)
        let names = available as? [String] ?? []
        var actions = Self.operations.keys.filter { names.contains(Self.operations[$0]!) }.sorted()
        var editable = DarwinBoolean(false)
        if ["AXSlider","AXIncrementor"].contains(role),
          AXUIElementIsAttributeSettable(node, "AXValue" as CFString, &editable) == .success,
          editable.boolValue { actions.append("set-number") }
        if !actions.isEmpty {
          items.append(Item(id: hash, role: role, label: title, identifier: identifier, element: node, actions: actions))
        }
      }
      for (index, child) in (node.attribute("AXChildren") as? [AXUIElement] ?? []).enumerated() {
        visit(child, path: path + "/" + String(index), depth: depth + 1)
      }
    }
    for (index, child) in (root.attribute("AXChildren") as? [AXUIElement] ?? []).enumerated() {
      visit(child, path: "\(window.windowNumber)/\(index)", depth: 0)
    }
  }

  private static let operations = ["press":"AXPress","increment":"AXIncrement","decrement":"AXDecrement","show-menu":"AXShowMenu"]

  func list(query: String) -> [AgentValue] {
    items.compactMap { item in
      guard query.isEmpty || [item.role,item.identifier,item.label].contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return nil }
      return .object(["id": .string(item.id), "role": .string(item.role), "label": .string(item.label),
        "identifier": .string(item.identifier), "enabled": .bool(item.enabled),
        "actions": .list(item.actions.map(AgentValue.string))])
    }
  }

  func perform(_ params: [String: AgentValue]) throws -> AgentValue {
    guard let action = params["action"]?.text, let id = params["id"]?.text,
      let item = items.first(where: { $0.id == id }), item.enabled,
      item.actions.contains(action), (action == "set-number") == (params["value"] != nil) else { throw AgentFault.invalid }
    let element = item.element
    if let name = Self.operations[action] {
      guard AXUIElementPerformAction(element, name as CFString) == .success else { throw AgentFault.invalid }
    } else {
      guard action == "set-number", case .number(let value) = params["value"],
        let minimum = element.attribute("AXMinValue") as? NSNumber, let maximum = element.attribute("AXMaxValue") as? NSNumber,
        value >= minimum.doubleValue, value <= maximum.doubleValue,
        AXUIElementSetAttributeValue(element,"AXValue" as CFString, NSNumber(value: value)) == .success else { throw AgentFault.invalid }
    }
    return .object(["id": .string(id), "action": .string(action), "accepted": .bool(true)])
  }
}

private extension AXUIElement {
  func attribute(_ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    AXUIElementCopyAttributeValue(self, name as CFString, &result)
    return result
  }
}
