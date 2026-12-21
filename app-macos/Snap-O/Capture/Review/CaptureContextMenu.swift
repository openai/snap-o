import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension CaptureReviewState {
  func copyToClipboard() {
    CaptureMediaActions(review: self)?.perform(.copy)
  }
}

extension CaptureMediaActions {
  func perform(_ command: CaptureMediaCommand) {
    switch command {
    case .copy:
      Task.immediate {
        await copy { content in
          let pasteboard = NSPasteboard.general
          pasteboard.clearContents()
          return pasteboard.writeObjects([content])
        }
      }
    case .saveAs:
      let panel = NSSavePanel()
      panel.title = "Save As"
      panel.canCreateDirectories = true
      panel.allowedContentTypes = [kind == .image ? .png : .mpeg4Movie]
      panel.nameFieldStringValue = filename
      panel.directoryURL = SaveLocation.defaultDirectory(for: kind)
      guard panel.runModal() == .OK, let destination = panel.url else { return }
      Task.immediate {
        if await save(to: destination) {
          SaveLocation.setLastDirectoryURL(destination.deletingLastPathComponent(), for: kind)
        }
      }
    case .showInFinder:
      Task.immediate {
        await showInFinder { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
      }
    }
  }
}

struct CaptureContextMenu: NSViewRepresentable {
  let actions: CaptureMediaActions?
  var rename: (() -> Void)?
  var canDelete = false
  var delete: (() -> Void)?

  func makeNSView(context: Context) -> MenuView {
    MenuView()
  }

  func updateNSView(_ view: MenuView, context: Context) {
    view.actions = actions
    view.rename = rename
    view.canDelete = canDelete
    view.delete = delete
  }

  class MenuView: NSView {
    var actions: CaptureMediaActions?
    var rename: (() -> Void)?
    var canDelete = false
    var delete: (() -> Void)?

    /// Leave ordinary clicks and drags to the editor, player, or History grid underneath.
    override func hitTest(_ point: NSPoint) -> NSView? {
      guard let event = NSApp.currentEvent, shouldOpenMenu(for: event) else { return nil }
      return super.hitTest(point)
    }

    func shouldOpenMenu(for event: NSEvent) -> Bool {
      guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
            let window, event.window === window, window.attachedSheet == nil,
            !isHiddenOrHasHiddenAncestor else { return false }
      let point = convert(event.locationInWindow, from: nil)
      return bounds.contains(point) && visibleRect.contains(point)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
      shouldOpenMenu(for: event) ? makeMenu() : nil
    }

    func makeMenu() -> NSMenu {
      let menu = NSMenu()
      menu.autoenablesItems = false
      if let actions {
        for command in CaptureMediaCommand.allCases {
          let item = command.makeMenuItem()
          if command == .copy { item.isEnabled = actions.canCopy }
          item.action = #selector(performCommand)
          item.target = self
          menu.addItem(item)
        }
      }
      if rename != nil {
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Rename", action: #selector(requestRename), keyEquivalent: "").target = self
      }
      if delete != nil {
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        let item = menu.addItem(withTitle: "Delete…", action: #selector(requestDeletion), keyEquivalent: "")
        item.target = self
        item.isEnabled = canDelete
      }
      return menu
    }

    @objc
    private func performCommand(_ item: NSMenuItem) {
      guard let command = item.representedObject as? CaptureMediaCommand else { return }
      actions?.perform(command)
    }

    @objc
    private func requestRename() {
      rename?()
    }

    @objc
    private func requestDeletion() {
      guard canDelete else { return }
      delete?()
    }
  }
}
