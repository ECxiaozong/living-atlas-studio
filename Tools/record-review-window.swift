import AppKit
import Foundation
import ScreenCaptureKit

private final class Recorder: NSObject, SCRecordingOutputDelegate {
  func recordingOutputDidStartRecording(_ output: SCRecordingOutput) {
    print("ready")
    fflush(stdout)
  }

  func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
  }

  func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { exit(0) }
}

@main private struct WindowRecording {
  static func main() async {
    do { try await record() }
    catch {
      FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      exit(1)
    }
  }

  @MainActor private static func record() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let args = CommandLine.arguments
    guard args.count == 4, let pid = Int32(args[1]) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    guard let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == "local.livingatlas.mac" else {
      throw CocoaError(.fileNoSuchFile)
    }
    app.activate(options: [.activateAllWindows])
    let deadline = Date().addingTimeInterval(6)
    var selected: SCWindow?
    repeat {
      let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
      selected = content.windows.filter {
        $0.owningApplication?.processID == pid && $0.title == "Living Atlas" && $0.windowLayer == 0
          && $0.frame.width > 700 && $0.frame.height > 450
      }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
      if selected == nil { try await Task.sleep(for: .milliseconds(150)) }
    } while selected == nil && Date() < deadline
    guard let window = selected else {
      throw NSError(domain: "LivingAtlasReview", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "未找到可录制的 Living Atlas 主窗口。"])
    }
    let settings = SCStreamConfiguration()
    settings.width = Int(window.frame.width) / 2 * 2
    settings.height = Int(window.frame.height) / 2 * 2
    settings.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: settings, delegate: nil)
    let recording = SCRecordingOutputConfiguration()
    recording.outputURL = URL(fileURLWithPath: args[2])
    let delegate = Recorder()
    let output = SCRecordingOutput(configuration: recording, delegate: delegate)
    try stream.addRecordingOutput(output)
    try await stream.startCapture()
    while !FileManager.default.fileExists(atPath: args[3]) {
      try await Task.sleep(for: .milliseconds(150))
    }
    try await stream.stopCapture()
    try await Task.sleep(for: .seconds(3))
  }
}
