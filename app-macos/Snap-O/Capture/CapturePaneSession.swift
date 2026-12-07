import AppKit
import Foundation
import Observation

enum CapturePaneContent {
  case live(recording: RecordingCapture?)
  case review(CaptureReviewState)

  @MainActor var allowsReplacement: Bool {
    switch self {
    case .live(let recording): recording == nil
    case .review(let review): review.allowsReplacement
    }
  }
}

/// Owns navigation and this pane's use of previews and capture operations.
@Observable
@MainActor
final class CapturePaneSession {
  let fileStore: FileStore
  private let services: CaptureServices
  private let devices: DeviceManager
  private let history: CaptureHistory
  private(set) var content: CapturePaneContent = .live(recording: nil)
  private(set) var selectedPreviewDeviceID: String?
  private(set) var deviceOpenRequest: DeviceOpenRequest?
  private(set) var deviceOpenStatus: String?
  private(set) var deviceOpenError: String?
  private var isVisible = true
  @ObservationIgnored private var deviceOpenTask: Task<Void, Never>?
  private(set) var imageCopyID: UUID?
  private(set) var isClosing = false

  private(set) var displayedPreview: LivePreviewAttachment?
  private var lastDisplay: DisplayInfo?
  private var hasStarted = false
  private var needsInitialCapture = true
  private struct RetiredReview {
    let review: CaptureReviewState
    let cleanup: Task<Void, Never>
  }

  @ObservationIgnored private var retiredReviews: [UUID: RetiredReview] = [:]
  @ObservationIgnored private var retiredPreviews: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var work: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var observation: Task<Void, Never>?
  @ObservationIgnored private var closing: Task<Void, Never>?

  init(services: CaptureServices, devices: DeviceManager, fileStore: FileStore, history: CaptureHistory) {
    self.services = services
    self.devices = devices
    self.fileStore = fileStore
    self.history = history
    selectedPreviewDeviceID = AppSettings.shared.lastViewedDeviceID
  }

  var review: CaptureReviewState? {
    if case .review(let review) = content { return review }
    return nil
  }

  var recording: RecordingCapture? {
    if case .live(let recording) = content { return recording }
    return nil
  }

  private var pickerDevices: [Device] {
    guard bugReportRecording == nil else { return [] }
    if let recording {
      switch recording.state {
      case .pending, .recording: return recording.device.connection?.isValid == true ? [recording.device] : []
      default: return []
      }
    }
    guard !needsInitialCapture || AppSettings.shared.startupCaptureMode == .livePreview else { return [] }
    return devices.inventory.connected ?? []
  }

  var previews: [LivePreviewDevice] {
    pickerDevices.compactMap { device in
      guard let target = device.connection, target.isValid else { return nil }
      let display = displayedPreview?.target == target ? displayedPreview?.preview?.display : nil
      return LivePreviewDevice(id: target.id, device: device, display: display)
    }
  }

  var currentPreview: LivePreviewDevice? {
    guard isLivePreviewActive, deviceOpenRequest == nil else { return nil }
    return previews.first { $0.device.id == selectedPreviewDeviceID }
  }

  private var operationDevice: Device? {
    review?.operation.device ?? recording?.device
  }

  var selectedDeviceID: String? {
    operationDevice?.id ?? selectedPreviewDeviceID
  }

  var isRecording: Bool {
    recording != nil
  }

  var isFinishingRecording: Bool {
    recording?.phase == .finishing
  }

  var isLivePreviewActive: Bool {
    review == nil && bugReportRecording == nil
  }

  var isProcessing: Bool {
    review.map { !$0.operation.isComplete } ?? false
  }

  var hasDevices: Bool {
    !(devices.inventory.connected ?? []).isEmpty
  }

  var isDeviceListInitialized: Bool {
    devices.inventory.connected != nil
  }

  var adbServerState: ADBServerState {
    devices.adbServerState
  }

  var bugReportRecording: RecordingCapture? {
    guard let recording, recording.options.recordsBugReport else { return nil }
    return recording
  }

  private var canChangeContent: Bool {
    !isClosing && content.allowsReplacement
  }

  private var captureDevice: Device? {
    guard deviceOpenRequest == nil else { return nil }
    let connected = devices.inventory.connected ?? []
    let candidate: Device? = if let preferredID = selectedDeviceID {
      connected.first { $0.id == preferredID }
    } else {
      connected.first
    }
    guard let candidate, candidate.connection?.isValid == true else { return nil }
    return devices.inventory.ready?.first {
      $0.id == candidate.id && $0.connection == candidate.connection
    }
  }

