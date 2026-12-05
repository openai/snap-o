import CoreGraphics
import Metal

/// Shades the textured ink against the same region of the composited screenshot.
enum CaptureHighlightShader {
  private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  private static let renderer = Renderer()
  /// Fraction of the pigment's brightness retained over pure black, before applying stroke coverage.
  private static let shadowStrength: Float = 0.48
  /// Softens the estimate near black, where small RGB differences can represent noise.
  private static let saturationOffset: Float = 0.12
  private static let chromaCoverage: Float = 0.65

  static func prepare() {
    Task.detached(priority: .userInitiated) { _ = renderer }
  }

  static func layer(_ stroke: CaptureStroke, over backdrop: CGImage, in region: CGRect) -> CGImage? {
    guard !region.isEmpty, let cropped = backdrop.cropping(to: region) else { return nil }
    func bitmap() -> CGContext? {
      CGContext(
        data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8, bytesPerRow: cropped.width * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    }
    guard let ink = bitmap(), let paper = bitmap(), let inkBytes = ink.data, let paperBytes = paper.data else { return nil }
    ink.translateBy(x: -region.minX, y: region.maxY)
    ink.scaleBy(x: 1, y: -1)
    stroke.draw(in: ink, frame: CGRect(origin: .zero, size: stroke.imageSize))
    paper.draw(cropped, in: CGRect(origin: .zero, size: region.size))

    withExtendedLifetime(paper) {
      if renderer?.shade(inkBytes, over: paperBytes, width: ink.width, height: ink.height) != true {
        shadeInSoftware(inkBytes, over: paperBytes, count: ink.bytesPerRow * ink.height)
      }
    }
    return ink.makeImage()
  }

  /// The same blend supports exports on machines without a usable Metal device.
  private static func shadeInSoftware(_ ink: UnsafeMutableRawPointer, over paper: UnsafeRawPointer, count: Int) {
    let color = ink.assumingMemoryBound(to: UInt8.self)
    let base = paper.assumingMemoryBound(to: UInt8.self)
    for pixel in stride(from: 0, to: count, by: 4) where color[pixel + 3] != 0 {
      let white = Float(255 - base[pixel + 3])
      let peak = (Float(max(base[pixel], base[pixel + 1], base[pixel + 2])) + white) / 255
      let alpha = Float(color[pixel + 3])
      var gap: Float = 0
      for channel in pixel ..< pixel + 3 {
        let desired = peak * Float(color[channel]) / alpha
        gap = max(gap, desired - (Float(base[channel]) + white) / 255)
      }
      let strength = min(1, shadowStrength + (1 - shadowStrength) * peak + gap / (peak + saturationOffset))
      let density = 1 + chromaCoverage * gap * (1 - alpha / 255)
      for channel in pixel ..< pixel + 3 {
        color[channel] = UInt8((Float(color[channel]) * density * strength).rounded())
      }
      color[pixel + 3] = UInt8((alpha * density).rounded())
    }
  }

  private struct Renderer {
    let queue: any MTLCommandQueue
    let pipeline: any MTLRenderPipelineState

    init?() {
      guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: Self.source, options: nil),
            let vertex = library.makeFunction(name: "triangle"), let fragment = library.makeFunction(name: "highlight")
      else { return nil }
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = vertex
      descriptor.fragmentFunction = fragment
      guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
      self.pipeline = pipeline
      self.queue = queue
    }

    func shade(_ ink: UnsafeMutableRawPointer, over paper: UnsafeRawPointer, width: Int, height: Int) -> Bool {
      let count = width * height * 4
      guard width <= 16384, height <= 16384, count <= queue.device.maxBufferLength,
            let layer = queue.device.makeBuffer(bytes: ink, length: count, options: .storageModeShared),
            let backdrop = queue.device.makeBuffer(bytes: paper, length: count, options: .storageModeShared),
            let command = queue.makeCommandBuffer() else { return false }

      // The fragment writes to the ink buffer directly. Each pixel is covered by one triangle.
      let pass = MTLRenderPassDescriptor()
      pass.defaultRasterSampleCount = 1
      pass.renderTargetWidth = width
      pass.renderTargetHeight = height
      guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
      encoder.setRenderPipelineState(pipeline)
      encoder.setFragmentBuffer(layer, offset: 0, index: 0)
      encoder.setFragmentBuffer(backdrop, offset: 0, index: 1)
      var stride = UInt32(width)
      encoder.setFragmentBytes(&stride, length: MemoryLayout<UInt32>.size, index: 2)
      encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      encoder.endEncoding()
      command.commit()
      command.waitUntilCompleted()
      guard command.status == .completed else { return false }
      ink.copyMemory(from: layer.contents(), byteCount: count)
      return true
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 triangle(uint index [[vertex_id]]) {
        const float2 corners[] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
        return float4(corners[index], 0, 1);
    }

    fragment void highlight(float4 position [[position]],
                            device uchar4 *ink [[buffer(0)]],
                            const device uchar4 *paper [[buffer(1)]],
                            constant uint &stride [[buffer(2)]]) {
        uint pixel = uint(position.y) * stride + uint(position.x);
        float4 base = float4(paper[pixel]) / 255.0;
        float3 backdrop = base.rgb + (1.0f - base.a);
        float peak = max(backdrop.r, max(backdrop.g, backdrop.b));
        float4 pigment = float4(ink[pixel]);
        // Compare at the same brightness. An earlier coat of the same hue needs little extra pigment.
        float3 difference = peak * pigment.rgb / max(pigment.a, 1.0f) - backdrop;
        float gap = max(0.0f, max(difference.r, max(difference.g, difference.b)));
        float strength = min(1.0f, mix(\(shadowStrength)f, 1.0f, peak) + gap / (peak + \(saturationOffset)f));
        float density = 1.0f + \(chromaCoverage)f * gap * (1.0f - pigment.a / 255.0f);
        ink[pixel] = uchar4(round(pigment * density * float4(float3(strength), 1.0f)));
    }
    """
  }
}
