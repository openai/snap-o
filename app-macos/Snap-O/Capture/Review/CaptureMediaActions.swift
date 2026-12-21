import AppKit
import SwiftUI

enum CaptureMediaCommand: String, CaseIterable {
  case copy = "Copy"
  case saveAs = "Save As…"
  case showInFinder = "Show in Finder"

  var key: KeyEquivalent {
    switch self {
    case .copy: "c"
    case .saveAs: "s"
    case .showInFinder: "r"
    }
  }

  @MainActor
  func makeMenuItem() -> NSMenuItem {
    let item = NSMenuItem(title: rawValue, action: nil, keyEquivalent: String(key.character))
    item.keyEquivalentModifierMask = .command
    item.representedObject = self
    return item
  }
}

/// Binds menu commands to the capture that was clicked, even when another item is selected.
@MainActor
struct CaptureMediaActions {
  private enum Source {
    case review(CaptureReviewState)
    case history(URL, FileStore, showError: (String) -> Void)
  }

  private let source: Source
  let kind: MediaSaveKind
  private let capturedAt: Date
  private let name: String?

  var filename: String {
    FileStore.exportFilename(capturedAt: capturedAt, kind: kind, name: name)
  }

  var canCopy: Bool {
    if case .review(let review) = source { return review.canCopy }
    return true
  }

  init?(review: CaptureReviewState, name: String? = nil) {
    guard review.canExport, let media = review.currentCapture?.media, let kind = media.saveKind else { return nil }
    source = .review(review)
    self.kind = kind
    capturedAt = media.capturedAt
    self.name = name
  }

  init?(
    entry: CaptureHistoryEntry, item: CaptureHistoryEntry.Item, root: URL, fileStore: FileStore,
    showError: @escaping (String) -> Void
  ) {
    guard item.isAvailable else { return nil }
    source = .history(entry.fileURL(for: item, in: root), fileStore, showError: showError)
    kind = entry.kind == .image ? .image : .video
    capturedAt = entry.capturedAt
    name = entry.name
  }

  func copy(write: (any NSPasteboardWriting) -> Bool) async {
    switch source {
    case .review(let review):
      await review.copy(write: write)
    case .history(let url, let fileStore, let showError):
      do {
        let copied: Bool
        switch kind {
        case .image:
          guard let image = NSImage(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
          copied = write(image)
        case .video:
          // A pasteboard file must outlive deletion of the History entry.
          let copy = try fileStore.makeDragCopy(of: url, capturedAt: capturedAt, kind: kind, name: name)
          copied = write(copy as NSURL)
          if !copied { fileStore.discardTemporaryFile(at: copy) }
        }
        if !copied { showError("Could not copy the capture.") }
      } catch {
        showError(error.localizedDescription)
      }
    }
  }

  func showInFinder(reveal: (URL) -> Void) async {
    switch source {
    case .review(let review):
      await review.showInFinder(reveal: reveal)
    case .history(let url, _, let showError):
      guard FileManager.default.fileExists(atPath: url.path) else {
        showError("The original file is unavailable.")
        return
      }
      reveal(url)
    }
  }

  func save(to destination: URL) async -> Bool {
    do {
      switch source {
      case .review(let review):
        try await review.export(to: destination)
      case .history(let url, let fileStore, _):
        try fileStore.saveFile(at: url, to: destination)
      }
      return true
    } catch {
      // Review reports export failures through its own alert.
      if case .history(_, _, let showError) = source { showError(error.localizedDescription) }
      return false
    }
  }
}