  var canCaptureNow: Bool {
    canChangeContent && captureDevice != nil
  }

  var canStartRecordingNow: Bool {
    canChangeContent && captureDevice != nil
  }

  var canChooseRecordingAudio: Bool {
    !AppSettings.shared.recordAsBugReport
  }

  var supportsDeviceAudio: Bool {
    captureDevice?.supportsDeviceAudioRecording == true
  }

  var canSelectLivePreview: Bool {
    canChangeContent
  }

  var currentCaptureDeviceTitle: String? {
    operationDevice?.displayTitle ?? currentPreview?.device.displayTitle
  }

  var navigationTitle: String {
    currentCaptureDeviceTitle ?? "Snap-O"
  }

  var loadingPreviewDeviceID: String? {
    selectedPreviewDeviceID ?? pickerDevices.first?.id
  }

  var displayInfoForSizing: DisplayInfo? {
    review?.currentCapture?.media.common.display ?? currentPreview?.display ?? lastDisplay
  }

  func start() async {
    guard !hasStarted, !isClosing else { return }
    hasStarted = true
    devices.start()
    if let request = deviceOpenRequest {
      openDevice(request)
    } else if !needsInitialCapture {
      claimPreparedPreview()
    }
    observation = Task {
      for await _ in Observations({
        (self.devices.inventory, self.pickerDevices, self.recording?.isComplete)
      }) {
        guard !Task.isCancelled, !isClosing else { return }
        update()
      }
    }
  }

  private func update() {
    if needsInitialCapture, review == nil, let connected = devices.inventory.connected, let first = connected.first,
       !connected.contains(where: { $0.id == selectedPreviewDeviceID }) {
      selectedPreviewDeviceID = first.id
    }
    if let recording, recording.isComplete { showReview(recording) }
    if needsInitialCapture, deviceOpenRequest == nil {
      if AppSettings.shared.startupCaptureMode == .screenshot, canCaptureNow {
        needsInitialCapture = false
        takeScreenshot(usePreparation: true)
      } else if AppSettings.shared.startupCaptureMode == .livePreview, hasDevices {
        needsInitialCapture = false
        claimPreparedPreview()
      }
    }
    reconcilePreviews()
  }

  enum UIAction { case screenshot, startRecording, stopRecording, livePreview }
  func launch(_ action: UIAction) {
    guard hasStarted, !isClosing else { return }
    needsInitialCapture = false
    switch action {
    case .screenshot: takeScreenshot()
    case .startRecording: startRecording()
    case .stopRecording: stopRecording()
    case .livePreview: if let review { returnToLive(from: review) }
    }
  }

  func requestLivePreview() {
    guard canChangeContent else { return }
    if deviceOpenRequest != nil { openDevice(nil) }
    needsInitialCapture = false
    guard hasStarted else { return }
    if let review { returnToLive(from: review) }
    claimPreparedPreview()
    reconcilePreviews()
  }

  private func claimPreparedPreview() {
    let candidates = devices.inventory.connected ?? []
    guard let device = candidates.first(where: { $0.id == selectedPreviewDeviceID }) ?? candidates.first,
          let prepared = services.startup.claimLivePreview(for: device) else { return }
    if let old = displayedPreview, old !== prepared { retire(old) }
    displayedPreview = prepared
    prepared.setPaneVisible(isVisible)
    selectedPreviewDeviceID = device.id
  }

  func takeScreenshot(usePreparation: Bool = false) {
    guard canCaptureNow, let device = captureDevice else { return }
    let capture = (usePreparation ? services.startup.claimScreenshots(for: device) : nil) ?? services.screenshots(device)
    showReview(capture)
    capture.start()
    run { await self.services.startup.discard() }
  }

  func startRecording() {
    guard canStartRecordingNow, let device = captureDevice else { return }
    let settings = AppSettings.shared
    let audio = settings.recordAsBugReport ? RecordingAudioSources() : settings.recordingAudio.available(
      supportsDeviceAudio: device.supportsDeviceAudioRecording
    )
    let capture = services.recording(device, RecordingOptions(
      recordsBugReport: settings.recordAsBugReport, showsTouches: settings.showTouchesDuringCapture, audio: audio
    ))
    if let review { retire(review) }
    content = .live(recording: capture)
    reconcilePreviews()
    run {
      await self.services.startup.discard()
      if capture.options.recordsBugReport {
        for cleanup in Array(self.retiredPreviews.values) {
          await cleanup.value
        }
      }
      if !self.isClosing { capture.start() }
    }
  }

