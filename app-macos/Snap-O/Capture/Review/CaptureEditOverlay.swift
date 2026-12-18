import AppKit
import SwiftUI

struct CaptureEditOverlay: NSViewRepresentable {
  let review: CaptureReviewState
  let imageFrame: CGRect
  let brush: CaptureBrush?
  let isEnabled: Bool
  let allowsFileDrag: Bool

  func makeNSView(context: Context) -> EditView {
    EditView()
  }

  func updateNSView(_ view: EditView, context: Context) {
    view.imageFrame = imageFrame
    view.imageSize = review.currentCapture?.media.size ?? .zero
    view.crop = review.crop
    view.brush = brush
    view.backdrop = brush?.tool == .highlighter ? review.displayImage : nil
    view.isEnabled = isEnabled
    view.allowsFileDrag = allowsFileDrag
    view.beginEdit = review.beginEdit
    view.cropChanged = review.setCrop
    view.endEdit = review.endEdit
    view.makeDragItem = { try? review.makeDragItem(frame: $0) }
    view.needsDisplay = true
    view.window?.invalidateCursorRects(for: view)
  }

  static func dismantleNSView(_ view: EditView, coordinator: ()) {
    view.cancelGesture()
  }

  final class EditView: NSView, NSDraggingSource {
    private static let handleOutlineWidth: CGFloat = 4
    private static let cornerArmLength: CGFloat = 24
    private static let sideHalfLength: CGFloat = 12

    var imageFrame = CGRect.zero
    var imageSize = CGSize.zero
    var brush: CaptureBrush?
    var backdrop: CGImage?
    var crop = CaptureCropGeometry.fullImage {
      didSet { updateHandleOpacity() }
    }

    var isEnabled = true
    var allowsFileDrag = true
    var beginEdit: (() -> Void)?
    var cropChanged: ((CGRect) -> Void)?
    var endEdit: ((CaptureStroke?) -> Void)?
    var makeDragItem: ((CGRect) -> NSDraggingItem?)?
    private var strokeBuilder: CaptureStrokeBuilder?
    private var origin: CGPoint?
    private var initialCrop = CaptureCropGeometry.fullImage
    private var activeHandle: CaptureCropHandle?
    private let dragWindow = MediaDragWindow()
    private var isExporting = false
    private var escapeMonitor: Any?
    private var targetHandleOpacity: CGFloat = 0.45
    @objc dynamic var handleOpacity: CGFloat = 0.45 {
      didSet { needsDisplay = true }
    }

    override static func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
      if key == "handleOpacity" { return CABasicAnimation() }
      return super.defaultAnimation(forKey: key)
    }

    private func updateHandleOpacity() {
      let target: CGFloat = crop == CaptureCropGeometry.fullImage ? 0.45 : 1
      guard target != targetHandleOpacity else { return }
      targetHandleOpacity = target
      NSAnimationContext.runAnimationGroup { context in
        context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animator().handleOpacity = target
      }
    }

    override var isFlipped: Bool {
      true
    }

    private var cropFrame: CGRect {
      CaptureCropGeometry.frame(for: crop, in: imageFrame)
    }

    private func handlePoint(_ handle: CaptureCropHandle) -> CGPoint {
      let position = handle.position
      let offset = Self.handleOutlineWidth / 2
      let rect = cropFrame.insetBy(dx: -offset, dy: -offset)
      return CGPoint(x: rect.minX + position.x * rect.width, y: rect.minY + position.y * rect.height)
    }

    private func handle(at point: CGPoint) -> CaptureCropHandle? {
      CaptureCropHandle.allCases.first { handleRects($0).contains { $0.contains(point) } }
    }

