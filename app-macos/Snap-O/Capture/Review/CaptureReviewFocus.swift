import AppKit
import SwiftUI
import WebKit

extension View {
  func captureReviewKeyboard(
    onToolKey: ((String, Bool) -> Bool)? = nil,
    onExit: @escaping () -> Void
  ) -> some View {
    background(CaptureReviewFocus(onToolKey: onToolKey, onExit: onExit))
      .onKeyPress(.escape) {
        onExit()
        return .handled
      }
  }
}

struct CaptureReviewFocus: NSViewRepresentable {
  let onToolKey: ((String, Bool) -> Bool)?
  let onExit: () -> Void

  func makeNSView(context: Context) -> FocusView {
    FocusView()
  }

  func updateNSView(_ view: FocusView, context: Context) {
    view.onToolKey = onToolKey
    view.onExit = onExit
  }

  static func dismantleNSView(_ view: FocusView, coordinator: ()) {
    view.onToolKey = nil
  }

  final class FocusView: NSView {
    var onToolKey: ((String, Bool) -> Bool)? {
      didSet { updateMonitor() }
    }

    private var monitor: Any?
    var onExit: (() -> Void)?

    override var acceptsFirstResponder: Bool {
      true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      updateMonitor()
      guard let window else { return }
      // Each new review needs a responder after SwiftUI attaches its view hierarchy.
      DispatchQueue.main.async { [weak self, weak window] in
        guard let self, let window, self.window === window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(self)
      }
    }

    /// A click on the image or toolbar can move first responder away from this view.
    private func updateMonitor() {
      if onToolKey == nil || window == nil {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
      } else if monitor == nil {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
          self?.handleToolKey(event) == true ? nil : event
        }
      }
    }

    private func handleToolKey(_ event: NSEvent) -> Bool {
      guard let window, event.window === window, window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor,
            !event.isARepeat, event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
            let key = event.charactersIgnoringModifiers else { return false }
      var responder = window.firstResponder
      while let current = responder {
        if current is NSText || current is NSTextField || current is WKWebView { return false }
        if current === window { break }
        responder = current.nextResponder
      }
      return onToolKey?(key, event.modifierFlags.contains(.shift)) == true
    }

    override func keyDown(with event: NSEvent) {
      guard event.keyCode == 53 else {
        super.keyDown(with: event)
        return
      }
      onExit?()
    }
  }
}
