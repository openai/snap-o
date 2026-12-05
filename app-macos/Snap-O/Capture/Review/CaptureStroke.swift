import CoreGraphics
import Foundation
import struct SwiftUI.Path

enum CaptureDrawingTool: CaseIterable {
  case pen, highlighter
}

enum CaptureInk: String, CaseIterable {
  case red, orange, yellow, green, blue, violet, white, graphite

  var color: CGColor {
    switch self {
    case .red: CGColor(srgbRed: 1, green: 0.21, blue: 0.30, alpha: 1)
    case .orange: CGColor(srgbRed: 1, green: 0.52, blue: 0.12, alpha: 1)
    case .yellow: CGColor(srgbRed: 1, green: 0.87, blue: 0.08, alpha: 1)
    case .green: CGColor(srgbRed: 0.08, green: 0.82, blue: 0.48, alpha: 1)
    case .blue: CGColor(srgbRed: 0.06, green: 0.63, blue: 1, alpha: 1)
    case .violet: CGColor(srgbRed: 0.64, green: 0.38, blue: 1, alpha: 1)
    case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    case .graphite: CGColor(srgbRed: 0.14, green: 0.14, blue: 0.17, alpha: 1)
    }
  }
}

struct CaptureBrush: Equatable {
  let tool: CaptureDrawingTool
  let ink: CaptureInk

  fileprivate func radius(shortEdge: CGFloat, speed: CGFloat) -> CGFloat {
    switch tool {
    case .pen: shortEdge * (0.008 - 0.0035 * min(1, speed / 2.5))
    case .highlighter: shortEdge * 0.024
    }
  }
}

/// Positions and radii are in pixels, measured from the top left of the full screenshot.
struct CaptureStroke: Equatable {
  fileprivate struct Sample: Equatable {
    let point: CGPoint
    let radius: CGFloat
    var direction: CGVector
    var position: CGFloat = 0

    var slant: CGVector {
      CGVector(dx: -direction.dy - direction.dx * 0.156, dy: direction.dx - direction.dy * 0.156)
    }

    var nib: [CGPoint] {
      let travel = position / radius
      let left = -0.88 + 0.018 * sin(travel * 2.8) + 0.013 * sin(travel * 5.3)
      let right = 0.88 + 0.024 * sin(travel * 1.6) + 0.012 * sin(travel * 4.1)
      return [point.offset(along: slant, by: radius * left), point.offset(along: slant, by: radius * right)]
    }
  }

  let brush: CaptureBrush
  let imageSize: CGSize
  fileprivate var samples: [Sample]
  fileprivate var crossings: [Path] = []
  fileprivate var folds: [Path] = []
  fileprivate var pivots: [Int] = []
  fileprivate var bounds: CGRect
  private static let batchSize = 48
  fileprivate var completedOutlines: [Path] = []

  static func render(_ strokes: [CaptureStroke], on image: CGImage) throws -> CGImage {
    guard !strokes.isEmpty else { return image }

    let space = image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
    guard let space, let context = CGContext(
      data: nil, width: image.width, height: image.height,
      bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw CocoaError(.fileWriteUnknown) }
    let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.draw(image, in: frame)
    context.translateBy(x: 0, y: frame.height)
    context.scaleBy(x: 1, y: -1)
    for stroke in strokes {
      let backdrop = stroke.brush.tool == .highlighter ? context.makeImage() : nil
      stroke.draw(in: context, frame: frame, backdrop: backdrop)
    }
    guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return result
  }