    private func handleRects(_ handle: CaptureCropHandle) -> [CGRect] {
      let center = handlePoint(handle)
      let position = handle.position
      if position.x == 0.5 {
        return [
          CGRect(x: center.x - Self.sideHalfLength, y: center.y, width: Self.sideHalfLength * 2, height: 0)
            .insetBy(dx: -10, dy: -10)
        ]
      }
      if position.y == 0.5 {
        return [
          CGRect(x: center.x, y: center.y - Self.sideHalfLength, width: 0, height: Self.sideHalfLength * 2)
            .insetBy(dx: -10, dy: -10)
        ]
      }
      return [
        CGRect(
          x: center.x - (position.x == 1 ? Self.cornerArmLength : 0),
          y: center.y,
          width: Self.cornerArmLength,
          height: 0
        ),
        CGRect(
          x: center.x,
          y: center.y - (position.y == 1 ? Self.cornerArmLength : 0),
          width: 0,
          height: Self.cornerArmLength
        )
      ].map { $0.insetBy(dx: -10, dy: -10) }
    }

    override func resetCursorRects() {
      super.resetCursorRects()
      guard isEnabled else { return }
      if brush != nil {
        addCursorRect(cropFrame.intersection(bounds), cursor: .crosshair)
        return
      }
      for handle in CaptureCropHandle.allCases {
        for rect in handleRects(handle) {
          addCursorRect(rect.intersection(bounds), cursor: handle.resizeCursor)
        }
      }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
      guard isEnabled else { return nil }
      if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
        return nil
      }
      let local = convert(point, from: superview)
      if brush == nil, NSApp.currentEvent?.modifierFlags.contains(.command) != true, handle(at: local) != nil {
        return self
      }
      return cropFrame.contains(local) ? self : nil
    }

    private func imagePoint(_ point: CGPoint) -> CGPoint {
      CGPoint(
        x: (point.x - imageFrame.minX) / imageFrame.width * imageSize.width,
        y: (point.y - imageFrame.minY) / imageFrame.height * imageSize.height
      )
    }

    override func mouseDown(with event: NSEvent) {
      cancelGesture()
      guard isEnabled, imageFrame.width > 0, imageFrame.height > 0 else { return }
      let point = convert(event.locationInWindow, from: nil)
      let handle = brush == nil ? handle(at: point) : nil
      isExporting = event.modifierFlags.contains(.command)
        || (brush == nil && crop == CaptureCropGeometry.fullImage && handle == nil)
      guard cropFrame.contains(point) || (!isExporting && handle != nil) else { return }
      if let brush, !isExporting {
        guard imageSize.width > 0, imageSize.height > 0 else { return }
        strokeBuilder = CaptureStrokeBuilder(
          brush: brush, imageSize: imageSize, point: imagePoint(point), timestamp: event.timestamp
        )
        needsDisplay = true
      }
      origin = point
      initialCrop = crop
      activeHandle = handle
      if !isExporting {
        beginEdit?()
        monitorEscape()
      }
    }

    private func monitorEscape() {
      guard let window else { return }
      NotificationCenter.default.addObserver(
        self, selector: #selector(cancelGesture), name: NSWindow.didResignKeyNotification, object: window
      )
      escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, let window = self.window, event.window === window, event.keyCode == 53 else { return event }
        cancelGesture()
        return nil
      }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil { cancelGesture() }
    }

    @objc
    func cancelGesture() {
      guard origin != nil else { return }
      if !isExporting, crop != initialCrop {
        crop = initialCrop
        cropChanged?(crop)
      }
      strokeBuilder = nil
      finishGesture()
    }

    override func mouseDragged(with event: NSEvent) {
      guard let origin, imageFrame.width > 0, imageFrame.height > 0 else { return }
      let point = convert(event.locationInWindow, from: nil)
      if strokeBuilder != nil {
        if let changed = strokeBuilder?.append(imagePoint(point), timestamp: event.timestamp) {
          let scale = CGAffineTransform(scaleX: imageFrame.width / imageSize.width, y: imageFrame.height / imageSize.height)
          setNeedsDisplay(changed.applying(scale).offsetBy(dx: imageFrame.minX, dy: imageFrame.minY))
        }
        return
      }
      if isExporting {
        guard allowsFileDrag, hypot(point.x - origin.x, point.y - origin.y) >= 3 else { return }
        self.origin = nil
        guard let item = makeDragItem?(cropFrame) else {
          NSSound.beep()
          return
        }
        beginDraggingSession(with: [item], event: event, source: self)
        return
      }
      let delta = CGSize(
        width: (point.x - origin.x) / imageFrame.width,
        height: (point.y - origin.y) / imageFrame.height
      )
      if let activeHandle {
        activeHandle.resizeCursor.set()
        let minimum = CGSize(
          width: min(initialCrop.width, 24 / imageFrame.width),
          height: min(initialCrop.height, 24 / imageFrame.height)
        )
        crop = CaptureCropGeometry.resizing(initialCrop, handle: activeHandle, by: delta, minimum: minimum)
      } else {
        crop = CaptureCropGeometry.moving(initialCrop, by: delta)
      }
      cropChanged?(crop)
      needsDisplay = true
      window?.invalidateCursorRects(for: self)
    }

    override func mouseUp(with event: NSEvent) {
      if imageFrame.width > 0, imageFrame.height > 0 {
        let point = convert(event.locationInWindow, from: nil)
        strokeBuilder?.finish(at: imagePoint(point), timestamp: event.timestamp)
      }
      finishGesture()
    }

    private func finishGesture() {
      NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
      if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
      escapeMonitor = nil
      if origin != nil, !isExporting { endEdit?(strokeBuilder?.visibleStroke) }
      strokeBuilder = nil
      origin = nil
      activeHandle = nil
      isExporting = false
      needsDisplay = true
      window?.invalidateCursorRects(for: self)
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
      dragWindow.sendBehindApps(window)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
      .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
      true
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
      dragWindow.restore()
      finishGesture()
    }

    override func draw(_ dirtyRect: NSRect) {
      if let stroke = strokeBuilder?.visibleStroke, let context = NSGraphicsContext.current?.cgContext {
        stroke.draw(in: context, frame: imageFrame, backdrop: backdrop)
      }
      let shade = NSBezierPath(rect: imageFrame)
      shade.append(NSBezierPath(rect: cropFrame))
      shade.windingRule = .evenOdd
      let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let veil = isDark ? NSColor.black.withAlphaComponent(0.25) : NSColor.white.withAlphaComponent(0.75)
      veil.setFill()
      shade.fill()
      guard brush == nil else { return }
      for handle in CaptureCropHandle.allCases {
        let point = handlePoint(handle)
        let position = handle.position
        let path = NSBezierPath()
        path.lineCapStyle = .round
        if position.x == 0.5 {
          path.move(to: CGPoint(x: point.x - Self.sideHalfLength, y: point.y))
          path.line(to: CGPoint(x: point.x + Self.sideHalfLength, y: point.y))
        } else if position.y == 0.5 {
          path.move(to: CGPoint(x: point.x, y: point.y - Self.sideHalfLength))
          path.line(to: CGPoint(x: point.x, y: point.y + Self.sideHalfLength))
        } else {
          let horizontal: CGFloat = position.x == 0 ? 1 : -1
          let vertical: CGFloat = position.y == 0 ? 1 : -1
          let end = CGPoint(x: point.x + horizontal * Self.cornerArmLength, y: point.y)
          path.move(to: CGPoint(x: point.x, y: point.y + vertical * Self.cornerArmLength))
          path.appendArc(from: point, to: end, radius: 2)
          path.line(to: end)
        }
        NSColor.black.withAlphaComponent(0.6 * handleOpacity).setStroke()
        path.lineWidth = Self.handleOutlineWidth
        path.stroke()
        NSColor.white.withAlphaComponent(handleOpacity).setStroke()
        path.lineWidth = 2
        path.stroke()
      }
    }
  }
}

private extension CaptureCropHandle {
  var resizeCursor: NSCursor {
    let position: NSCursor.FrameResizePosition = switch self {
    case .topLeft: .topLeft
    case .top: .top
    case .topRight: .topRight
    case .right: .right
    case .bottomRight: .bottomRight
    case .bottom: .bottom
    case .bottomLeft: .bottomLeft
    case .left: .left
    }
    return .frameResize(position: position, directions: .all)
  }
}
