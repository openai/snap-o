import AppKit
import Clocks
import Dependencies
import DependenciesTestSupport
import Observation
import Testing

@MainActor
@Suite(.dependency(\.continuousClock, TestClock()))
struct CaptureReviewOwnershipTests {
  @Test
  func deviceShortcutsDuringReviewUseTheCapturedDevice() {
    let first = connectedDevice("A")
    let second = connectedDevice("B")
    let captured = connectedDevice("C")
    let devices = [first, second, captured]
    let selection = CaptureDeviceSelection(capturedDevice: captured, previewID: first.id)
    #expect(selection.next(in: devices) == first)
    #expect(selection.previous(in: devices) == second)
    #expect(!selection.hasAlternative(in: [captured]))

    #expect(selection.hasAlternative(in: [first]))
    #expect(selection.next(in: [first, second]) == first)
    #expect(selection.previous(in: [first, second]) == second)
  }

  @Test(arguments: [false, true])
  func disconnectedDestinationKeepsReviewAfterConfirmation(reconnected: Bool) async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    fixture.operation.isComplete = true
    let review = fixture.review()
    let capture = try review.exportRequest()
    let destination = connectedDevice("B")
    let action = CaptureReviewState.DiscardAction.selectDevice(destination)
    try #require(review.deferSwitch(action))

