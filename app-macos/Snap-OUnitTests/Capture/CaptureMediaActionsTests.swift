import AppKit
import Testing

@MainActor
struct CaptureMediaActionsTests {
  @Test
  func contextCommandsHaveTheExpectedOrderAndShortcuts() {
    let commands = CaptureMediaCommand.allCases
    let items = commands.map { $0.makeMenuItem() }
    #expect(items.map(\.title) == ["Copy", "Save As…", "Show in Finder"])
    #expect(items.map(\.keyEquivalent) == ["c", "s", "r"])
    #expect(items.allSatisfy { $0.keyEquivalentModifierMask == .command })
    #expect(items.compactMap { $0.representedObject as? CaptureMediaCommand } == commands)
  }

  @Test(arguments: [CaptureHistoryEntry.Kind.image, .video])
  func historyRevealsTheClickedOriginalAndSavesAnIndependentCopy(kind: CaptureHistoryEntry.Kind) async throws {
    let fixture = try Fixture(kind)
    defer { fixture.cleanup() }
    let actions = try #require(fixture.actions)
    var revealed: URL?
    await actions.showInFinder { revealed = $0 }
    #expect(revealed == fixture.url)

    #expect(actions.filename == "Example.\(kind.fileExtension)")
    let saved = fixture.root.appendingPathComponent(actions.filename)
    #expect(await actions.save(to: saved))
    let original = try Data(contentsOf: fixture.url)
    try FileManager.default.removeItem(at: fixture.url)
    #expect(try Data(contentsOf: saved) == original)
    #expect(fixture.error == nil)
  }

  @Test
  func historyCopiesScreenshotPixels() async throws {
    let fixture = try Fixture(.image)
    defer { fixture.cleanup() }
    let actions = try #require(fixture.actions)
    var copied: NSImage?
    await actions.copy {
      copied = $0 as? NSImage
      return copied != nil
    }
    #expect(copied?.size == CGSize(width: 24, height: 12))
    #expect(fixture.error == nil)
  }

  @Test(arguments: [true, false])
  func keepsTemporaryRecordingOnlyIfCopySucceeds(accepted: Bool) async throws {
    let fixture = try Fixture(.video)
    defer { fixture.cleanup() }
    let actions = try #require(fixture.actions)
    var copied: URL?
    await actions.copy {
      copied = $0 as? URL
      return accepted
    }
    let url = try #require(copied)
    #expect(url.lastPathComponent == "Example.mp4")
    try FileManager.default.removeItem(at: fixture.url)
    if accepted {
      #expect(try Data(contentsOf: url) == Data("recording".utf8))
      #expect(fixture.error == nil)
    } else {
      #expect(!FileManager.default.fileExists(atPath: url.path))
      #expect(fixture.error != nil)
    }
  }

  @Test
  func missingHistoryFileReportsAnErrorWithoutRevealingAnything() async throws {
    let fixture = try Fixture(.video)
    defer { fixture.cleanup() }
    let actions = try #require(fixture.actions)
    try FileManager.default.removeItem(at: fixture.url)
    await actions.showInFinder { _ in Issue.record("Revealed an unavailable file") }
    #expect(fixture.error != nil)
  }

  @Test
  func failedHistoryItemsHaveNoMediaActions() throws {
    let fixture = try Fixture(.image)
    defer { fixture.cleanup() }
    fixture.item.failure = "Unavailable"
    #expect(fixture.actions == nil)
  }

  @MainActor
  private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: FileStore
    let entry: CaptureHistoryEntry
    var item: CaptureHistoryEntry.Item
    let url: URL
    var error: String?

    var actions: CaptureMediaActions? {
      CaptureMediaActions(entry: entry, item: item, root: root, fileStore: store) { self.error = $0 }
    }

    init(_ kind: CaptureHistoryEntry.Kind) throws {
      store = FileStore(baseDir: root.appendingPathComponent("Drafts"))
      let front = CaptureHistoryEntry.Item(id: UUID(), deviceID: "one", deviceName: "First", captureID: UUID())
      item = CaptureHistoryEntry.Item(id: UUID(), deviceID: "two", deviceName: "Second", captureID: UUID())
      entry = CaptureHistoryEntry(
        id: UUID(), kind: kind, capturedAt: .now, completedAt: .now, items: [front, item], name: "Example"
      )
      url = entry.fileURL(for: item, in: root)
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      switch kind {
      case .image:
        let bitmap = try #require(NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 12, bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
      case .video:
        try Data("recording".utf8).write(to: url)
      }
    }

    func cleanup() {
      try? FileManager.default.removeItem(at: root)
    }
  }
}