  func draw(in context: CGContext, frame: CGRect, backdrop: CGImage? = nil) {
    context.saveGState()
    defer { context.restoreGState() }
    context.clip(to: frame)
    context.translateBy(x: frame.minX, y: frame.minY)
    context.scaleBy(x: frame.width / imageSize.width, y: frame.height / imageSize.height)
    if brush.tool == .pen {
      let halo = CGColor(gray: brush.ink == .graphite ? 1 : 0, alpha: 0.16)
      context.setShadow(offset: .zero, blur: min(frame.width, frame.height) * 0.005, color: halo)
    } else {
      let margin = samples[0].radius * 1.25
      context.clip(to: bounds.insetBy(dx: -margin, dy: -margin))
      guard !context.boundingBoxOfClipPath.isEmpty else { return }
      let region = context.boundingBoxOfClipPath.integral.intersection(CGRect(origin: .zero, size: imageSize))
      if let backdrop, let ink = CaptureHighlightShader.layer(self, over: backdrop, in: region) {
        context.translateBy(x: region.minX, y: region.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(ink, in: CGRect(origin: .zero, size: region.size))
        return
      }
    }
    context.setFillColor(brush.ink.color)
    let isMarker = brush.tool == .highlighter
    if isMarker {
      context.setStrokeColor(brush.ink.color)
      context.setLineJoin(.round)
      context.setLineCap(.round)
      context.setLineWidth(samples[0].radius * 0.24)
    }
    // Shade the highlighter inside its outline before compositing it onto the image.
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    let batchSize = Self.batchSize
    for start in stride(from: 0, to: max(1, samples.count - 1), by: batchSize) {
      let end = min(start + batchSize, samples.count - 1)
      let index = start / batchSize
      if index < completedOutlines.count {
        context.addPath(completedOutlines[index].cgPath)
      } else {
        context.addPath(outline(of: samples[start ... end]))
      }
      context.drawPath(using: isMarker ? .fillStroke : .fill)
    }
    if isMarker { shadeInk(in: context, batchSize: batchSize) }
    context.endTransparencyLayer()
  }

  private func shadeInk(in context: CGContext, batchSize: Int) {
    // The opaque outline masks the varying density of the ink inside it.
    context.setBlendMode(.sourceIn)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    defer { context.endTransparencyLayer() }
    context.setAlpha(0.49)
    context.fill(context.boundingBoxOfClipPath)
    addFeltTexture(to: context)
    let pigment = brush.ink.color
    func coat(_ paths: [Path], opacity: CGFloat) {
      guard !paths.isEmpty else { return }
      context.setAlpha(opacity)
      context.setFillColor(pigment)
      context.setStrokeColor(pigment)
      context.beginTransparencyLayer(auxiliaryInfo: nil)
      for start in stride(from: 0, to: paths.count, by: batchSize) {
        for path in paths[start ..< min(paths.count, start + batchSize)] {
          context.addPath(path.cgPath)
        }
        context.drawPath(using: .fillStroke)
      }
      context.endTransparencyLayer()
    }
    coat(folds, opacity: 0.17)
    coat(crossings, opacity: 0.46)
    guard let clear = pigment.copy(alpha: 0), let gradient = CGGradient(
      colorsSpace: pigment.colorSpace, colors: [pigment, clear] as CFArray, locations: nil
    ) else { return }
    func pool(at sample: Sample) {
      context.saveGState()
      let width = sample.radius * 0.52, height = sample.radius * 1.8
      context.concatenate(CGAffineTransform(
        a: sample.direction.dx * width, b: sample.direction.dy * width,
        c: sample.slant.dx * height, d: sample.slant.dy * height,
        tx: sample.point.x, ty: sample.point.y
      ))
      context.clip(to: CGRect(x: -1, y: -1, width: 2, height: 2))
      context.drawRadialGradient(
        gradient,
        startCenter: .zero,
        startRadius: 0.2,
        endCenter: .zero,
        endRadius: 1,
        options: .drawsBeforeStartLocation
      )
      context.restoreGState()
    }
    context.setAlpha(0.17)
    if let start = samples.first { pool(at: start) }
    context.setAlpha(0.04)
    if samples.count > 1, let end = samples.last { pool(at: end) }
    context.setAlpha(0.40)
    for index in pivots {
      pool(at: samples[index])
    }
  }

  private func addFeltTexture(to context: CGContext) {
    context.saveGState()
    defer { context.restoreGState() }
    context.setBlendMode(.destinationOut)
    let radius = samples[0].radius
    if let grain = Self.grain {
      context.setAlpha(0.10)
      let side = ceil(radius * 7)
      let clip = context.boundingBoxOfClipPath
      let origin = samples[0].point
      let left = origin.x + floor((clip.minX - origin.x) / side) * side
      let top = origin.y + floor((clip.minY - origin.y) / side) * side
      for row in stride(from: top, to: clip.maxY, by: side) {
        for column in stride(from: left, to: clip.maxX, by: side) {
          context.draw(grain, in: CGRect(x: column, y: row, width: side, height: side))
        }
      }
    }
    // Two drier channels run lengthwise through the felt. Vary their width
    // and spacing along the stroke, in the same coordinates used for export.
    context.setAlpha(0.105)
    for channel: CGFloat in [-0.39, 0.22] {
      var farEdge: [CGPoint] = []
      context.beginPath()
      for sample in samples {
        let travel = sample.position / radius
        let offset = channel + 0.09 * sin(travel * 0.62 + channel * 9) + 0.04 * sin(travel * 1.8)
        let width = 0.068 + 0.065 * sin(travel * 0.83 + channel * 5)
        let near = sample.point.offset(along: sample.slant, by: radius * (offset - width))
        if farEdge.isEmpty { context.move(to: near) } else { context.addLine(to: near) }
        farEdge.append(sample.point.offset(along: sample.slant, by: radius * (offset + width)))
      }
      for point in farEdge.reversed() {
        context.addLine(to: point)
      }
      context.closePath()
      context.fillPath()
    }
  }

  /// A fixed tile keeps the grain still as the view resizes or new samples arrive.
  private static let grain: CGImage? = {
    let side = 64
    var pixels = Data(count: side * side * 4)
    var state: UInt32 = 87391
    for index in stride(from: 3, to: pixels.count, by: 4) {
      state = state &* 1_664_525 &+ 1_013_904_223
      pixels[index] = UInt8(state >> 24)
    }
    guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
    return CGImage(
      width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
    )
  }()

  func outline() -> CGPath {
    outline(of: samples[...])
  }

  fileprivate mutating func add(_ sample: Sample) {
    samples.append(sample)
    bounds = bounds.union(CGRect(origin: sample.point, size: .zero))
    let end = samples.count - 1
    guard end.isMultiple(of: Self.batchSize) else { return }
    let shape = outline(of: samples[(end - Self.batchSize) ... end])
    // Merging the sealed footprints avoids stroking their internal edges on every frame.
    completedOutlines.append(Path(brush.tool == .highlighter ? shape.normalized() : shape))
  }

  private func outline(of samples: ArraySlice<Sample>) -> CGPath {
    let path = CGMutablePath()
    guard var previous = samples.first else { return path }
    if brush.tool == .highlighter {
      var nib = previous.nib
      path.addLines(between: nib)
      path.closeSubpath()
      for sample in samples.dropFirst() {
        let next = sample.nib
        path.addLines(between: sweptNib(nib + next))
        path.closeSubpath()
        nib = next
      }
    } else {
      func dot(_ sample: Sample) {
        path.addEllipse(in: CGRect(origin: sample.point, size: .zero).insetBy(dx: -sample.radius, dy: -sample.radius))
      }
      dot(previous)
      for sample in samples.dropFirst() {
        let normal = CGVector(dx: -sample.direction.dy, dy: sample.direction.dx)
        path.move(to: previous.point.offset(along: normal, by: -previous.radius))
        path.addLine(to: sample.point.offset(along: normal, by: -sample.radius))
        path.addLine(to: sample.point.offset(along: normal, by: sample.radius))
        path.addLine(to: previous.point.offset(along: normal, by: previous.radius))
        path.closeSubpath()
        dot(sample)
        previous = sample
      }
    }
    return path
  }

  /// The convex hull connects successive chisel footprints, including the corners
  /// as the nib rotates. Extending a stroke only adds ink.
  fileprivate func sweptNib(_ corners: [CGPoint]) -> [CGPoint] {
    let sorted = corners.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    var hull: [CGPoint] = []
    func add(_ point: CGPoint, limit: Int) {
      while hull.count >= limit {
        let first = hull[hull.count - 2], second = hull[hull.count - 1]
        let cross = (second.x - first.x) * (point.y - first.y) - (second.y - first.y) * (point.x - first.x)
        if cross > 0 { break }
        hull.removeLast()
      }
      hull.append(point)
    }
    for point in sorted {
      add(point, limit: 2)
    }
    let limit = hull.count + 1
    for point in sorted.dropLast().reversed() {
      add(point, limit: limit)
    }
    return hull
  }
}

private extension CGPoint {
  func offset(along direction: CGVector, by distance: CGFloat) -> CGPoint {
    CGPoint(x: x + direction.dx * distance, y: y + direction.dy * distance)
  }

