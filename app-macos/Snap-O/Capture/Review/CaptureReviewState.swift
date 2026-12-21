import AppKit
import Foundation
import Observation

enum CaptureReviewTool: String, CaseIterable {
  case pointer, pen, highlighter

  var title: String {
    rawValue.capitalized
  }

  var shortcut: String {
    switch self {
    case .pointer: "v"
    case .pen: "d"
    case .highlighter: "h"
    }
  }
}

/// Owns edits, readers, and accepted exports for one capture.
@Observable
@MainActor
final class CaptureReviewState {
  enum DiscardAction: Equatable {
    case returnToLive
    case newCapture(CaptureKind)
    case selectDevice(Device)
    case openDevice(DeviceOpenRequest)
  }

  let operation: any CaptureOperation
  let playback: CaptureReviewPlayback
  let dragExport: CaptureReviewDragExport
  private(set) var edits = MediaEdits()
  private var editHistory = CaptureEditHistory()
  private var gestureStartCrop: CGRect?
  private(set) var tool = CaptureReviewTool.pointer
  @ObservationIgnored private var sourceImage: (url: URL, image: CGImage)?
  private(set) var isClosing = false
  private(set) var isSaving = false
  private(set) var errorMessage: String?
  private(set) var copyID: UUID?
  private(set) var isCopying = false
  var pendingDiscard: DiscardAction?

  private let fileStore: FileStore
  private let history: CaptureHistoryRepository
  private enum Reader { case playback, drag }
  private struct Read {
    let kind: Reader
    let task: Task<Void, Never>
  }

  @ObservationIgnored private var readers: [UUID: Read] = [:]
  @ObservationIgnored private var exports: [UUID: Task<Void, Error>] = [:]
  @ObservationIgnored private var closeTask: Task<Void, Never>?

  init(
    operation: any CaptureOperation, fileStore: FileStore,
    history: CaptureHistoryRepository, dragExport: CaptureReviewDragExport = CaptureReviewDragExport(),
    playback: CaptureReviewPlayback = CaptureReviewPlayback()
  ) {
    self.operation = operation
    self.fileStore = fileStore
    self.history = history
    self.dragExport = dragExport
    self.playback = playback
    if operation.kind == .screenshot { CaptureHighlightShader.prepare() }
  }

  var allowsReplacement: Bool {
    !isSaving && pendingDiscard == nil
  }

  func deferSwitch(_ action: DiscardAction) -> Bool {
    guard !operation.isComplete || currentCapture != nil else { return false }
    if case .newCapture = action, operation.kind == .screenshot, edits == MediaEdits() { return false }
    pendingDiscard = action
    return true
  }

  func confirmDiscard(_ action: DiscardAction, devices: [Device]) -> Bool {
    guard pendingDiscard == action else { return false }
    pendingDiscard = nil
    guard !isClosing, !isSaving else { return false }
    if case .selectDevice(let device) = action {
      guard let target = device.connection, target.isValid, devices.contains(where: { $0.connection == target }) else {
        errorMessage = "“\(device.displayTitle)” disconnected. Choose a device from the picker."
        return false
      }
    }
    return true
  }

  var currentCapture: CaptureMedia? {
    operation.media
  }

  var crop: CGRect {
    edits.crop
  }

  var trim: CaptureTrimRange? {
    edits.trim
  }

  func setVisible(_ visible: Bool) {
    guard !isClosing else { return }
    playback.setPaneVisible(visible)
  }

  func setCrop(_ crop: CGRect) {
    guard !isClosing, !isSaving, currentCapture != nil else { return }
    if canEditImage, gestureStartCrop == nil {
      editHistory.recordCrop(from: edits.crop, to: crop)
    }
    edits.crop = crop
  }

  private var canEditImage: Bool {
    currentCapture?.media.isImage == true && !isClosing && !isSaving
  }

  @discardableResult
  func selectTool(_ tool: CaptureReviewTool) -> Bool {
    guard canEditImage, gestureStartCrop == nil else { return false }
    self.tool = tool
    return true
  }

  var displayImage: CGImage? {
    edits.annotatedImage ?? (try? originalImage())
  }

  private func originalImage() throws -> CGImage {
    guard case .image(let url, _) = currentCapture?.media else {
      throw CocoaError(.fileReadNoSuchFile)
    }
    if let sourceImage, sourceImage.url == url { return sourceImage.image }
    let image = try CaptureCropExporter.image(at: url)
    sourceImage = (url, image)
    return image
  }

  func handleToolKey(_ key: String, shift: Bool) -> Bool {
    let letter = key.lowercased()
    if shift {
      guard letter == CaptureReviewTool.pen.shortcut else { return false }
      return selectTool(tool == .highlighter ? .pen : .highlighter)
    }
    guard let target = CaptureReviewTool.allCases.first(where: { $0.shortcut == letter }) else { return false }
    return selectTool(target)
  }

  var undoName: String? {
    canEditImage && gestureStartCrop == nil ? editHistory.undoName : nil
  }

  var redoName: String? {
    canEditImage && gestureStartCrop == nil ? editHistory.redoName : nil
  }

  func beginEdit() {
    guard canEditImage else { return }
    gestureStartCrop = crop
  }

  func endEdit(stroke: CaptureStroke?) {
    guard let previous = gestureStartCrop else { return }
    gestureStartCrop = nil
    editHistory.recordCrop(from: previous, to: crop)
    if let stroke, canEditImage {
      applyEdit { try editHistory.record(stroke, in: &edits, original: originalImage) }
    }
  }

  func undo() {
    guard undoName != nil else { return }
    applyEdit { try editHistory.undo(&edits, original: originalImage) }
  }

