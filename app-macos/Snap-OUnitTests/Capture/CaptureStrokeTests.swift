import CoreGraphics
import Foundation
import Testing

struct CaptureStrokeTests {
  private let size = CGSize(width: 320, height: 640)
  private let start = CGPoint(x: 20, y: 40)

  @Test
  func stationaryPointerLeavesARoundDot() {
    var builder = makeBuilder()
    builder.append(start, timestamp: 0)
    builder.append(start, timestamp: 1)
    let path = builder.stroke.outline()
    #expect(path.contains(start))
    #expect(path.boundingBoxOfPath.width == path.boundingBoxOfPath.height)
  }

  @Test
  func penSmoothsFastTremorAndEndsAtThePointer() {
    var builder = makeBuilder()
    for index in 1 ... 80 {
      let jitter: CGFloat = index.isMultiple(of: 2) ? 3 : -3
      builder.append(CGPoint(x: start.x + CGFloat(index), y: start.y + jitter), timestamp: Double(index) / 120)
    }
    let end = CGPoint(x: 120, y: 65)
    builder.finish(at: end, timestamp: 0.7)
    let path = builder.stroke.outline()
    #expect(path.contains(start))
    #expect(path.contains(end))
    for column in 30 ... 90 {
      #expect(path.contains(CGPoint(x: CGFloat(column), y: start.y)))
      #expect(!path.contains(CGPoint(x: CGFloat(column), y: start.y + 4)))
    }
  }

  @Test
  func sparseQuickTurnFollowsAnArcBetweenEvents() {
    let center = CGPoint(x: 145, y: 145)
    func point(_ degrees: CGFloat) -> CGPoint {
      let angle = degrees * .pi / 180
      return CGPoint(x: center.x + 110 * cos(angle), y: center.y + 110 * sin(angle))
    }
    var builder = CaptureStrokeBuilder(brush: CaptureBrush(tool: .pen, ink: .red), imageSize: size, point: point(0), timestamp: 0)
    for index in 1 ... 4 {
      builder.append(point(CGFloat(index) * 30), timestamp: Double(index) / 60)
    }
    let path = builder.stroke.outline()
    #expect(path.contains(point(75)))
    #expect(path.contains(point(105)))
  }

  @Test(arguments: CaptureDrawingTool.allCases)
  func slowReversalPreservesTheTurningPoint(tool: CaptureDrawingTool) {
    var builder = makeBuilder(tool: tool)
    for index in 1 ... 15 {
      builder.append(CGPoint(x: start.x + CGFloat(index), y: start.y), timestamp: Double(index) * 0.04)
    }
    let before = builder.stroke.outline().boundingBoxOfPath.maxX
    #expect(before >= start.x + 15)
    for index in 1 ... 15 {
      builder.append(CGPoint(x: start.x + 15 - CGFloat(index), y: start.y), timestamp: Double(15 + index) * 0.04)
      #expect(builder.stroke.outline().boundingBoxOfPath.maxX == before)
    }
  }

  @Test
  func chiselFollowsTheDirectionOfTheStrokeWithAShallowSlant() {
    var horizontal = makeBuilder(tool: .highlighter)
    horizontal.finish(at: CGPoint(x: start.x + 60, y: start.y), timestamp: 1)
    let bounds = horizontal.stroke.outline().boundingBoxOfPath
    let slant = (bounds.width - 60) / bounds.height
    #expect((0.14 ... 0.18).contains(slant))
    var vertical = makeBuilder(tool: .highlighter)
    vertical.finish(at: CGPoint(x: start.x, y: start.y + 60), timestamp: 1)
    let rotated = vertical.stroke.outline().boundingBoxOfPath
    #expect(abs(rotated.height - bounds.width) < 0.001)
    #expect(abs(rotated.width - bounds.height) < 0.001)
  }

  @Test
  func penThinsAsMovementAcceleratesAndWidensWhenItSlows() {
    var builder = makeBuilder()
    var time = 0.0
    for index in 1 ... 60 {
      time += (21 ... 40).contains(index) ? 0.004 : 0.05
      builder.append(CGPoint(x: start.x + CGFloat(index) * 4, y: start.y), timestamp: time)
    }
    let path = builder.stroke.outline()
    #expect(path.contains(CGPoint(x: 80, y: start.y + 2)))
    #expect(path.contains(CGPoint(x: 160, y: start.y)))
    #expect(!path.contains(CGPoint(x: 160, y: start.y + 2)))
    #expect(path.contains(CGPoint(x: 240, y: start.y + 2)))
  }

  @Test(arguments: CaptureInk.allCases)
  func crossingWithinOneDragMatchesAFreshCoat(ink: CaptureInk) throws {
    let points = [start, CGPoint(x: 210, y: 40), CGPoint(x: 210, y: 12), CGPoint(x: 120, y: 12), CGPoint(x: 120, y: 70)]
    func render(_ drags: [ClosedRange<Int>]) throws -> [Int] {
      let context = try #require(CGContext(
        data: nil, width: 320, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      for range in drags {
        var builder = CaptureStrokeBuilder(
          brush: CaptureBrush(tool: .highlighter, ink: ink), imageSize: size, point: points[range.lowerBound], timestamp: 0
        )
        for index in range.dropFirst() {
          builder.append(points[index], timestamp: Double(index) * 4)
        }
        builder.finish(at: points[range.upperBound], timestamp: 20)
        builder.stroke.draw(in: context, frame: CGRect(origin: .zero, size: size))
      }
      let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
      let center = 40 * context.bytesPerRow + 120 * 4
      return (0 ..< 4).map { Int(bytes[center + $0]) }
    }
    let base = try render([0 ... 1])
    let crossing = try render([0 ... 4])
    let lifted = try render([0 ... 3, 3 ... 4])
    #expect((90 ... 135).contains(base[3]))
    #expect(crossing[3] > base[3] + 40)
    for channel in 0 ..< 4 {
      #expect(abs(crossing[channel] - lifted[channel]) <= 8)
    }
  }