  func toward(_ point: CGPoint, by fraction: CGFloat) -> CGPoint {
    CGPoint(x: x + (point.x - x) * fraction, y: y + (point.y - y) * fraction)
  }
}

struct CaptureStrokeBuilder {
  private(set) var stroke: CaptureStroke
  private let shortEdge: CGFloat
  private var lastTime: TimeInterval
  private var lastInput: CGPoint
  private var filteredInput: CGPoint
  private var speed: CGFloat = 0
  private var previousDirection: CGVector?
  private var previousDistance: CGFloat = 0
  private var endTangent: CGVector?
  private var highlighterPass = HighlighterPass()

  init(brush: CaptureBrush, imageSize: CGSize, point: CGPoint, timestamp: TimeInterval) {
    shortEdge = min(imageSize.width, imageSize.height)
    lastTime = timestamp
    lastInput = point
    filteredInput = point
    let start = CaptureStroke.Sample(
      point: point, radius: brush.radius(shortEdge: shortEdge, speed: 0), direction: CGVector(dx: 1, dy: 0)
    )
    stroke = CaptureStroke(
      brush: brush, imageSize: imageSize,
      samples: [start], bounds: CGRect(origin: point, size: .zero)
    )
  }

  var visibleStroke: CaptureStroke? {
    stroke.brush.tool == .pen || stroke.samples.count > 1 ? stroke : nil
  }

