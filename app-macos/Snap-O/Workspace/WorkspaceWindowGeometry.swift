import CoreGraphics

extension WorkspaceLayout {
  static let minimumCaptureEdge: CGFloat = 240
  private static let compactCaptureWidth: CGFloat = 160
  static let minimumToolSize = CGSize(width: 720, height: 480)
  static let dividerWidth: CGFloat = 1

  func fittedContentSize(in availableSize: CGSize, captureAspectRatio: CGFloat) -> CGSize {
    guard self == .capture else { return availableSize }
    let aspect = max(captureAspectRatio, 0.0001)
    let width = min(availableSize.width, availableSize.height * aspect)
    return CGSize(width: width, height: width / aspect)
  }

  static func minimumCapturePaneWidth(aspectRatio: CGFloat?) -> CGFloat {
    max(minimumPreferredCaptureWidth, capture.minimumContentSize(captureAspectRatio: aspectRatio).width)
  }

  static func constrainedCapturePaneWidth(_ preferredWidth: CGFloat, totalWidth: CGFloat, aspectRatio: CGFloat?) -> CGFloat {
    let minimumCaptureWidth = minimumCapturePaneWidth(aspectRatio: aspectRatio)
    let availableWidth = max(totalWidth - dividerWidth, 0)
    let maximumCaptureWidth = availableWidth - minimumToolSize.width
    guard maximumCaptureWidth >= minimumCaptureWidth else {
      // Keep the compact review toolbar visible without reserving more than half the tile for it.
      let proportionalWidth = availableWidth * minimumCaptureWidth / (minimumCaptureWidth + minimumToolSize.width)
      return max(proportionalWidth, min(compactCaptureWidth, availableWidth / 2))
    }
    return min(max(preferredWidth, minimumCaptureWidth), maximumCaptureWidth)
  }

  func minimumContentSize(captureAspectRatio: CGFloat?) -> CGSize {
    switch self {
    case .capture:
      guard let aspect = captureAspectRatio, aspect > 0 else {
        return CGSize(width: Self.minimumCaptureEdge, height: Self.minimumCaptureEdge)
      }
      return CGSize(width: Self.minimumCaptureEdge * max(aspect, 1), height: Self.minimumCaptureEdge * max(1 / aspect, 1))
    case .tool:
      return Self.minimumToolSize
    case .both:
      let captureWidth = Self.minimumCapturePaneWidth(aspectRatio: captureAspectRatio)
      let captureHeight = Self.capture.minimumContentSize(captureAspectRatio: captureAspectRatio).height
      return CGSize(
        width: captureWidth + Self.dividerWidth + Self.minimumToolSize.width,
        height: max(Self.minimumToolSize.height, captureHeight)
      )
    }
  }

  static func constrainedWindowFrame(_ frame: CGRect, to desktop: CGRect?, minimumSize: CGSize = .zero) -> CGRect {
    let width = min(max(frame.width, minimumSize.width), desktop?.width ?? .infinity)
    let height = min(max(frame.height, minimumSize.height), desktop?.height ?? .infinity)
    guard let desktop else { return CGRect(origin: frame.origin, size: CGSize(width: width, height: height)) }
    let x = min(max(frame.minX, desktop.minX), desktop.maxX - width)
    let y = min(max(frame.minY, desktop.minY), desktop.maxY - height)
    return CGRect(x: x, y: y, width: width, height: height)
  }
}

struct CaptureWindowResize {
  private enum Axis {
    case horizontal, vertical
  }

  private var axis: Axis?

  mutating func frameSize(
    from liveSize: CGSize?, to proposed: CGSize, aspectRatio: CGFloat, chromeHeight: CGFloat, desktop: CGSize?
  ) -> CGSize {
    // AppKit can propose a desktop tile before live resize begins. Only drags should track an axis.
    let size = liveSize.map {
      dragSize(from: $0, to: proposed, aspectRatio: aspectRatio, chromeHeight: chromeHeight, desktop: desktop)
    } ?? proposed
    let minimum = WorkspaceLayout.capture.minimumContentSize(captureAspectRatio: aspectRatio)
    return CGSize(
      width: max(size.width, min(minimum.width, desktop?.width ?? .infinity)),
      height: max(size.height, min(minimum.height + chromeHeight, desktop?.height ?? .infinity))
    )
  }

  private mutating func dragSize(
    from current: CGSize, to proposed: CGSize, aspectRatio: CGFloat, chromeHeight: CGFloat, desktop: CGSize?
  ) -> CGSize {
    // Keep the same axis when a corner drag briefly changes only one dimension.
    if axis == nil {
      guard current != proposed else { return proposed }
      axis = proposed.width == current.width ? .vertical : .horizontal
    }

    let aspect = max(aspectRatio, 0.0001)
    if axis == .vertical {
      // A filled window can be wider than the preview even at its maximum height.
      if let desktop, current.width > ((desktop.height - chromeHeight) * aspect).rounded(.up) { return proposed }
      let width = (max(proposed.height - chromeHeight, 0) * aspect).rounded()
      return CGSize(width: min(width, desktop?.width ?? .infinity), height: proposed.height)
    }
    let height = (chromeHeight + proposed.width / aspect).rounded()
    if let desktop, height > desktop.height { return proposed }
    return CGSize(width: proposed.width, height: height)
  }
}

enum WorkspaceWindowEdge {
  case left
  case right
  case top
  case bottom

  init?(at point: CGPoint, in windowSize: CGSize) {
    let edgeWidth: CGFloat = 4
    let cornerInset: CGFloat = 24
    let alongSide = point.y >= cornerInset && point.y <= windowSize.height - cornerInset
    let alongTopOrBottom = point.x >= cornerInset && point.x <= windowSize.width - cornerInset
    if alongSide, abs(point.x) <= edgeWidth {
      self = .left
    } else if alongSide, abs(point.x - windowSize.width) <= edgeWidth {
      self = .right
    } else if alongTopOrBottom, abs(point.y - windowSize.height) <= edgeWidth {
      self = .top
    } else if alongTopOrBottom, abs(point.y) <= edgeWidth {
      self = .bottom
    } else {
      return nil
    }
  }

  var resizeAnchor: WorkspaceWindowAnchor {
    switch self {
    case .left: .topRight
    case .right: .topLeft
    case .top: .bottom
    case .bottom: .top
    }
  }
}

enum WorkspaceWindowAnchor {
  case topLeft, topRight, top, bottom

  func frame(with size: CGSize, relativeTo source: CGRect) -> CGRect {
    let x: CGFloat = switch self {
    case .topLeft: source.minX
    case .topRight: source.maxX - size.width
    case .top, .bottom: source.midX - size.width / 2
    }
    let y = self == .bottom ? source.minY : source.maxY - size.height
    return CGRect(origin: CGPoint(x: x, y: y), size: size)
  }
}
