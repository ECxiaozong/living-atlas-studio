// Run Vision outside the UI process. Earlier PDFKit tests can leave its compute backend unavailable.
import Foundation
import ImageIO
import Vision

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let request = VNRecognizeTextRequest()
request.recognitionLanguages = ["zh-Hans", "en-US"]
request.customWords = [CommandLine.arguments[2]]
request.recognitionLevel = .accurate
do {
  try VNImageRequestHandler(url: input).perform([request])
} catch {
  request.revision = VNRecognizeTextRequestRevision3
  for (stage, devices) in try request.supportedComputeStageDevices {
    if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) {
      request.setComputeDevice(cpu, for: stage)
    }
  }
  try VNImageRequestHandler(url: input).perform([request])
}
let text = CommandLine.arguments[2].filter { !$0.isWhitespace }
let boxes = (request.results ?? []).compactMap { observation -> CGRect? in
  guard let candidate = observation.topCandidates(1).first,
        candidate.string.filter({ !$0.isWhitespace }).contains(text) else { return nil }
  if CommandLine.arguments.dropFirst(3).contains("--word") {
    let pattern = text.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s*"#)
    guard let range = candidate.string.range(of: pattern, options: .regularExpression),
      let box = try? candidate.boundingBox(for: range) else { return nil }
    return box.boundingBox
  }
  return observation.boundingBox
}
try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(boxes))
