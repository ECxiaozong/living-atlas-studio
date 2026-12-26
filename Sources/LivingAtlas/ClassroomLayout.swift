import Foundation

enum ClassroomLayout {
  static func usableWritingRect(windowFrame: CGRect, canvasSize: CGSize, teleprompterFrame: CGRect?,
                                teleprompterVisible: Bool, teleprompterCompact: Bool) -> CGRect {
    var area = CGRect(origin: .zero, size: canvasSize)
    guard teleprompterVisible, !teleprompterCompact, let panel = teleprompterFrame,
          panel.midX > windowFrame.midX, windowFrame.intersects(panel) else { return area }
    // Reserve the whole strip to the right of the panel's leading edge, including the docking gap.
    let covered = windowFrame.maxX - max(windowFrame.minX, panel.minX)
    area.size.width = max(area.width * 0.4, area.width - covered)
    return area
  }

  static func problemOrigin(for bounds: CGRect, in writingRect: CGRect, topClearance: CGFloat = 76) -> CGPoint {
    let spare = max(0, writingRect.width - bounds.width)
    return CGPoint(x: writingRect.minX + min(44, spare / 2), y: writingRect.minY + topClearance)
  }
}