  @discardableResult
  mutating func append(_ point: CGPoint, timestamp: TimeInterval) -> CGRect? {
    let step = hypot(point.x - lastInput.x, point.y - lastInput.y) / shortEdge
    guard step > 0, let last = stroke.samples.last else { return nil }
    let count = stroke.samples.count
    let elapsed = timestamp - lastTime
    let instantaneous = step / max(elapsed, 1.0 / 240)
    speed = max(instantaneous, speed * exp(-max(0, elapsed) / 0.035))
    lastInput = point
    lastTime = max(timestamp, lastTime)
    // Filter in units of distance so event frequency doesn't determine the
    // shape of a quick stroke. Two passes suppress alternating pointer noise.
    let smoothing = min(1, max(0, (speed - 0.25) / 0.65))
    let weight = smoothing > 0 ? 1 - exp(-step / (0.023 * smoothing)) : 1
    filteredInput = filteredInput.toward(point, by: weight)
    let tip = last.point.toward(filteredInput, by: weight)
    extend(to: tip, smoothing: smoothing)
    var changed = CGRect(origin: last.point, size: .zero)
    for added in stroke.samples.dropFirst(count) {
      changed = changed.union(CGRect(origin: added.point, size: .zero))
    }
    // Include the nib at a recently detected pivot and the pen's soft shadow.
    let margin = max(last.radius * 2.5, shortEdge * 0.025)
    return changed.insetBy(dx: -margin, dy: -margin)
  }

