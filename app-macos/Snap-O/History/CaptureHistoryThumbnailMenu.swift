import AppKit
import SwiftUI

struct CaptureHistoryThumbnailMenu: NSViewRepresentable {
  let actions: CaptureMediaActions?
  let canDelete: Bool
  let delete: () -> Void

  func makeNSView(context: Context) -> ThumbnailMenuView {
    ThumbnailMenuView()
  }

  func updateNSView(_ nsView: ThumbnailMenuView, context: Context) {
    nsView.actions = actions
    nsView.canDelete = canDelete
    nsView.delete = delete
  }

  static func dismantleNSView(_ nsView: ThumbnailMenuView, coordinator: ()) {
    nsView.stopMonitoring()
  }

  @MainActor
  final class ThumbnailMenuView: CaptureContextMenu.MenuView {
    private var eventMonitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stopMonitoring()
      guard window != nil else { return }
      // Intercept before NSToolbar substitutes its display-mode context menu.
      eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
        guard let self, shouldOpenMenu(for: event) else { return event }
        NSMenu.popUpContextMenu(makeMenu(), with: event, for: self)
        return nil
      }
    }

    func stopMonitoring() {
      if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
      eventMonitor = nil
    }
  }
}
