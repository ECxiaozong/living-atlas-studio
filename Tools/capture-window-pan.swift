import AppKit
import Foundation
import ScreenCaptureKit

final class Timing: NSObject, SCStreamOutput {
  var stamps = [Double]()
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard
      let info =
        (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]])?.first,
      let n = info[.status] as? Int, n == SCFrameStatus.complete.rawValue
    else { return }
    stamps.append(CMTimeGetSeconds(sampleBuffer.presentationTimeStamp))
  }
}
@main struct Probe {
  static func main() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard [2, 4].contains(CommandLine.arguments.count), let pid = Int32(CommandLine.arguments[1]),
      let application = NSRunningApplication(processIdentifier: pid),
      application.bundleIdentifier == "local.livingatlas.mac"
    else { throw CocoaError(.fileNoSuchFile) }
    application.activate(options: [.activateAllWindows])
    try await Task.sleep(for: .milliseconds(350))
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard
      let w = content.windows.filter({
        $0.owningApplication?.processID == pid && $0.title == "Living Atlas" && $0.windowLayer == 0
      }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
      w.frame.width > 700, w.frame.height > 450
    else { throw NSError(domain: "Window", code: 1) }
    let c = SCStreamConfiguration()
    c.width = Int(w.frame.width)
    c.height = Int(w.frame.height)
    c.showsCursor = false
    c.minimumFrameInterval = CMTime(value: 1, timescale: 120)
    let timing = Timing()
    let queue = DispatchQueue(label: "window.timing")
    let stream = SCStream(
      filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: nil)
    try stream.addStreamOutput(timing, type: .screen, sampleHandlerQueue: queue)
    try await stream.startCapture()
    try await Task.sleep(for: .milliseconds(500))
    let clock = ContinuousClock()
    let start = clock.now
    queue.sync { timing.stamps.removeAll() }
    let mouse: CGPoint
    if CommandLine.arguments.count == 4 {
      guard let x = Double(CommandLine.arguments[2]), let y = Double(CommandLine.arguments[3]),
            x >= 0, x < w.frame.width, y >= 0, y < w.frame.height else { throw CocoaError(.validationMissingMandatoryProperty) }
      mouse = CGPoint(x: w.frame.minX + x, y: w.frame.minY + y)
    } else { mouse = CGPoint(x: w.frame.maxX - 40, y: w.frame.minY + 218) }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw NSError(domain: "Inactive", code: 1)
    }
    var hit: AXUIElement?
    var owner: pid_t = 0
    guard
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(mouse.x), Float(mouse.y), &hit) == .success,
      let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid
    else { throw NSError(domain: "Hit", code: 1) }
    let previous = CGEvent(source: nil)?.location
    defer { if let previous { CGWarpMouseCursorPosition(previous) } }
    CGEvent(
      mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: mouse, mouseButton: .left)?
      .post(tap: .cghidEventTap)
    try await Task.sleep(for: .milliseconds(50))
    for i in 0..<180 {
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
        throw NSError(domain: "ChangedWindow", code: 2)
      }
      let positive = CommandLine.arguments.count == 4 ? (i / 20).isMultiple(of: 2) : i / 45 == 1
      let delta: Int32 = positive ? 3 : -3
      let evt = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: delta,
        wheel3: 0)!
      evt.location = mouse
      evt.post(tap: .cghidEventTap)
      try await clock.sleep(until: start.advanced(by: .microseconds(Int64(i + 1) * 16667)))
    }
    let stamps = queue.sync { timing.stamps }
    try await stream.stopCapture()
    print(String(decoding: try JSONEncoder().encode(stamps), as: UTF8.self))
  }
}