  mutating func finish(at point: CGPoint, timestamp: TimeInterval) {
    append(point, timestamp: timestamp)
    extend(to: point, smoothing: 1)
  }

  private mutating func extend(to point: CGPoint, smoothing: CGFloat) {
    guard let start = stroke.samples.last else { return }
    let dx = point.x - start.point.x, dy = point.y - start.point.y
    let distance = hypot(dx, dy)
    guard distance > 0 else { return }
    let target = stroke.brush.radius(shortEdge: shortEdge, speed: speed)
    let radius = target + (start.radius - target) * exp(-distance / (shortEdge * 0.045))

    let direction = CGVector(dx: dx / distance, dy: dy / distance)
    let previous = previousDirection ?? direction
    let cosine = previous.dx * direction.dx + previous.dy * direction.dy
    let sine = previous.dx * direction.dy - previous.dy * direction.dx
    // Estimate the curvature from the last two chords. The outgoing tangent
    // becomes the next segment's incoming tangent, so no existing ink moves.
    let turn = cosine > 0 ? atan2(sine, cosine) * distance / (previousDistance + distance) * smoothing : 0
    let angle = atan2(dy, dx) + min(0.7, max(-0.7, turn))
    let outgoing = CGVector(dx: cos(angle), dy: sin(angle))
    let incoming = endTangent ?? direction
    let alignment = incoming.dx * direction.dx + incoming.dy * direction.dy
    let textureSteps = stroke.brush.tool == .highlighter ? min(96, Int(ceil(distance / (radius * 0.48)))) : 1
    if alignment > 0 && smoothing > 0 || textureSteps > 1 {
      let reach = alignment > 0 ? distance * smoothing / 3 : 0
      let first = start.point.offset(along: incoming, by: reach)
      let second = point.offset(along: outgoing, by: -reach)
      let bend = max(abs(incoming.dx * direction.dy - incoming.dy * direction.dx), abs(sin(turn))) * reach
      let steps = max(textureSteps, min(48, Int(ceil(sqrt(bend / (shortEdge * 0.0002))))))
      for step in 1 ..< steps {
        let fraction = CGFloat(step) / CGFloat(steps)
        let head = start.point.toward(first, by: fraction)
        let middle = first.toward(second, by: fraction)
        let tail = second.toward(point, by: fraction)
        let left = head.toward(middle, by: fraction), right = middle.toward(tail, by: fraction)
        deposit(left.toward(right, by: fraction), radius: start.radius + fraction * (radius - start.radius))
      }
    }
    deposit(point, radius: radius)
    previousDirection = direction
    previousDistance = distance
    endTangent = outgoing
  }

  private mutating func deposit(_ point: CGPoint, radius: CGFloat) {
    guard let last = stroke.samples.last else { return }
    let dx = point.x - last.point.x, dy = point.y - last.point.y
    let distance = hypot(dx, dy)
    guard distance > 0 else { return }
    var direction = CGVector(dx: dx / distance, dy: dy / distance)
    if stroke.samples.count == 1 {
      stroke.samples[0].direction = direction
    } else if stroke.brush.tool == .highlighter {
      let old = last.direction
      // A chisel has the same footprint after half a turn. Take the shorter rotation.
      let sign: CGFloat = old.dx * direction.dx + old.dy * direction.dy < 0 ? -1 : 1
      let weight = exp(-distance / (radius * 0.65))
      let tx = old.dx * weight + direction.dx * sign * (1 - weight)
      let ty = old.dy * weight + direction.dy * sign * (1 - weight)
      let length = hypot(tx, ty)
      direction = CGVector(dx: tx / length, dy: ty / length)
    }
    let sample = CaptureStroke.Sample(point: point, radius: radius, direction: direction, position: last.position + distance)
    if stroke.brush.tool == .highlighter {
      let previous = stroke.samples[stroke.samples.count - 1]
      if let turn = pivot(before: sample) {
        highlighterPass.turn(at: stroke.samples[turn].position)
        stroke.pivots.append(turn)
      }
      let corners = stroke.sweptNib(previous.nib + sample.nib)
      let position = (previous.position + sample.position) / 2
      let turn = stroke.pivots.last.map { stroke.samples[$0].position } ?? 0
      let cutoff = max(position - radius * 1.5, turn)
      highlighterPass.add(corners, at: position, comparingBefore: cutoff, to: &stroke)
    }
    stroke.add(sample)
  }