  func stopRecording() {
    guard !isClosing, let recording else { return }
    showReview(recording)
    recording.requestFinish()
  }

  private func showReview(_ capture: any CaptureOperation) {
    lastDisplay = displayInfoForSizing
    if let review { retire(review) }
    let review = CaptureReviewState(operation: capture, fileStore: fileStore, history: history.repository)
    content = .review(review)
    review.setVisible(isVisible)
    reconcilePreviews()
  }

  func returnToLive(from expected: CaptureReviewState) {
    guard canChangeContent, review === expected else { return }
    showLivePreview(for: expected.operation.device.id)
  }

  private func showLivePreview(for deviceID: String) {
    if let review {
      retire(review)
      content = .live(recording: nil)
    }
    selectedPreviewDeviceID = deviceID
    beginDeviceOpen(nil)
  }

  private func retire(_ review: CaptureReviewState) {
    let id = review.operation.id
    guard retiredReviews[id] == nil else { return }
    review.beginClosing()
    let cleanup = Task {
      if !review.operation.isComplete {
        for await complete in Observations({ review.operation.isComplete }) where complete {
          break
        }
      }
      await review.close()
      retiredReviews[id] = nil
    }
    retiredReviews[id] = RetiredReview(review: review, cleanup: cleanup)
  }

  private func reconcilePreviews() {
    let wanted = pickerDevices
    if review == nil,
       selectedPreviewDeviceID == nil || !wanted.contains(where: { $0.id == selectedPreviewDeviceID }) {
      selectedPreviewDeviceID = wanted.first?.id ?? selectedPreviewDeviceID
    }
    let selected = currentPreview?.device
    if displayedPreview?.target != selected?.connection {
      if let old = displayedPreview {
        lastDisplay = old.preview?.display ?? lastDisplay
        retire(old)
      }
      displayedPreview = selected.flatMap {
        services.livePreview.attach(to: $0, makeEmulatorControls: services.makeEmulatorControls)
      }
      displayedPreview?.setPaneVisible(isVisible)
    }
    if let display = currentPreview?.display { lastDisplay = display }
  }

  private func retire(_ attachment: LivePreviewAttachment) {
    attachment.setVisible(false)
    retiredPreviews[attachment.id] = Task {
      await attachment.close()
      retiredPreviews[attachment.id] = nil
    }
  }

  func selectDevice(id: String) {
    guard canChangeContent, let device = previews.first(where: { $0.device.id == id })?.device else { return }
    if id == review?.operation.device.id {
      if deviceOpenRequest != nil { beginDeviceOpen(nil) }
      return
    }
    if deferSwitchForReview(.selectDevice(device)) { return }
    selectLiveDevice(id)
  }

  private func selectLiveDevice(_ id: String) {
    AppSettings.shared.lastViewedDeviceID = id
    showLivePreview(for: id)
  }

  private func deferSwitchForReview(_ action: CaptureReviewState.DiscardAction) -> Bool {
    guard let review, !review.operation.isComplete || review.currentCapture != nil else { return false }
    if deviceOpenRequest != nil { beginDeviceOpen(nil) }
    review.pendingDiscard = action
    return true
  }

  func confirmDiscard(_ action: CaptureReviewState.DiscardAction, from expected: CaptureReviewState) {
    guard review === expected, expected.pendingDiscard == action else { return }
    expected.pendingDiscard = nil
    guard canChangeContent else { return }
    switch action {
    case .returnToLive:
      returnToLive(from: expected)
    case .selectDevice(let device):
      guard let target = device.connection, target.isValid, pickerDevices.contains(where: { $0.connection == target }) else {
        expected.reportDisconnectedDevice(device)
        return
      }
      selectLiveDevice(device.id)
    case .openDevice(let request):
      beginDeviceOpen(request)
    }
  }

  func setVisible(_ visible: Bool) {
    guard !isClosing else { return }
    isVisible = visible
    displayedPreview?.setPaneVisible(visible)
    review?.setVisible(visible && deviceOpenRequest == nil)
  }

