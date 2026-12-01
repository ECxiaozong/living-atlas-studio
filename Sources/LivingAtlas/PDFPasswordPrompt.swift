import AppKit

@MainActor
func promptPDFPassword(_ title: String) -> String? {
  let sheet = NSAlert()
  sheet.messageText = AtlasL10n.Library.解锁(title)
  sheet.informativeText = AtlasL10n.Library.密码只用于本次打开的图谱
  let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
  input.placeholderString = AtlasL10n.Library.PDF密码
  sheet.accessoryView = input
  sheet.addButton(withTitle: AtlasL10n.Library.解锁2)
  sheet.addButton(withTitle: AtlasL10n.Library.取消)
  sheet.window.initialFirstResponder = input
  return sheet.runModal() == .alertFirstButtonReturn ? input.stringValue : nil
}