  func redo() {
    guard redoName != nil else { return }
    applyEdit { try editHistory.redo(&edits, original: originalImage) }
  }

  private func applyEdit(_ change: () throws -> Void) {
    do {
      try change()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func setTrim(_ range: CaptureTrimRange?) {
    guard !isClosing, !isSaving, currentCapture != nil else { return }
    edits.trim = range
  }

  func exportRequest() throws -> CaptureExportRequest {
    guard let capture = currentCapture else { throw CocoaError(.fileReadNoSuchFile) }
    return CaptureExportRequest(capture: capture, edits: edits)
  }

  func clearError() {
    errorMessage = nil
  }

  func imageForCopy() throws -> CGImage {
    let image = try edits.annotatedImage ?? originalImage()
    return try CaptureCropExporter.croppedImage(image, to: crop)
  }

  var canExport: Bool {
    currentCapture != nil && !isClosing && !isSaving && pendingDiscard == nil
  }

  var canCopy: Bool {
    canExport && !isCopying && !playback.isTrimming
  }

  func copy(write: (any NSPasteboardWriting) -> Bool) async {
    guard canCopy else { return }
    do {
      let request = try exportRequest()
      let copied: Bool
      switch request.capture.media {
      case .image:
        let image = try imageForCopy()
        copied = write(NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height)))
      case .video:
        isCopying = true
        defer { isCopying = false }
        let url = try await temporaryExport(request)
        copied = write(url as NSURL)
        if !copied { fileStore.discardTemporaryFile(at: url) }
      }
      if copied {
        copyID = UUID()
      } else {
        errorMessage = "Could not copy the capture."
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func showInFinder(reveal: (URL) -> Void) async {
    guard canExport else { return }
    do {
      let url = try await temporaryExport(exportRequest())
      reveal(url)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func temporaryExport(_ request: CaptureExportRequest) async throws -> URL {
    if request.capture.media.isImage { return try fileStore.makeImageDrag(request) }

    let capturedAt = request.capture.media.capturedAt
    // Finder and the clipboard need their own file, independent of the preview and any drag.
    if let prepared = dragExport.preparedFile(for: request) {
      return try fileStore.makeDragCopy(of: prepared, capturedAt: capturedAt, kind: .video)
    }
    let destination = try fileStore.makeUniqueDragDestination(capturedAt: capturedAt, kind: .video)
    try await export(request, to: destination)
    return destination
  }

  func export(to url: URL) async throws {
    guard !isClosing else { throw CancellationError() }
    try await export(exportRequest(), to: url)
  }

  private func export(_ request: CaptureExportRequest, to url: URL) async throws {
    try await performExport {
      try await self.fileStore.saveExport(request, to: url)
    }
  }

  func saveToHistory(name: String) async throws {
    guard !isClosing, !isSaving else { throw CancellationError() }
    isSaving = true
    defer { isSaving = false }
    try await performExport {
      if !self.operation.isComplete {
        for await complete in Observations({ self.operation.isComplete }) where complete {
          break
        }
      }
      let request = try self.exportRequest()
      try await self.fileStore.saveReview(
        request, name: name, history: self.history
      )
    }
  }

  private func performExport(_ operation: @escaping @MainActor () async throws -> Void) async throws {
    guard !isClosing else { throw CancellationError() }
    errorMessage = nil
    let id = UUID()
    // Begin retaining ready sources before another UI action can remove them.
    let task = Task.immediate { try await operation() }
    exports[id] = task
    defer { exports[id] = nil }
    do { try await task.value } catch {
      errorMessage = error.localizedDescription
      throw error
    }
  }

  /// New reads start immediately; cancelled readers remain owned until they finish.
  func loadPlayback() async {
    guard !isClosing, !Task.isCancelled,
          let capture = currentCapture,
          capture.media.isVideo, let url = capture.media.url else { return }
    let trim = trim
    await read(.playback) { await self.playback.load(url, trim: trim) }
  }

  func prepareDrag() async {
    guard !isClosing, !Task.isCancelled,
          let request = try? exportRequest() else { return }
    await read(.drag) { await self.dragExport.prepare(request, fileStore: self.fileStore) }
  }

  private func read(_ kind: Reader, operation: @escaping @MainActor () async -> Void) async {
    for read in readers.values where read.kind == kind {
      read.task.cancel()
    }
    let id = UUID()
    let task = Task {
      guard !Task.isCancelled else { return }
      await operation()
    }
    readers[id] = Read(kind: kind, task: task)
    defer { readers[id] = nil }
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
  }

  func makeDragItem(frame: CGRect) throws -> NSDraggingItem? {
    guard !isClosing else { return nil }
    do {
      let request = try exportRequest()
      if request.capture.media.isVideo { return dragExport.draggingItem(for: request, frame: frame) }
      let url = try fileStore.makeImageDrag(request)
      let item = NSDraggingItem(pasteboardWriter: url as NSURL)
      item.setDraggingFrame(frame, contents: NSImage(contentsOf: url))
      return item
    } catch {
      errorMessage = error.localizedDescription
      throw error
    }
  }

  func beginClosing() {
    guard !isClosing else { return }
    isClosing = true
    stopReaders()
  }

  private func stopReaders() {
    for read in readers.values {
      read.task.cancel()
    }
    playback.stop()
    dragExport.stop()
  }

  func close() async {
    if let closeTask { await closeTask.value
      return
    }
    beginClosing()
    let acceptedExports = Array(exports.values)
    let pendingReads = readers.values.map(\.task)
    let task = Task {
      for read in pendingReads {
        await read.value
      }
      for export in acceptedExports {
        _ = try? await export.value
      }
      await operation.close()
    }
    closeTask = task
    await task.value
  }
}