  func openDevice(_ request: DeviceOpenRequest?) {
    guard !isClosing, request == nil || canChangeContent else { return }
    if let request, request != deviceOpenRequest, deferSwitchForReview(.openDevice(request)) { return }
    beginDeviceOpen(request)
  }

  private func beginDeviceOpen(_ request: DeviceOpenRequest?) {
    deviceOpenTask?.cancel()
    deviceOpenRequest = request
    deviceOpenStatus = request == nil ? nil : "Opening"
    deviceOpenError = nil
    if request != nil { needsInitialCapture = false }
    guard hasStarted else { return }
    reconcilePreviews()
    review?.setVisible(isVisible && request == nil)
    guard let request else { return }
    deviceOpenTask = run {
      defer {
        if !Task.isCancelled, self.deviceOpenRequest == request {
          self.deviceOpenStatus = nil
          if self.deviceOpenError == nil { self.openDevice(nil) }
        }
      }
      do {
        let serial = try await self.devices.resolve(request) { status in
          guard !Task.isCancelled, self.deviceOpenRequest == request else { return }
          self.deviceOpenStatus = status
        }
        try Task.checkCancellation()
        guard self.deviceOpenRequest == request, self.canChangeContent else { return }
        guard let device = self.devices.inventory.connected?.first(where: { $0.id == serial }),
              device.connection?.isValid == true else {
          self.deviceOpenError = "The device disconnected while opening."
          return
        }
        self.selectLiveDevice(serial)
      } catch is CancellationError {
        return
      } catch {
        guard !Task.isCancelled, self.deviceOpenRequest == request else { return }
        self.deviceOpenError = error.localizedDescription
      }
    }
  }

  func livePreviewAttachment(for deviceID: String) -> LivePreviewAttachment? {
    guard let target = pickerDevices.first(where: { $0.id == deviceID })?.connection else { return nil }
    return displayedPreview?.target == target ? displayedPreview : nil
  }

  func livePreviewScreenshot(for deviceID: String) async throws -> Data {
    guard !isClosing else { throw CancellationError() }
    if let attachment = livePreviewAttachment(for: deviceID) {
      return try await attachment.screenshot()
    }
    guard let target = pickerDevices.first(where: { $0.id == deviceID })?.connection else { throw CancellationError() }
    return try await devices.screenshot(for: target)
  }

  func retryADBServer() {
    devices.retryADBServer()
  }

  func hasAlternativeMedia() -> Bool {
    guard review == nil || isVisible else { return false }
    return canChangeContent && previews.contains { $0.device.id != selectedDeviceID }
  }

  func selectNextMedia() {
    selectNeighbor(1)
  }

  func selectPreviousMedia() {
    selectNeighbor(-1)
  }

  private func selectNeighbor(_ offset: Int) {
    let devices = previews
    guard !devices.isEmpty else { return }
    let index = devices.firstIndex { $0.device.id == selectedDeviceID } ?? (offset > 0 ? -1 : 0)
    selectDevice(id: devices[(index + offset + devices.count) % devices.count].device.id)
  }

  func copyCurrentImage() {
    try? review?.copyImage()
  }

  func imageCopied() {
    imageCopyID = UUID()
  }

  func discardCaptureReview() {
    if let review { returnToLive(from: review) }
  }

  @discardableResult
  private func run(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    let id = UUID()
    let task = Task {
      guard !Task.isCancelled else { work[id] = nil
        return
      }
      await body()
      work[id] = nil
    }
    work[id] = task
    return task
  }

  func close() async {
    if let closing { await closing.value
      return
    }
    isClosing = true
    observation?.cancel()
    for task in work.values {
      task.cancel()
    }
    let review = review
    let recording = recording
    let retired = Array(retiredReviews.values)
    if let displayedPreview { retire(displayedPreview) }
    displayedPreview = nil
    let pendingPreviews = Array(retiredPreviews.values)
    let pendingWork = Array(work.values)
    let closing = Task {
      await withTaskGroup(of: Void.self) { group in
        if let review { group.addTask { await review.close() } }
        if let recording { group.addTask { await recording.close() } }
        for old in retired {
          group.addTask { await old.review.close()
            await old.cleanup.value
          }
        }
        for pending in pendingPreviews {
          group.addTask { await pending.value }
        }
      }
      await observation?.value
      for pending in pendingWork {
        await pending.value
      }
    }
    self.closing = closing
    await closing.value
  }
}
