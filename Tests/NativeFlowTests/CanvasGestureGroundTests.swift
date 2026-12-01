import AppKit
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor struct CanvasGestureGroundTests {
  @Test func releasingSpaceDuringDragKeepsOwnershipUntilMouseUp() throws {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
                          styleMask: [.borderless], backing: .buffered, defer: true)
    let surface = MapSurface(frame: CGRect(origin: .zero, size: window.frame.size))
    window.contentView = surface
    var movements = [CGPoint](), rectangles = [CGRect](), ownership = [Bool]()
    var asks = 0
    surface.pan = { movements.append(CGPoint(x: $0, y: $1)) }
    surface.box = { rect, _, done in if done, let rect { rectangles.append(rect) } }
    surface.askAt = { _ in asks += 1 }
    surface.temporaryPan = { ownership.append($0) }
    func space(_ type: NSEvent.EventType) throws -> NSEvent {
      try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
        isARepeat: false, keyCode: 49))
    }
    func mouse(_ type: NSEvent.EventType, _ x: Int, _ y: Int, clicks: Int = 1) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
    }
    surface.keyDown(with: try space(.keyDown))
    surface.mouseDown(with: try mouse(.leftMouseDown, 32, 80, clicks: 2))
    surface.mouseDragged(with: try mouse(.leftMouseDragged, 42, 95))
    surface.keyUp(with: try space(.keyUp))
    surface.mouseDragged(with: try mouse(.leftMouseDragged, 45, 99))
    surface.mouseUp(with: try mouse(.leftMouseUp, 45, 99))
    #expect(movements == [CGPoint(x: 10, y: -15), CGPoint(x: 3, y: -4)])
    #expect(asks == 0 && rectangles.isEmpty)
    #expect(ownership.first == true && ownership.last == false)
    surface.mouseDown(with: try mouse(.leftMouseDown, 20, 40))
    surface.mouseDragged(with: try mouse(.leftMouseDragged, 60, 90))
    surface.mouseUp(with: try mouse(.leftMouseUp, 60, 90))
    #expect(rectangles.map(\.size) == [CGSize(width: 40, height: 50)])
    #expect(movements.count == 2)
  }

  @Test func paperAndTerrainStayAtTheSameWorldPoint() throws {
    let world = CGRect(x: 720, y: 610, width: 675, height: 225)
    let first = WorldGroundProjection(origin: CGPoint(x: -670, y: -568), zoom: 1)
    let moved = WorldGroundProjection(origin: CGPoint(x: -638, y: -568), zoom: 1)
    #expect(first.screenRect(world).offsetBy(dx: 32, dy: 0) == moved.screenRect(world))
    #expect(first.phase(-81, step: 40) == 39)
    #expect(WorldGroundProjection(origin: .zero, zoom: 0.05).gridSpacing >= 12)

    func crop(_ projection: WorldGroundProjection, x: Int) throws -> [UInt8] {
      let ground = CanvasWorldGround(projection: projection, prominent: true).frame(width: 480, height: 320)
      let raster = try #require(ImageRenderer(content: ground).cgImage)
      let patch = try #require(raster.cropping(to: CGRect(x: x, y: 40, width: 160, height: 190)))
      var bytes = [UInt8](repeating: 0, count: 160*190*4)
      try bytes.withUnsafeMutableBytes { buffer in
        let ctx = try #require(CGContext(data: buffer.baseAddress, width: 160, height: 190, bitsPerComponent: 8,
          bytesPerRow: 160*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(patch, in: CGRect(x: 0, y: 0, width: 160, height: 190))
      }
      return bytes
    }
    let a = try crop(first, x: 84), b = try crop(moved, x: 116)
    let aligned = zip(a,b).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
    let fixed = try crop(moved, x: 84)
    let misaligned = zip(a,fixed).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
    // Ink is faint. An unaligned crop must differ while the world-aligned crop agrees.
    #expect(misaligned > 0)
    #expect(aligned < misaligned/3)
  }
}