    let devices = reconnected ? [connectedDevice(destination.id)] : []
    #expect(!review.confirmDiscard(action, devices: devices))
    #expect(review.pendingDiscard == nil && review.errorMessage != nil)
    #expect(!review.isClosing)
    #expect(try review.exportRequest() == capture)
    await review.close()
  }

  @Test(arguments: [CaptureKind.screenshot, .recording])
  func cancellingDeviceSwitchPreservesEdits(kind: CaptureKind) async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.kind = kind
    fixture.operation.isComplete = true
    let review = fixture.review()
    switch kind {
    case .screenshot:
      fixture.operation.state = try .ready(fixture.image(0))
      review.selectTool(.pen)
      review.beginEdit()
      review.endEdit(stroke: stroke(.pen))
      try #require(review.edits.annotatedImage != nil)
    case .recording:
      let url = fixture.root.appendingPathComponent("capture.mp4")
      let metadata = MediaCommon(capturedAt: .distantPast, display: DisplayInfo(size: Fixture.size, densityScale: 1))
      fixture.operation.state = .ready(CaptureMedia(device: fixture.operation.device, media: .video(url: url, data: metadata)))
      let trim = CaptureTrimRange(start: 1, end: 2)
      review.setTrim(trim)
      try #require(review.trim == trim)
    }
    review.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
    let edited = try review.exportRequest()
    let destination = connectedDevice("B")
    let action = CaptureReviewState.DiscardAction.selectDevice(destination)
    try #require(review.deferSwitch(action))
    #expect(review.pendingDiscard == action)

    review.pendingDiscard = nil
    #expect(!review.confirmDiscard(action, devices: [destination]))
    #expect(try review.exportRequest() == edited)
    if kind == .screenshot {
      #expect(review.tool == .pen)
      review.undo()
      #expect(review.edits.annotatedImage === edited.edits.annotatedImage)
      review.undo()
      #expect(review.edits.annotatedImage == nil)
    }
    await review.close()
  }

  @Test
  func newCaptureOnlyAsksAboutCurrentScreenshotEdits() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    fixture.operation.isComplete = true
    let review = fixture.review()
    let action = CaptureReviewState.DiscardAction.newCapture(.screenshot)
    #expect(!review.deferSwitch(action))

    review.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
    #expect(review.deferSwitch(action))
    review.pendingDiscard = nil
    review.undo()
    #expect(!review.deferSwitch(action))

    review.beginEdit()
    review.endEdit(stroke: stroke(.pen))
    #expect(review.deferSwitch(action))
    await review.close()
  }

  @Test
  func pendingCaptureKeepsItsIdentity() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let review = fixture.review()
    let id = review.operation.id
    #expect(review.currentCapture == nil)
    fixture.operation.state = try .ready(fixture.image(0))
    #expect(review.currentCapture?.device.id == "device-0")
    #expect(review.operation.id == id)
    await review.close()
  }

  @Test
  func independentReviewsKeepTheirEditsAndFailures() async throws {
    let first = Fixture()
    let second = Fixture()
    defer { first.cleanup()
      second.cleanup()
    }
    let review = first.review()
    let other = second.review()
    first.operation.state = try .ready(first.image(0))
    let crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    review.setCrop(crop)
    second.operation.state = .failed("Device disconnected")
    #expect(other.currentCapture == nil)
    #expect(try review.exportRequest().crop == crop)
    await review.close()
    await other.close()
  }

  @Test
  func closeWaitsForAcceptedSaveBeforeClosingOperation() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let review = fixture.review()
    let save = Task { try await review.saveToHistory(name: "Captured device") }
    try await waitForState { review.isSaving }
    let closed = TestValue(false)
    let close = Task {
      await review.close()
      closed.value = true
    }
    try await waitForState { review.isClosing }
    #expect(!closed.value)
    #expect(fixture.operation.closeCount == 0, "The accepted save still needs the operation")
    fixture.operation.state = try .ready(fixture.image(0))
    fixture.operation.isComplete = true
    try await save.value
    await close.value
    let saved = await fixture.repository.currentSnapshot()
    let entry = try #require(saved.entries.first)
    #expect(entry.name == "Captured device" && entry.availableItems.count == 1)
    #expect(fixture.operation.closeCount == 1)
    #expect(!review.isSaving)
  }

  @Test
  func saveCanBeFollowedByCloseWithoutWaitingOnItself() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    fixture.operation.isComplete = true
    let review = fixture.review()
    try await review.saveToHistory(name: "Ready item")
    #expect(!review.isSaving)
    await review.close()
    #expect(fixture.operation.closeCount == 1)
    #expect(await fixture.repository.currentSnapshot().entries.first?.availableItems.count == 1)
  }

  @Test
  func failedSaveKeepsEdits() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let capture = try fixture.image(0)
    try FileManager.default.removeItem(at: #require(capture.media.url))
    fixture.operation.state = .ready(capture)
    fixture.operation.isComplete = true
    let review = fixture.review()
    let operation = fixture.operation
    let crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    review.setCrop(crop)
    await #expect(throws: (any Error).self) { try await review.saveToHistory(name: "Missing") }
    #expect(review.errorMessage != nil)
    #expect(!review.isClosing && !review.isSaving)
    #expect(review.crop == crop)
    await review.close()
  }

  @Test
  func closeJoinsCancelledDragPreparationAndRepeatedClose() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let image = try fixture.image(0)
    let video = try CaptureMedia(device: image.device, media: .video(url: #require(image.media.url), data: image.media.common))
    fixture.operation.state = .ready(video)
    let gate = TestSuspension()
    let exporter = CaptureReviewDragExport { _, destination in
      try? await gate.wait()
      try Data([1]).write(to: destination)
      return NSImage(size: CGSize(width: 1, height: 1))
    }
    let review = fixture.review(dragExport: exporter)
    let preparing = Task { await review.prepareDrag() }
    await gate.waitUntilStarted()
    let first = Task { await review.close() }
    try await waitForState { review.isClosing }
    let second = Task { await review.close() }
    #expect(fixture.operation.closeCount == 0, "The reader must finish before its source is released")
    gate.resume()
    await preparing.value
    await first.value
    await second.value
    #expect(fixture.operation.closeCount == 1)
    #expect(!exporter.isPreparing)
    #expect(try !exporter.isReady(for: review.exportRequest()))
  }

  @Test
  func newerDragDoesNotWaitForCancelledPreparation() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let image = try fixture.image(0)
    fixture.operation.state = try .ready(CaptureMedia(
      device: image.device, media: .video(url: #require(image.media.url), data: image.media.common)
    ))
    let firstGate = TestSuspension()
    let exporter = CaptureReviewDragExport { request, destination in
      if request.trim == nil { try? await firstGate.wait() }
      try Data([1]).write(to: destination)
      return NSImage(size: CGSize(width: 1, height: 1))
    }
    let review = fixture.review(dragExport: exporter)
    let first = Task { await review.prepareDrag() }
    await firstGate.waitUntilStarted()
    review.setTrim(CaptureTrimRange(start: 1, end: 2))
    let secondRequest = try review.exportRequest()
    await review.prepareDrag()
    #expect(exporter.isReady(for: secondRequest), "The cancelled preparation is still blocked")
    firstGate.resume()
    await first.value
    #expect(exporter.isReady(for: secondRequest), "Late cleanup must not replace the newer export")
    await review.close()
  }

  @Test
  func deletingSavedHistoryLeavesTheDraftAvailable() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    fixture.operation.isComplete = true
    let review = fixture.review()
    let original = review.currentCapture
    try await review.saveToHistory(name: "Saved")
    let entry = try #require(await fixture.repository.currentSnapshot().entries.first)
    await fixture.repository.delete([entry.id])
    #expect(review.currentCapture == original)
    #expect(try FileManager.default.fileExists(atPath: #require(original?.media.url).path))
    await review.close()
  }

  @Test
  func copyReusesThePreviewAndIncludesCurrentEdits() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    let review = fixture.review()
    let original = try #require(review.displayImage)
    #expect(try review.imageForCopy() === original)

    review.beginEdit()
    review.endEdit(stroke: stroke(.pen))
    let annotated = try #require(review.displayImage)
    #expect(annotated !== original)
    #expect(try review.imageForCopy() === annotated)

    review.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
    let cropped = try review.imageForCopy()
    #expect(cropped.width == original.width / 2 && cropped.height == original.height)
    let pixels = NSBitmapImageRep(cgImage: cropped)
    let ink = try #require(pixels.colorAt(x: cropped.width / 2, y: cropped.height / 2))
    let background = try #require(pixels.colorAt(x: 0, y: 0))
    #expect(ink.alphaComponent > background.alphaComponent)

    var copied: NSImage?
    await review.copy {
      copied = $0 as? NSImage
      return copied != nil
    }
    #expect(copied?.size == CGSize(width: 64, height: 128))
    #expect(review.copyID != nil)

    review.undo()
    #expect(try review.imageForCopy() === annotated)
    review.undo()
    #expect(try review.imageForCopy() === original)
    await review.close()
  }

  @Test
  func recordingCopyAndFinderKeepIndependentMP4sAfterClosing() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    try fixture.loadRecording()
    let drag = CaptureReviewDragExport { _, destination in
      try Data("edited".utf8).write(to: destination)
      return NSImage(size: Fixture.size)
    }
    let review = fixture.review(dragExport: drag)
    review.setTrim(CaptureTrimRange(start: 1, end: 3))
    await review.prepareDrag()
    let prepared = try #require(drag.preparedFile(for: review.exportRequest()))
    let actions = try #require(CaptureMediaActions(review: review))
    var revealed: URL?
    await actions.showInFinder { revealed = $0 }
    let file = try #require(revealed)
    #expect(file != prepared && file.pathExtension == "mp4")
    #expect(try Data(contentsOf: file) == Data("edited".utf8))
    #expect(review.copyID == nil && !review.isClosing)
    try Data("modified in Finder".utf8).write(to: file)

    var copied: URL?
    await actions.copy {
      copied = $0 as? URL
      return copied != nil
    }
    let url = try #require(copied)
    #expect(url != prepared && url.isFileURL && url.pathExtension == "mp4")
    #expect(review.copyID != nil && review.canCopy)
    #expect(review.trim == CaptureTrimRange(start: 1, end: 3))
    await review.close()
    #expect(!FileManager.default.fileExists(atPath: prepared.path))
    #expect(try Data(contentsOf: url) == Data("edited".utf8))
    #expect(try Data(contentsOf: file) == Data("modified in Finder".utf8))
    #expect(await fixture.repository.currentSnapshot().entries.isEmpty)
  }

  @Test
  func recordingCopyIgnoresAnExternallyModifiedDrag() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    try fixture.loadRecording()
    let review = fixture.review(dragExport: CaptureReviewDragExport { _, destination in
      try Data("original".utf8).write(to: destination)
      return NSImage(size: Fixture.size)
    })
    await review.prepareDrag()
    let item = try #require(try review.makeDragItem(frame: CGRect(origin: .zero, size: Fixture.size)))
    try Data("modified elsewhere".utf8).write(to: #require(item.item as? URL))
    var copied: URL?
    await review.copy {
      copied = $0 as? URL
      return copied != nil
    }
    await review.close()
    #expect(try Data(contentsOf: #require(copied)) == Data("original".utf8))
  }

  @Test
  func recordingCopySnapshotsCurrentCropAndTrimWhileDragIsStale() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    try fixture.loadRecording()
    let review = fixture.review(dragExport: CaptureReviewDragExport { _, destination in
      try Data("stale".utf8).write(to: destination)
      return NSImage(size: Fixture.size)
    })
    await review.prepareDrag()
    review.setCrop(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    review.setTrim(CaptureTrimRange(start: 1, end: 3))
    let gate = TestSuspension()
    var copied: URL?
    try await withDependencies {
      $0.videoFiles.inspect = { _ in VideoFileInfo(duration: 4, size: CGSize(width: 128, height: 128)) }
      $0.videoFiles.export = { source, settings, destination in
        #expect(settings.size == CGSize(width: 64, height: 128))
        #expect(settings.transform == CGAffineTransform(translationX: -64, y: 0))
        #expect(settings.timeRange?.start.seconds == 1 && settings.timeRange?.end.seconds == 3)
        try await gate.wait()
        #expect(try Data(contentsOf: source) == Data("original".utf8))
        try Data("current".utf8).write(to: destination)
      }
    } operation: {
      let copy = Task {
        await review.copy {
          copied = $0 as? URL
          return copied != nil
        }
      }
      await gate.waitUntilStarted()
      #expect(copied == nil && review.copyID == nil)
      #expect(review.isCopying && !review.canCopy)
      review.setTrim(nil)
      review.setCrop(CaptureCropGeometry.fullImage)
      let close = Task { await review.close() }
      try await waitForState { review.isClosing }
      #expect(fixture.operation.closeCount == 0)
      gate.resume()
      await copy.value
      await close.value
    }
    #expect(review.copyID != nil && !review.isCopying)
    #expect(try Data(contentsOf: #require(copied)) == Data("current".utf8))
  }

  @Test
  func rejectedRecordingCopyDiscardsFileWithoutConfirming() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    try fixture.loadRecording()
    let review = fixture.review()
    var rejected: URL?
    await review.copy {
      rejected = $0 as? URL
      return false
    }
    let url = try #require(rejected)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(review.errorMessage != nil && review.copyID == nil)
    #expect(review.canCopy && !review.isCopying)
    await review.close()
  }

  @Test
  func finderRevealsEditedScreenshotWithoutSavingOrClosingReview() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let capture = try fixture.image(0)
    fixture.operation.state = .ready(capture)
    let review = fixture.review()
    let actions = try #require(CaptureMediaActions(review: review))
    review.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
    review.beginEdit()
    review.endEdit(stroke: stroke(.pen))
    let edits = review.edits
    var revealed: URL?
    await actions.showInFinder { revealed = $0 }

    let url = try #require(revealed)
    #expect(url != capture.media.url)
    #expect(url.lastPathComponent == actions.filename)
    #expect(review.currentCapture == capture && review.edits == edits)
    #expect(!review.isClosing && !review.isSaving)
    #expect(await fixture.repository.currentSnapshot().entries.isEmpty)
    await review.close()

    let exported = try CaptureCropExporter.image(at: url)
    #expect(exported.width == 64 && exported.height == 128)
    let ink = try #require(NSBitmapImageRep(cgImage: exported).colorAt(x: 32, y: 64))
    #expect(ink.alphaComponent > 0.9 && ink.redComponent > ink.greenComponent)
  }

  @Test
  func onlyReadyReviewsOfferMediaActions() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let review = fixture.review()
    #expect(CaptureMediaActions(review: review) == nil)
    fixture.operation.state = try .ready(fixture.image(0))
    #expect(CaptureMediaActions(review: review) != nil)
    review.pendingDiscard = .returnToLive
    #expect(CaptureMediaActions(review: review) == nil)
    review.pendingDiscard = nil
    await review.close()
    #expect(CaptureMediaActions(review: review) == nil)
  }

  @Test
  func failedRevealKeepsEdits() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let capture = try fixture.image(0)
    fixture.operation.state = .ready(capture)
    let review = fixture.review()
    let actions = try #require(CaptureMediaActions(review: review))
    let crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    review.setCrop(crop)
    try FileManager.default.removeItem(at: #require(capture.media.url))
    await actions.showInFinder { _ in Issue.record("Revealed a failed export") }
    #expect(review.errorMessage != nil)
    #expect(review.crop == crop && !review.isClosing)
    await review.close()
  }

  @Test
  func exportSnapshotsEdits() async throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    let review = fixture.review()
    let crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    let trim = CaptureTrimRange(start: 1, end: 2)
    review.setCrop(crop)
    review.setTrim(trim)
    review.beginEdit()
    let pen = stroke(.pen)
    review.endEdit(stroke: pen)
    let displayed = try #require(review.displayImage)
    let request = try review.exportRequest()
    review.undo()
    review.setCrop(CaptureCropGeometry.fullImage)
    review.setTrim(nil)
    #expect(request.crop == crop && request.trim == trim)
    #expect(request.edits.annotatedImage === displayed)
    #expect(review.edits.annotatedImage == nil)
    #expect(review.crop == CaptureCropGeometry.fullImage)
    await review.close()
    let source = try #require(request.capture.media.url)
    let exported = try CaptureCropExporter.image(at: source, edits: request.edits)
    #expect(exported.width == displayed.width / 2 && exported.height == displayed.height)
    let pixels = NSBitmapImageRep(cgImage: exported)
    let untouched = try #require(pixels.colorAt(x: 0, y: 0))
    #expect(abs(untouched.alphaComponent - 0.5) < 0.01)
  }

  @Test
  func drawingShortcutsSelectToolsAndShiftDAlternates() throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    let review = fixture.review()
    #expect(!review.handleToolKey("D", shift: true))
    fixture.operation.state = try .ready(fixture.image(0))
    #expect(review.tool == .pointer)
    for expected in [CaptureReviewTool.highlighter, .pen, .highlighter] {
      #expect(review.handleToolKey("D", shift: true))
      #expect(review.tool == expected)
    }
    for tool in CaptureReviewTool.allCases {
      #expect(review.handleToolKey(tool.shortcut, shift: false))
      #expect(review.tool == tool)
      #expect(review.handleToolKey(tool.shortcut, shift: false))
      #expect(review.tool == tool)
    }
    #expect(!review.handleToolKey("V", shift: true))
    review.beginEdit()
    #expect(!review.handleToolKey("D", shift: true))
    review.endEdit(stroke: nil)
  }

  @Test
  func undoAndRedoKeepStrokesAndCropGroupsInOrder() throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    let review = fixture.review()
    let first = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    let second = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
    func crop(_ rect: CGRect) {
      review.beginEdit()
      review.setCrop(rect)
      review.endEdit(stroke: nil)
    }
    let pen = stroke(.pen)
    let highlight = stroke(.highlighter)
    crop(first)
    crop(second)
    review.beginEdit()
    review.endEdit(stroke: pen)
    let drawn = try #require(review.edits.annotatedImage)
    review.beginEdit()
    review.endEdit(stroke: highlight)
    let highlighted = try #require(review.edits.annotatedImage)
    #expect(drawn.dataProvider?.data != highlighted.dataProvider?.data)
    crop(first)
    crop(CaptureCropGeometry.fullImage)
    #expect(review.edits.annotatedImage === highlighted)
    let steps = [
      MediaEdits(),
      MediaEdits(crop: second),
      MediaEdits(crop: second, annotatedImage: drawn),
      MediaEdits(crop: second, annotatedImage: highlighted),
      MediaEdits(annotatedImage: highlighted)
    ]
    func expect(_ step: MediaEdits) {
      #expect(review.crop == step.crop)
      #expect(review.edits.annotatedImage?.dataProvider?.data == step.annotatedImage?.dataProvider?.data)
    }
    for step in steps.reversed() {
      expect(step)
      review.undo()
    }
    #expect(review.undoName == nil)
    for step in steps {
      expect(step)
      review.redo()
    }
    #expect(review.redoName == nil)
  }

  @Test
  func cancelledCropPreservesRedoAndNewEditStartsAFreshGroup() throws {
    let fixture = Fixture()
    defer { fixture.cleanup() }
    fixture.operation.state = try .ready(fixture.image(0))
    let review = fixture.review()
    let rect = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
    review.setCrop(rect)
    review.beginEdit()
    let pen = stroke(.pen)
    review.endEdit(stroke: pen)
    let drawn = try #require(review.edits.annotatedImage)
    review.undo()

    review.beginEdit()
    review.setCrop(CaptureCropGeometry.fullImage)
    review.setCrop(rect)
    review.endEdit(stroke: nil)
    review.redo()
    #expect(review.edits.annotatedImage?.dataProvider?.data == drawn.dataProvider?.data)

    review.undo()
    review.setCrop(CaptureCropGeometry.fullImage)
    #expect(review.redoName == nil)
    review.undo()
    #expect(review.crop == rect)
  }

  private func connectedDevice(_ id: String) -> Device {
    Device(
      id: id, model: id, androidVersion: "16", vendorModel: nil, manufacturer: nil, avdName: nil,
      connection: DeviceTarget(serial: id, transportID: "1")
    )
  }

  private func stroke(_ tool: CaptureDrawingTool) -> CaptureStroke {
    var builder = CaptureStrokeBuilder(
      brush: CaptureBrush(tool: tool, ink: .red), imageSize: Fixture.size,
      point: CGPoint(x: 20, y: 64), timestamp: 0
    )
    builder.finish(at: CGPoint(x: 100, y: 64), timestamp: 1)
    return builder.stroke
  }

  @MainActor
  private final class Fixture {
    static let size = CGSize(width: 128, height: 128)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fileStore: FileStore
    let repository: CaptureHistoryRepository
    let operation: Operation

    init() {
      fileStore = FileStore(baseDir: root.appendingPathComponent("drafts"))
      repository = CaptureHistoryRepository(root: root.appendingPathComponent("history"))
      operation = Operation(fileStore: fileStore)
    }

    func review(dragExport: CaptureReviewDragExport = CaptureReviewDragExport()) -> CaptureReviewState {
      CaptureReviewState(
        operation: operation,
        fileStore: fileStore, history: repository, dragExport: dragExport
      )
    }

    func image(_ index: Int) throws -> CaptureMedia {
      let device = Device(
        id: "device-\(index)",
        model: "Device \(index)",
        androidVersion: "16",
        vendorModel: nil,
        manufacturer: nil,
        avdName: nil
      )
      let date = Date()
      let url = fileStore.makePreviewDestination(deviceID: device.id, capturedAt: date, kind: .image)
      let context = try #require(CGContext(
        data: nil, width: Int(Self.size.width), height: Int(Self.size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      context.setFillColor(CGColor(gray: 1, alpha: 0.5))
      context.fill(CGRect(origin: .zero, size: Self.size))
      let image = try #require(context.makeImage())
      let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
      try png.write(to: url)
      return CaptureMedia(
        device: device,
        media: .image(url: url, capturedAt: date, display: DisplayInfo(size: Self.size, densityScale: 1))
      )
    }

    func loadRecording() throws {
      let url = fileStore.makePreviewDestination(deviceID: operation.device.id, capturedAt: .now, kind: .video)
      try Data("original".utf8).write(to: url)
      operation.kind = .recording
      operation.state = .ready(CaptureMedia(
        device: operation.device,
        media: .video(url: url, capturedAt: .now, display: DisplayInfo(size: Self.size, densityScale: 1))
      ))
    }

    func cleanup() {
      try? FileManager.default.removeItem(at: root)
    }
  }

  @Observable
  @MainActor
  fileprivate final class Operation: CaptureOperation {
    let id = UUID()
    var kind = CaptureKind.screenshot
    let device: Device
    var state: CaptureState = .pending
    var isComplete = false
    var closeCount = 0
    let fileStore: FileStore

    init(fileStore: FileStore) {
      self.fileStore = fileStore
      device = Device(
        id: "device-0", model: "Device 0", androidVersion: "16",
        vendorModel: nil, manufacturer: nil, avdName: nil
      )
    }

    func start() {}
    func close() async {
      closeCount += 1
      if let media { fileStore.discardPreviews([media]) }
    }
  }
}