  /// Find the sharpest bend within a nib radius. Looking on both sides of
  /// the tip lets a reversal span several events and still land on its apex.
  private func pivot(before next: CaptureStroke.Sample) -> Int? {
    let samples = stroke.samples
    let last = samples.count - 1
    let radius = next.radius
    let minimum = stroke.pivots.last.map { samples[$0].position + radius } ?? 0
    let limit = max(samples[last].position - radius, minimum)
    var behind = last
    var sharpestCosine: CGFloat = 0.05
    var pivot: Int?
    for index in stride(from: last, through: 1, by: -1) {
      let tip = samples[index]
      if tip.position < limit { break }
      while behind > 0, tip.position - samples[behind].position < radius * 0.65 {
        behind -= 1
      }
      let dx = tip.point.x - samples[behind].point.x, dy = tip.point.y - samples[behind].point.y
      let tx = next.point.x - tip.point.x, ty = next.point.y - tip.point.y
      let incoming = hypot(dx, dy), outgoing = hypot(tx, ty)
      guard min(incoming, outgoing) > radius * 0.18 else { continue }
      let cosine = (dx * tx + dy * ty) / (incoming * outgoing)
      if cosine < sharpestCosine {
        pivot = index
        sharpestCosine = cosine
      }
    }
    return pivot
  }
}

/// Compare the new footprint with earlier ink. Distance along the path distinguishes
/// a return pass from the small overlaps between adjacent footprints on a curve.
private struct HighlighterPass {
  private struct Footprint {
    let path: CGPath
    let bounds: CGRect
    let position: CGFloat
  }

  private struct Block {
    var bounds = CGRect.null
    var footprints: [Footprint] = []
  }

  private var blocks = [Block()]
  private var lastTurn: CGFloat = 0
  private var incomingArm: Range<CGFloat>?

  mutating func turn(at position: CGFloat) {
    incomingArm = lastTurn ..< position
    lastTurn = position
  }

  mutating func add(_ corners: [CGPoint], at position: CGFloat, comparingBefore cutoff: CGFloat, to stroke: inout CaptureStroke) {
    let path = CGMutablePath()
    path.addLines(between: corners)
    path.closeSubpath()
    let bounds = path.boundingBox
    let prior = CGMutablePath()
    let arm = CGMutablePath()
    for block in blocks where block.bounds.intersects(bounds) {
      for footprint in block.footprints where footprint.position < cutoff && footprint.bounds.intersects(bounds) {
        if incomingArm?.contains(footprint.position) == true {
          arm.addPath(footprint.path)
        } else {
          prior.addPath(footprint.path)
        }
      }
    }
    if blocks[blocks.count - 1].footprints.count == 32 {
      blocks.append(Block())
    }
    let index = blocks.count - 1
    blocks[index].bounds = blocks[index].bounds.union(bounds)
    blocks[index].footprints.append(Footprint(path: path, bounds: bounds, position: position))
    // The two arms touching at a turn share a light wash until they separate.
    // Once the nib leaves that arm, crossing it again lays down a fresh coat.
    if !arm.isEmpty, case let fold = path.intersection(arm), !fold.isEmpty {
      stroke.folds.append(Path(fold))
    } else {
      incomingArm = nil
    }
    if !prior.isEmpty {
      let intersection = path.intersection(prior)
      if !intersection.isEmpty { stroke.crossings.append(Path(intersection)) }
    }
  }
}
