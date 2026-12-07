import Clocks
import DependenciesTestSupport
import Foundation
import Testing

@MainActor
@Suite(.serialized, .dependency(\.continuousClock, TestClock()))
struct CapturePaneTests {
  @Test
  func pickerDoesNotStartUnselectedPreviews() async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C"])
    let pane = fixture.pane()
    await fixture.start(pane)
    #expect(pane.previews.map(\.device.id) == ["A", "B", "C"])
    #expect(fixture.previews.attachments.map(\.target.serial) == ["A"])
    let first = try #require(pane.livePreviewAttachment(for: "A"))
    pane.startRecording()
    let batch = try #require(pane.recording)
    #expect(batch.device.id == "A")
    #expect(fixture.previews.attachments.count == 1)
    pane.selectDevice(id: "B")
    try #require(pane.livePreviewAttachment(for: "A") === first)
    #expect(pane.livePreviewAttachment(for: "B") == nil)
    #expect(pane.livePreviewAttachment(for: "C") == nil)
    #expect(!first.isClosed)
    #expect(batch.closeCount == 0)
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: ["B", "C"])
  func deviceOpenDuringRecordingUsesOnlyRecordingTargets(requestedDevice: String) async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C"])
    fixture.devices.inventory.ready = try Array(#require(fixture.devices.inventory.connected).prefix(2))
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.startRecording()
    let batch = try #require(pane.recording)

    pane.openDevice(.serial(requestedDevice))
    #expect(pane.deviceOpenRequest == nil)

    #expect(pane.selectedPreviewDeviceID == "A")
    #expect(pane.recording === batch)
    #expect(batch.closeCount == 0)
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: ["phone", "emulator-5554"], [false, true])
  func capturesBothAudioChoicesOnlyForSupportedRecordings(serial: String, bugReport: Bool) async throws {
    let fixture = Fixture(deviceIDs: [serial])
    let pane = fixture.pane()
    await fixture.start(pane)
    AppSettings.shared.recordAsBugReport = bugReport
    AppSettings.shared.recordDeviceAudio = true
    AppSettings.shared.recordingMicrophone = .computer
    defer {
      AppSettings.shared.recordDeviceAudio = true
      AppSettings.shared.recordingMicrophone = .off
      AppSettings.shared.recordAsBugReport = false
    }
    pane.startRecording()
    AppSettings.shared.recordDeviceAudio = false
    AppSettings.shared.recordingMicrophone = .off
    let recording = try #require(fixture.recordings.value.first)
    #expect(recording.options.audio == (bugReport ? RecordingAudioSources() : RecordingAudioSources(playback: true, microphone: .computer)))
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [false, true], [RecordingMicrophone.off, .device, .computer])
  func snapshotsAudioSourcesIndependently(playback: Bool, mic: RecordingMicrophone) async throws {
    let fixture = Fixture(deviceIDs: ["phone"])
    let pane = fixture.pane()
    await fixture.start(pane)
    AppSettings.shared.recordDeviceAudio = playback
    AppSettings.shared.recordingMicrophone = mic
    defer {
      AppSettings.shared.recordDeviceAudio = true
      AppSettings.shared.recordingMicrophone = .off
    }
    pane.startRecording()
    AppSettings.shared.recordDeviceAudio = false
    AppSettings.shared.recordingMicrophone = .off
    let options = try #require(fixture.recordings.value.first?.options)
    #expect(options.audio == RecordingAudioSources(playback: playback, microphone: mic))
    await pane.close()
    await fixture.close()
  }

  @Test
  func offersTheComputerMicrophoneOnDevicesWithoutAudioCapture() async throws {
    let fixture = Fixture(deviceIDs: ["phone"], android: (version: "12", sdk: 32))
    let pane = fixture.pane()
    await fixture.start(pane)
    AppSettings.shared.recordingMicrophone = .computer
    defer { AppSettings.shared.recordingMicrophone = .off }
    #expect(pane.canChooseRecordingAudio && !pane.supportsDeviceAudio)
    pane.startRecording()
    let options = try #require(fixture.recordings.value.first?.options)
    #expect(options.audio == RecordingAudioSources(microphone: .computer))
    await pane.close()
    await fixture.close()
  }

  @Test
  func switchingPreviewReleasesOnlyThisWindowsAttachment() async throws {
    let fixture = Fixture()
    let first = fixture.pane()
    let second = fixture.pane()
    await fixture.start(first, second)
    let old = try #require(first.livePreviewAttachment(for: "A"))
    let other = try #require(second.livePreviewAttachment(for: "A"))
    first.selectDevice(id: "B")
    try #require(first.livePreviewAttachment(for: "A") == nil)
    try await waitForState { old.isClosed }
    #expect(!other.isClosed)
    #expect(second.livePreviewAttachment(for: "B") == nil)
    await first.close()
    #expect(!other.isClosed)
    await second.close()
    await fixture.close()
  }

  @Test
  func unselectedThumbnailDoesNotStartPreview() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    _ = try await pane.livePreviewScreenshot(for: "B")
    #expect(fixture.devices.screenshotTargets.map(\.serial) == ["B"])
    #expect(fixture.previews.attachments.map(\.target.serial) == ["A"])
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [CaptureKind.screenshot, .recording])
  func switchingDevicesFromReviewRequiresConfirmation(kind: CaptureKind) async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    let device = try #require(pane.currentPreview?.device)
    let size = CGSize(width: 16, height: 16)
    let metadata = MediaCommon(capturedAt: .distantPast, display: DisplayInfo(size: size, densityScale: 1))
    switch kind {
    case .screenshot:
      pane.takeScreenshot()
      let screenshot = try #require(fixture.screenshots.value.first)
      let url = fixture.store.makePreviewDestination(deviceID: device.id, capturedAt: metadata.capturedAt, kind: .image)
      let whitePNG = try #require(Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAAD0lEQVR4nGP4jwYYRrYAAID5/wEokJxdAAAAAElFTkSuQmCC"
      ))
      try whitePNG.write(to: url)
      screenshot.state = .ready(CaptureMedia(device: device, media: .image(url: url, data: metadata)))
      screenshot.isComplete = true
      let review = try #require(pane.review)
      let mark = CaptureStrokeBuilder(brush: CaptureBrush(tool: .pen, ink: .red), imageSize: size, point: CGPoint(x: 4, y: 8), timestamp: 0)
      review.selectTool(.pen)
      review.beginEdit()
      review.endEdit(stroke: mark.stroke)
      try #require(review.edits.annotatedImage != nil)
    case .recording:
      pane.startRecording()
      let recording = try #require(pane.recording)
      pane.stopRecording()
      let url = fixture.root.appendingPathComponent("capture.mp4")
      recording.state = .ready(CaptureMedia(device: device, media: .video(url: url, data: metadata)))
      recording.isComplete = true
      pane.review?.setTrim(CaptureTrimRange(start: 1, end: 2))
    }
    let review = try #require(pane.review)
    review.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
    let edited = try review.exportRequest()
    #expect(pane.previews.map(\.device.id) == ["A", "B"])
    #expect(pane.hasAlternativeMedia())
    _ = try await pane.livePreviewScreenshot(for: "A")
    _ = try await pane.livePreviewScreenshot(for: "B")
    pane.selectDevice(id: "A")
    #expect(review.pendingDiscard == nil)

    pane.selectDevice(id: "B")
    let destination = try #require(review.pendingDiscard)
    #expect(pane.review === review && !review.isClosing)
    #expect(pane.selectedDeviceID == "A" && pane.currentPreview == nil)
    #expect(fixture.previews.attachments.map(\.target.serial) == ["A"])
    #expect(AppSettings.shared.lastViewedDeviceID == nil)

    review.pendingDiscard = nil
    pane.confirmDiscard(destination, from: review)
    #expect(pane.review === review && pane.selectedDeviceID == "A")
    #expect(try review.exportRequest() == edited)
    if kind == .screenshot {
      #expect(review.tool == .pen)
      review.undo()
      #expect(review.edits.annotatedImage === edited.edits.annotatedImage)
      review.undo()
      #expect(review.edits.annotatedImage == nil)
    }
    #expect(AppSettings.shared.lastViewedDeviceID == nil)

    pane.selectDevice(id: "B")
    try pane.confirmDiscard(#require(review.pendingDiscard), from: review)
    #expect(pane.review == nil && review.isClosing)
    #expect(pane.currentPreview?.device.id == "B")
    #expect(AppSettings.shared.lastViewedDeviceID == "B")
    #expect(fixture.previews.attachments.map(\.target.serial) == ["A", "B"])
    await pane.close()
    await fixture.close()
  }

  @Test
  func deviceShortcutsDuringReviewUseTheCapturedDevice() async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C"])
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "C")
    pane.takeScreenshot()
    let review = try #require(pane.review)
    let devices = try #require(fixture.devices.inventory.connected)
    pane.selectNextMedia()
    #expect(review.pendingDiscard == .selectDevice(devices[0]))
    review.pendingDiscard = nil
    pane.selectPreviousMedia()
    #expect(review.pendingDiscard == .selectDevice(devices[1]))
    review.pendingDiscard = nil

    fixture.devices.inventory.connected = [devices[0]]
    #expect(pane.hasAlternativeMedia())
    pane.selectNextMedia()
    try pane.confirmDiscard(#require(review.pendingDiscard), from: review)
    #expect(pane.currentPreview?.device.id == "A")
    await pane.close()
    await fixture.close()
  }

  @Test
  func disconnectedDestinationKeepsReviewAfterConfirmation() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.takeScreenshot()
    let review = try #require(pane.review)
    pane.selectDevice(id: "B")
    let destination = try #require(review.pendingDiscard)
    fixture.devices.inventory.connected?.removeAll { $0.id == "B" }
    pane.confirmDiscard(destination, from: review)
    #expect(pane.review === review && !review.isClosing)
    #expect(review.pendingDiscard == nil && review.errorMessage != nil)
    #expect(AppSettings.shared.lastViewedDeviceID == nil)
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [DeviceOpenRequest.serial("B"), .device(DeviceID(storedValue: "B"))])
  func openingDeviceFromReviewWaitsForConfirmation(request: DeviceOpenRequest) async throws {
    let fixture = Fixture()
    fixture.devices.resolveRequest = { actual, _ in
      #expect(actual == request)
      return "B"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.takeScreenshot()
    let review = try #require(pane.review)
    let previousCount = fixture.previews.attachments.count
    pane.openDevice(request)
    #expect(pane.deviceOpenRequest == nil && pane.review === review)
    try pane.confirmDiscard(#require(review.pendingDiscard), from: review)
    try await waitForState { pane.currentPreview?.device.id == "B" }
    #expect(fixture.previews.attachments.dropFirst(previousCount).map(\.target.serial) == ["B"])
    await pane.close()
    await fixture.close()
  }

  @Test
  func recordingFailureChangesOnlyItsWindowsPicker() async throws {
    let fixture = Fixture()
    let left = fixture.pane()
    let right = fixture.pane()
    await fixture.start(left, right)
    left.selectDevice(id: "B")
    right.selectDevice(id: "A")
    left.startRecording()
    let batch = try #require(left.recording)
    #expect(left.previews.map(\.device.id) == ["B"], "Only the recording target remains visible")
    batch.state = .failed("Could not record")
    try await waitForState { left.currentPreview == nil }
    #expect(left.previews.isEmpty)
    #expect(right.previews.map(\.device.id) == ["A", "B"])
    #expect(right.selectedPreviewDeviceID == "A")
    await left.close()
    #expect(right.livePreviewAttachment(for: "A")?.isClosed == false)
    await right.close()
    await fixture.close()
  }

  @Test(arguments: ["B", "C"])
  func failedRecordingDoesNotSwitchToAnotherDevice(selected: String) async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C"])
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: selected)
    pane.startRecording()
    let batch = try #require(pane.recording)
    let operation = batch
    let oldAttachment = try #require(pane.livePreviewAttachment(for: selected))
    operation.state = .failed("Recording failed")
    try await waitForState { oldAttachment.isClosed }
    #expect(pane.selectedPreviewDeviceID == selected)
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: ["B", "C"])
  func returningFromReviewSelectsAnAvailableDevice(selected: String) async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C", "D"])
    let discovered = fixture.devices.inventory.connected ?? []
    fixture.devices.inventory.connected = Array(discovered.prefix(3))
    fixture.devices.inventory.ready = Array(discovered.prefix(3))
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: selected)
    pane.takeScreenshot()
    let review = try #require(pane.review)
    // When the captured device is gone, return to the first available preview.
    fixture.devices.inventory.connected = discovered.reversed().filter { $0.id != selected }
    pane.returnToLive(from: review)
    #expect(pane.selectedPreviewDeviceID == "D")
    await pane.close()
    await fixture.close()
  }

  @Test
  func returningFromReviewUsesNewDeviceWhenCapturedDeviceIsGone() async throws {
    let fixture = Fixture(deviceIDs: ["A", "B", "C", "D"])
    let discovered = fixture.devices.inventory.connected ?? []
    fixture.devices.inventory.connected = Array(discovered.prefix(3))
    fixture.devices.inventory.ready = Array(discovered.prefix(3))
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    pane.takeScreenshot()
    let review = try #require(pane.review)
    fixture.devices.inventory.connected = discovered.filter { $0.id == "D" }
    pane.returnToLive(from: review)
    #expect(pane.selectedPreviewDeviceID == "D")
    await pane.close()
    await fixture.close()
  }

  @Test
  func stopSelectsTheViewedDeviceBeforeAnyResultArrives() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    pane.startRecording()
    let batch = try #require(pane.recording)
    pane.stopRecording()
    let review = try #require(pane.review)
    #expect(review.operation === batch)
    #expect(review.operation.device.id == "B")
    #expect(review.currentCapture == nil)
    batch.state = .failed("Unavailable")
    #expect(review.operation.device.id == "B")
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [false, true])
  func returningToLiveKeepsFinalizationOwnedUntilItCompletes(bugReport: Bool) async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    #expect(pane.isLivePreviewActive)
    AppSettings.shared.recordAsBugReport = bugReport
    defer { AppSettings.shared.recordAsBugReport = false }
    pane.startRecording()
    let batch = try #require(pane.recording)
    #expect(pane.isLivePreviewActive == !bugReport)
    #expect(pane.currentCaptureDeviceTitle == batch.device.displayTitle)
    #expect(pane.selectedDeviceID == batch.device.id)
    pane.stopRecording()
    let review = try #require(pane.review)
    #expect(!pane.isLivePreviewActive)
    #expect(pane.currentCaptureDeviceTitle == batch.device.displayTitle)
    pane.returnToLive(from: review)
    #expect(pane.isLivePreviewActive)
    #expect(pane.selectedPreviewDeviceID == "A")
    #expect(batch.closeCount == 0 && !batch.isComplete)
    batch.isComplete = true
    try await waitForState { batch.closeCount == 1 }
    #expect(pane.isLivePreviewActive)
    await pane.close()
    await fixture.close()
  }

  @Test
  func disconnectedSelectionWaitsWhenNoDevicesRemain() async throws {
    let fixture = Fixture(deviceIDs: ["A"])
    let pane = fixture.pane()
    await fixture.start(pane)
    let connected = fixture.devices.inventory.connected ?? []
    let oldAttachment = try #require(pane.livePreviewAttachment(for: "A"))
    fixture.devices.inventory.connected = []
    try await waitForState { oldAttachment.isClosed }
    #expect(pane.currentPreview == nil)
    #expect(pane.loadingPreviewDeviceID == "A")
    fixture.devices.inventory.connected = connected
    try await waitForState { pane.livePreviewAttachment(for: "A") != nil }
    #expect(pane.currentPreview?.device.id == "A")
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [false, true])
  func disconnectedSelectionShowsAnAvailableDevice(withEmptyInterval: Bool) async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    let remaining = (fixture.devices.inventory.connected ?? []).filter { $0.id == "A" }
    let oldAttachment = try #require(pane.livePreviewAttachment(for: "B"))
    if withEmptyInterval {
      fixture.devices.inventory.connected = []
      try await waitForState { oldAttachment.isClosed }
    }
    fixture.devices.inventory.connected = remaining
    try await waitForState { pane.livePreviewAttachment(for: "A") != nil && oldAttachment.isClosed }
    #expect(pane.currentPreview?.device.id == "A")
    await pane.close()
    await fixture.close()
  }

  @Test
  func aNewDeviceDoesNotReplaceAConnectedSelection() async throws {
    let fixture = Fixture()
    let connected = fixture.devices.inventory.connected ?? []
    fixture.devices.inventory.connected = connected.filter { $0.id == "A" }
    let pane = fixture.pane()
    await fixture.start(pane)
    fixture.devices.inventory.connected = connected
    try await waitForState { pane.previews.count == 2 }
    #expect(pane.currentPreview?.device.id == "A")
    #expect(pane.livePreviewAttachment(for: "B") == nil)
    await pane.close()
    await fixture.close()
  }

  @Test
  func returningFromReviewFallsBackWhenItsDeviceIsUnavailable() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    pane.takeScreenshot()
    let review = try #require(pane.review)
    #expect(review.operation.device.id == "B")
    fixture.devices.inventory.connected?.removeAll { $0.id == "B" }
    pane.returnToLive(from: review)
    #expect(pane.currentPreview?.device.id == "A")
    await pane.close()
    await fixture.close()
  }

  @Test
  func pendingReviewKeepsTheLiveDisplaySize() async {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    let display = DisplayInfo(size: CGSize(width: 1080, height: 2400), densityScale: 3)
    pane.livePreviewAttachment(for: "A")?.preview?.display = display
    pane.takeScreenshot()
    #expect(pane.review?.currentCapture == nil)
    #expect(pane.displayInfoForSizing == display)
    await pane.close()
    await fixture.close()
  }

  @Test
  func screenshotStartupDoesNotStartUnusedPreviews() async throws {
    let fixture = Fixture()
    AppSettings.shared.startupCaptureMode = .screenshot
    fixture.devices.inventory.ready = nil
    let pane = fixture.pane()
    await pane.start()
    #expect(pane.previews.isEmpty)
    fixture.devices.inventory.ready = fixture.devices.inventory.connected
    try await waitForState { pane.review != nil }
    #expect(fixture.previews.attachments.isEmpty)
    await pane.close()
    await fixture.close()
  }

  @Test
  func hidingThePaneKeepsItsRecordingAndSelection() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    pane.startRecording()
    let batch = try #require(pane.recording)
    let attachment = try #require(pane.livePreviewAttachment(for: "B"))
    pane.setVisible(false)
    #expect(!attachment.isPaneVisible && !attachment.isClosed)
    #expect(pane.recording === batch && batch.closeCount == 0)
    #expect(pane.selectedPreviewDeviceID == "B")
    pane.setVisible(true)
    #expect(attachment.isPaneVisible && pane.recording === batch)
    await pane.close()
    await fixture.close()
  }

  @Test
  func lateDeviceOpenCannotReplaceManualSelection() async {
    let fixture = Fixture()
    let gate = TestSuspension()
    fixture.devices.resolveRequest = { _, progress in
      try? await gate.wait()
      progress("Connecting")
      return "A"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.openDevice(.serial("A"))
    await gate.waitUntilStarted()
    pane.selectDevice(id: "B")
    gate.resume()
    await pane.close()
    #expect(pane.selectedPreviewDeviceID == "B")
    #expect(pane.deviceOpenRequest == nil && pane.deviceOpenError == nil)
    #expect(pane.deviceOpenStatus == nil, "A cancelled request cannot restore its progress message")
    await fixture.close()
  }

  @Test(arguments: [false, true])
  func failedDeviceOpenKeepsItsTargetForRetry(disconnectedDuringOpen: Bool) async throws {
    let fixture = Fixture()
    let request = DeviceOpenRequest.avd("Test emulator", start: true)
    var requests: [DeviceOpenRequest] = []
    fixture.devices.resolveRequest = { request, _ in
      requests.append(request)
      if requests.count == 1 {
        if disconnectedDuringOpen { return "disconnected" }
        throw CocoaError(.fileReadUnknown)
      }
      return "A"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.selectDevice(id: "B")
    pane.openDevice(request)
    try await waitForState { pane.deviceOpenStatus == nil }
    #expect(pane.deviceOpenError != nil)
    #expect(pane.deviceOpenRequest == request)
    #expect(pane.deviceOpenStatus == nil, "Failure must not retain a loading message")
    #expect(pane.selectedPreviewDeviceID == "B")
    #expect(!pane.canCaptureNow && !pane.canStartRecordingNow)
    #expect(pane.currentPreview == nil && pane.livePreviewAttachment(for: "B") == nil)
    pane.takeScreenshot()
    pane.startRecording()
    #expect(fixture.screenshots.value.isEmpty && fixture.recordings.value.isEmpty)
    if let retry = pane.deviceOpenRequest {
      pane.openDevice(retry)
      #expect(pane.deviceOpenError == nil)
      try await waitForState { pane.selectedPreviewDeviceID == "A" }
      #expect(requests == [request, request])
      #expect(pane.deviceOpenRequest == nil)
      #expect(pane.canCaptureNow && pane.canStartRecordingNow)
    }
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [false, true])
  func anotherDeviceClearsFailedOpen(fromDeviceManager: Bool) async throws {
    let fixture = Fixture()
    let failed = DeviceOpenRequest.serial("missing", server: .ssh(destination: "test-host"))
    fixture.devices.resolveRequest = { request, _ in
      if request == failed { throw CocoaError(.fileReadUnknown) }
      #expect(request == .device(DeviceID(storedValue: "B")))
      return "B"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.openDevice(failed)
    try await waitForState { pane.deviceOpenError != nil }

    if fromDeviceManager {
      pane.openDevice(.device(DeviceID(storedValue: "B")))
    } else {
      pane.selectDevice(id: "B")
    }
    try await waitForState { pane.selectedPreviewDeviceID == "B" && pane.deviceOpenRequest == nil }
    #expect(pane.deviceOpenError == nil && pane.deviceOpenStatus == nil)
    #expect(pane.livePreviewAttachment(for: "B") != nil)
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [0, 1, 2])
  func cancellingFailedDeviceOpenReturnsToAvailablePreview(deviceCount: Int) async throws {
    let deviceIDs = Array(["A", "B"].prefix(deviceCount))
    let fixture = Fixture(deviceIDs: deviceIDs)
    fixture.devices.resolveRequest = { _, _ in throw CocoaError(.fileReadUnknown) }
    let pane = fixture.pane()
    if deviceIDs.isEmpty {
      pane.requestLivePreview()
      await pane.start()
    } else {
      await fixture.start(pane)
    }
    pane.openDevice(.serial("missing", server: .ssh(destination: "test-host")))
    try await waitForState { pane.deviceOpenError != nil }

    pane.openDevice(nil)

    #expect(pane.deviceOpenRequest == nil && pane.deviceOpenError == nil && pane.deviceOpenStatus == nil)
    #expect(pane.currentPreview?.device.id == deviceIDs.first)
    if let available = deviceIDs.first {
      #expect(pane.livePreviewAttachment(for: available) != nil)
      #expect(pane.canCaptureNow && pane.canStartRecordingNow)
    }
    await pane.close()
    await fixture.close()
  }

  @Test
  func cancellingFailedDeviceOpenKeepsTheCurrentReview() async throws {
    let fixture = Fixture()
    fixture.devices.resolveRequest = { _, _ in throw CocoaError(.fileReadUnknown) }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.takeScreenshot()
    let review = try #require(pane.review)
    pane.openDevice(.avd("Test emulator", start: true))
    try pane.confirmDiscard(#require(review.pendingDiscard), from: review)
    try await waitForState { pane.deviceOpenError != nil }
    pane.openDevice(nil)
    #expect(pane.deviceOpenRequest == nil && pane.deviceOpenError == nil && pane.deviceOpenStatus == nil)
    #expect(pane.review === review)
    await pane.close()
    await fixture.close()
  }

  @Test
  func pendingDeviceOpenSuspendsCaptureUntilSelection() async throws {
    let fixture = Fixture()
    let gate = TestGate()
    fixture.devices.resolveRequest = { _, progress in
      await gate.wait()
      progress("Late progress")
      return "B"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.openDevice(.avd("Test emulator", start: true))
    await gate.waitUntilEntered()
    #expect(!pane.canCaptureNow && !pane.canStartRecordingNow)
    #expect(pane.currentPreview == nil && pane.livePreviewAttachment(for: "A") == nil)
    pane.takeScreenshot()
    pane.startRecording()
    #expect(fixture.screenshots.value.isEmpty && fixture.recordings.value.isEmpty)
    await gate.open()
    try await waitForState { pane.deviceOpenRequest == nil }
    #expect(pane.currentPreview?.device.id == "B")
    #expect(pane.canCaptureNow && pane.canStartRecordingNow)
    pane.takeScreenshot()
    #expect(pane.review?.operation.device.id == "B")
    await pane.close()
    await fixture.close()
  }

  @Test(arguments: [false, true])
  func closeJoinsSupersededDeviceOpen(fails: Bool) async throws {
    let fixture = Fixture()
    let gate = TestGate()
    fixture.devices.resolveRequest = { request, progress in
      if request == .serial("A") {
        await gate.wait()
        progress("Old request")
        if fails { throw CocoaError(.fileReadUnknown) }
        return "A"
      }
      return "B"
    }
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.openDevice(.serial("A"))
    await gate.waitUntilEntered()
    pane.openDevice(.serial("B"))
    try await waitForState { pane.selectedPreviewDeviceID == "B" }
    let finished = TestValue(false)
    let closing = Task { await pane.close()
      finished.value = true
    }
    try await waitForState { pane.isClosing }
    #expect(!finished.value, "Superseded work stays owned until it returns")
    await gate.open()
    await closing.value
    #expect(pane.selectedPreviewDeviceID == "B")
    #expect(pane.deviceOpenStatus == nil && pane.deviceOpenError == nil)
    await fixture.close()
  }

  @Test(arguments: [CapturePaneSession.UIAction.screenshot, .startRecording, .livePreview])
  func savingReviewRejectsReplacementUntilSaveCompletes(action: CapturePaneSession.UIAction) async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.takeScreenshot()
    let review = try #require(pane.review)
    let save = Task { try await review.saveToHistory(name: "Pending batch") }
    try await waitForState { review.isSaving }
    pane.selectDevice(id: "B")
    pane.openDevice(.serial("B"))
    #expect(review.pendingDiscard == nil && pane.deviceOpenRequest == nil)
    pane.takeScreenshot()
    pane.startRecording()
    pane.returnToLive(from: review)
    let available = fixture.devices.inventory
    fixture.devices.inventory = DeviceInventory()
    pane.launch(action)
    #expect(pane.review === review)
    #expect(fixture.screenshots.value.count == 1 && fixture.recordings.value.isEmpty)
    let batch = try #require(fixture.screenshots.value.first)
    batch.state = .failed("Unavailable")
    batch.isComplete = true
    await #expect(throws: (any Error).self) { try await save.value }
    #expect(pane.review === review, "A failed save keeps review available")
    fixture.devices.inventory = available
    let attachments = fixture.previews.attachments.count
    pane.takeScreenshot()
    #expect(pane.review !== review && fixture.screenshots.value.count == 2)
    #expect(fixture.recordings.value.isEmpty)
    #expect(fixture.previews.attachments.count == attachments, "An ignored preview command must not run later")
    await pane.close()
    await fixture.close()
  }

  @Test
  func oldReviewCallbackCannotDismissANewCapture() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.takeScreenshot()
    let old = try #require(pane.review)
    pane.selectDevice(id: "B")
    let destination = try #require(old.pendingDiscard)
    old.pendingDiscard = nil
    pane.takeScreenshot()
    let current = try #require(pane.review)
    pane.returnToLive(from: old)
    pane.selectDevice(id: "B")
    pane.confirmDiscard(destination, from: old)
    #expect(pane.review === current)
    await pane.close()
    await fixture.close()
  }

  @Test
  func closingWaitsForBackgroundRecordingCleanup() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    await fixture.start(pane)
    pane.startRecording()
    let batch = try #require(pane.recording)
    pane.stopRecording()
    try pane.returnToLive(from: #require(pane.review))
    let gate = TestSuspension()
    batch.closeGate = gate
    let finished = TestValue(false)
    let closing = Task { await pane.close()
      finished.value = true
    }
    await gate.waitUntilStarted()
    #expect(!finished.value)
    gate.resume()
    await closing.value
    #expect(batch.closeCount == 1 && finished.value)
    await fixture.close()
  }

  @Test
  func windowDefersPaneStartupUntilItIsActivated() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    let session = fixture.window(pane, showsCapture: false, showsTool: true)
    session.showLivePreview()
    #expect(fixture.previews.attachments.isEmpty && session.tools.starts == 0)
    session.startIfNeeded()
    try await waitForState { pane.livePreviewAttachment(for: "A") != nil }
    #expect(session.workspace.layout == .both && session.tools.starts == 1)
    session.startIfNeeded()
    #expect(session.tools.starts == 1)
    await session.close().value
    await fixture.close()
  }

  @Test
  func windowHideRetainsBothPanes() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    let session = fixture.window(pane, showsCapture: true, showsTool: true)
    session.startIfNeeded()
    try await waitForState { pane.livePreviewAttachment(for: "A") != nil }
    let attachment = try #require(pane.livePreviewAttachment(for: "A"))
    session.workspace.toggleCapture()
    session.updatePaneVisibility()
    #expect(!attachment.isPaneVisible && !attachment.isClosed)
    session.workspace.revealCapture()
    session.workspace.toggleTool()
    session.updatePaneVisibility()
    #expect(attachment.isPaneVisible)
    #expect(!session.tools.isVisible && !session.tools.isClosed)
    await session.close().value
    await fixture.close()
  }

  @Test
  func windowClosesToolsWhileRecordingCleanupWaits() async throws {
    let fixture = Fixture()
    let pane = fixture.pane()
    let session = fixture.window(pane, showsCapture: true, showsTool: true)
    session.startIfNeeded()
    try await waitForState { pane.livePreviewAttachment(for: "A") != nil }
    pane.startRecording()
    let batch = try #require(pane.recording)
    let gate = TestSuspension()
    batch.closeGate = gate
    let closing = session.close()
    await gate.waitUntilStarted()
    try await waitForState { session.tools.isClosed }
    #expect(!batch.isComplete)
    session.showLivePreview()
    #expect(pane.review == nil, "Closing windows reject new commands")
    gate.resume()
    await closing.value
    #expect(batch.isComplete)
    await fixture.close()
  }

  @Test
  func deviceOpenBeforeActivationSkipsDefaultScreenshot() async throws {
    let fixture = Fixture()
    AppSettings.shared.startupCaptureMode = .screenshot
    let pane = fixture.pane()
    let session = fixture.window(pane, showsCapture: false, showsTool: true)
    session.openDevice(.serial("B"))
    session.startIfNeeded()
    try await waitForState { pane.selectedPreviewDeviceID == "B" }
    #expect(pane.review == nil && session.workspace.showsCapture)
    await session.close().value
    await fixture.close()
  }

  @MainActor
  final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let devices = DeviceManager()
    let previews = LivePreviewService()
    let screenshots = TestValue<[ScreenshotCapture]>([])
    let recordings = TestValue<[RecordingCapture]>([])
    let store: FileStore
    let history: CaptureHistory
    init(deviceIDs: [String] = ["A", "B"], android: (version: String, sdk: Int) = ("16", 36)) {
      AppSettings.shared.lastViewedDeviceID = nil
      AppSettings.shared.startupCaptureMode = .livePreview
      AppSettings.shared.recordAsBugReport = false
      store = FileStore(baseDir: root.appendingPathComponent("drafts"))
      history = CaptureHistory(repository: CaptureHistoryRepository(root: root.appendingPathComponent("history")))
      let connected = deviceIDs.map { serial in
        Device(
          id: serial, model: serial, androidVersion: android.version, androidSDK: android.sdk, vendorModel: nil, manufacturer: nil,
          avdName: nil,
          connection: DeviceTarget(serial: serial, transportID: serial)
        )
      }
      devices.inventory = DeviceInventory(connected: connected, ready: connected)
    }

    var services: CaptureServices {
      CaptureServices(
        livePreview: previews,
        screenshots: { devices in
          let batch = ScreenshotCapture(devices)
          self.screenshots.value.append(batch)
          return batch
        },
        recording: { devices, options in
          let batch = RecordingCapture(devices, options: options)
          self.recordings.value.append(batch)
          return batch
        }
      )
    }

    func pane() -> CapturePaneSession {
      CapturePaneSession(services: services, devices: devices, fileStore: store, history: history)
    }

    func workspaces() -> CaptureWorkspaces {
      CaptureWorkspaces(
        captureServices: services, deviceManager: devices, fileStore: store,
        adbService: ADBService(), history: history
      )
    }

    func window(_ pane: CapturePaneSession, showsCapture: Bool, showsTool: Bool) -> CaptureWindowSession {
      guard let defaults = UserDefaults(suiteName: root.lastPathComponent) else { preconditionFailure("Missing test defaults") }
      let workspace = WorkspaceLayoutController(
        snapshot: WorkspaceLayoutSnapshot(showsCapture: showsCapture, showsTool: showsTool, capturePaneWidth: 360),
        defaults: defaults
      )
      return CaptureWindowSession(capture: pane, tools: ToolSession(), workspace: workspace)
    }

    func start(_ panes: CapturePaneSession...) async {
      for pane in panes {
        pane.requestLivePreview()
        await pane.start()
        try? await waitForState {
          guard let selected = pane.selectedPreviewDeviceID else { return false }
          return pane.livePreviewAttachment(for: selected) != nil
        }
      }
    }

    func close() async {
      await history.shutdown()
      UserDefaults().removePersistentDomain(forName: root.lastPathComponent)
      try? FileManager.default.removeItem(at: root)
    }
  }
}
