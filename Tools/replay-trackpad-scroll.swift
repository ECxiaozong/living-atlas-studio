// Synthesizes a precise scroll and momentum sequence on one verified app window.
import AppKit

let args = CommandLine.arguments
guard args.count == 6, let pid = Int32(args[1]), let x = Double(args[2]), let y = Double(args[3]),
      let dx = Int32(args[4]), let dy = Int32(args[5]),
      let target = NSRunningApplication(processIdentifier: pid),
      let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]],
      let window = info.first(where: { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
        ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 && $0[kCGWindowName as String] as? String == "Living Atlas" }),
      let bounds = window[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds), rect.contains(CGPoint(x: rect.minX+x, y: rect.minY+y))
else { fputs("Cannot locate target window or coordinates.\n", stderr); exit(2) }
if !target.isActive {
  target.activate(options: [.activateAllWindows])
  let ax = AXUIElementCreateApplication(pid)
  var focused: CFTypeRef?
  if AXUIElementCopyAttributeValue(ax, kAXMainWindowAttribute as CFString, &focused) == .success, let focused {
    AXUIElementPerformAction(focused as! AXUIElement, kAXRaiseAction as CFString)
  }
  for _ in 0..<100 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { RunLoop.current.run(until: Date().addingTimeInterval(0.025)) }
}
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { fputs("Target window inactive.\n", stderr); exit(2) }
let point = CGPoint(x: rect.minX+x, y: rect.minY+y)
func targetOwnsPoint() -> Bool {
  var element: AXUIElement?, owner: pid_t = 0
  return AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success
    && element.map { AXUIElementGetPid($0, &owner) == .success && owner == pid } == true
}
for _ in 0..<60 where !targetOwnsPoint() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
guard targetOwnsPoint() else { fputs("Point is obscured.\n", stderr); exit(3) }
// Record only the hit role hierarchy. Reader text and window titles are unnecessary here.
var hit: AXUIElement?
AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
var roles = [String]()
while let element = hit, roles.count < 12 {
  var role: CFTypeRef?, parent: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
        let role = role as? String else { break }
  roles.append(role)
  guard role != "AXWindow", AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
        let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
  hit = (parent as! AXUIElement)
}
let previous = CGEvent(source: nil)?.location
defer { if let previous { CGWarpMouseCursorPosition(previous) } }
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(50000)
func scroll(_ factor: Int32, _ phase: Int64, _ momentum: Int64) {
  guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
        let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:factor*dy,wheel2:factor*dx,wheel3:0)
  else { exit(4) }
  event.location = point
  event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
  event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
  event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
  event.post(tap: .cghidEventTap)
  usleep(16000)
}
scroll(1,1,0)
for _ in 0..<11 { scroll(1,2,0) }
scroll(0,4,0)
scroll(1,0,1)
for _ in 0..<4 { scroll(1,0,2) }
scroll(0,0,3)
let receipt = try JSONSerialization.data(withJSONObject: ["screen_point": [point.x, point.y], "ax_roles": roles])
FileHandle.standardOutput.write(receipt)