  @Test
  func highlighterShadesEachPixelOfTheCurrentImage() throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    func paper() throws -> CGContext {
      try #require(CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
    }
    var marker = CaptureStrokeBuilder(
      brush: CaptureBrush(tool: .highlighter, ink: .yellow), imageSize: size, point: start, timestamp: 0
    )
    marker.finish(at: CGPoint(x: 220, y: 40), timestamp: 1)
    let frame = CGRect(origin: .zero, size: size)
    let probe = CGRect(x: 100, y: 38, width: 1, height: 1)
    let base = try paper()
    base.translateBy(x: 0, y: size.height)
    base.scaleBy(x: 1, y: -1)
    func highlighted(_ strokes: [CaptureStroke]) throws -> [Int] {
      let image = try CaptureStroke.render(strokes, on: #require(base.makeImage()))
      let sample = try #require(image.cropping(to: probe))
      let pixel = try #require(CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      pixel.draw(sample, in: CGRect(origin: .zero, size: probe.size))
      let bytes = try #require(pixel.data).assumingMemoryBound(to: UInt8.self)
      return (0 ..< 3).map { Int(bytes[$0]) }
    }
    base.setFillColor(gray: 1, alpha: 1)
    base.fill(frame)
    let white = try highlighted([marker.stroke])
    #expect(white[0] >= 250 && white[1] >= 230 && white[2] < 170)
    base.setFillColor(gray: 0, alpha: 1)
    base.fill(probe)
    let black = try highlighted([marker.stroke])
    // Keep the stroke visible on black and the letters legible on white.
    #expect((45 ... 70).contains(black[0]) && black[2] < 10)
    base.fill(frame)
    #expect(try highlighted([marker.stroke]) == black)
    let twice = try highlighted([marker.stroke, marker.stroke])
    #expect(twice[0] > black[0] && twice[0] < 2 * black[0])

    let dot = CaptureStrokeBuilder(
      brush: CaptureBrush(tool: .pen, ink: .white), imageSize: size, point: probe.origin, timestamp: 0
    )
    #expect(try highlighted([dot.stroke, marker.stroke]) == white)

    // A yellow stroke adds red and green to a saturated blue surface.
    base.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1))
    base.fill(probe)
    let blue = try highlighted([marker.stroke])
    #expect(blue[0] > 130 && blue[1] > 120 && blue[2] >= 80)
    // The same pigment should be visible between the glyphs of a dark code sample.
    base.setFillColor(CGColor(srgbRed: 0.035, green: 0.04, blue: 0.065, alpha: 1))
    base.fill(probe)
    let shadow = try highlighted([marker.stroke])
    #expect(shadow[0] > 65 && shadow[1] > 55)
  }

  @Test(arguments: [0.0, 1.0])
  func pigmentPoolsAtTheEdgeOfASharpTurn(background: Double) throws {
    var builder = CaptureStrokeBuilder(
      brush: CaptureBrush(tool: .highlighter, ink: .yellow),
      imageSize: size, point: start, timestamp: 0
    )
    builder.append(CGPoint(x: 200, y: 40), timestamp: 3)
    builder.finish(at: CGPoint(x: 60, y: 80), timestamp: 6)
    let context = try #require(CGContext(
      data: nil, width: 320, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.translateBy(x: 0, y: 100)
    context.scaleBy(x: 1, y: -1)
    let frame = CGRect(origin: .zero, size: size)
    context.setFillColor(gray: background, alpha: 1)
    context.fill(frame)
    builder.stroke.draw(in: context, frame: frame)
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    func yellow(at column: Int) -> Int {
      let sum = (38 ... 42).reduce(0) { total, row in
        let base = row * context.bytesPerRow + column * 4
        return total + Int(pixels[base]) - Int(pixels[base + 2])
      }
      return sum / 5
    }
    // At 190 the two arms already overlap. The strongest color belongs at the pivot.
    #expect(yellow(at: 199) > yellow(at: 190) + 5)
  }

  @Test
  func liftingASettledHighlighterKeepsTheVisibleTip() {
    var builder = makeBuilder(tool: .highlighter)
    let end = CGPoint(x: 150, y: 40)
    builder.append(end, timestamp: 2)
    let visible = builder.stroke
    builder.finish(at: end, timestamp: 2.1)
    #expect(builder.stroke == visible)
  }

  @Test
  func feltTextureIsAnchoredToTheImageWhenCropped() throws {
    var builder = makeBuilder(tool: .highlighter)
    builder.finish(at: CGPoint(x: 270, y: 45), timestamp: 1)
    func render(startingAt left: Int) throws -> [UInt8] {
      let context = try #require(CGContext(
        data: nil, width: 320 - left, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      context.translateBy(x: 0, y: 100)
      context.scaleBy(x: 1, y: -1)
      builder.stroke.draw(in: context, frame: CGRect(origin: CGPoint(x: -left, y: 0), size: size))
      let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
      return (110 ... 180).map { pixels[42 * context.bytesPerRow + ($0 - left) * 4 + 3] }
    }
    let full = try render(startingAt: 0)
    let cropped = try render(startingAt: 97)
    #expect(Set(full).count > 4)
    #expect(full == cropped)
  }

  private func makeBuilder(tool: CaptureDrawingTool = .pen) -> CaptureStrokeBuilder {
    CaptureStrokeBuilder(brush: CaptureBrush(tool: tool, ink: .red), imageSize: size, point: start, timestamp: 0)
  }
}
