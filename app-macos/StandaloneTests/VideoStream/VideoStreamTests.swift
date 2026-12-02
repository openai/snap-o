import AVFoundation
import Clocks
import Dependencies
import Foundation
import Testing

@main
@MainActor
struct VideoStreamTests {
  static func main() async throws {
    try await withDependencies {
      $0.context = .test
      $0.continuousClock = TestClock()
    } operation: {
      await requestsKeyFrameOnlyForJoinedConsumers()
      try await discoveryStreamsBeforeWindowAttachment()
      try await hiddenDiscoveryResumesOnTheSameHelper()
      await pausedHelperDiscardsOldFramesAndSharesRecordings()
      for acknowledged in [false, true] {
        try await pauseDeadlineSurvivesVisibilityChanges(acknowledged: acknowledged)
      }
      await consumersReleaseIndependently()
      await restartWaitsForFinalConsumerCleanup()
      await oldSubscriptionCannotRemoveReplacement()
      await cancelDuringConnectionCreationJoinsLateSocket()
      await replacementConnectionDoesNotWaitForOldTarget()
      try await deadlineJoinsTransportCleanup()
      await sessionWaitersJoinCleanup()
      await structuredFailureStopsPreview()
      await rgbaSubscribersReceiveRenderedAndCachedFrames()
      await recordingWaitersJoinSourceCleanup()
      try await emulatorSubscribersShareStartupAndFinalCleanup()
      try await emulatorCancellationJoinsEndpointLookup()
      try await emulatorInvalidationEndsSession()
      try await emulatorDeadlineEndsSession()
    }
    print("Shared video lifetime tests passed")
    await exit(Testing.__swiftPMEntryPoint())
  }

  static func target(_ serial: String = "test-device") -> DeviceTarget {
    DeviceTarget(serial: serial, transportID: "1")
  }

  static func structuredFailureStopsPreview() async {
    let target = target()
    let socket = ADBSocketConnection()
    let probe = prepare(target, socket)
    let hub = DeviceVideoHub()
    let video = PreviewVideo {
      LivePreviewSession(deviceID: target.serial, densityScale: nil, source: DeviceVideoSource(target: target, hub: hub))
    } canReconnect: { true }
    video.start()
    await waitForReads(socket)
    socket.append(Data([3, 5, 0, 0x80, 0, 0x10, 1]))
    let failure = DeviceVideoFailure(stage: .configuration, retryable: false, codecError: -2_147_479_551)
    await waitForObservedTestState { video.phase == .failed(failure.localizedDescription) }
    precondition(video.session == nil)
    await video.close()
    await assertOpened(1, probe: probe)
    precondition(socket.isClosed)
  }

  static func prepare(_ target: DeviceTarget, _ sockets: ADBSocketConnection..., startup: TestGate? = nil) -> VideoConnectionProbe {
    let probe = VideoConnectionProbe(sockets, startup: startup)
    VideoConnectionRegistry.shared.register(probe, for: target)
    return probe
  }

  static func rgbaSubscribersReceiveRenderedAndCachedFrames() async {
    let target = target()
    let socket = ADBSocketConnection()
    _ = prepare(target, socket)
    let hub = DeviceVideoHub()
    let first = DeviceVideoSource(target: target, hub: hub)
    let received = TestValue(false)
    first.start {
      if case .sample(let sample, let keyFrame) = $0 {
        precondition(keyFrame)
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { preconditionFailure("Missing pixel buffer") }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(pixels) else { preconditionFailure("Missing pixel data") }
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        precondition(Array(UnsafeBufferPointer(start: bytes, count: 4)) == [0, 0, 255, 255])
        received.value = true
      }
    }
    await waitForReads(socket)
    let packet = rgbaFrame()
    socket.append(packet)
    await waitForObservedTestState { received.value }
    precondition(first.hasIndependentFrames)
    let second = DeviceVideoSource(target: target, hub: hub)
    let replayed = TestValue(false)
    second.start { if case .sample = $0 { replayed.value = true } }
    await waitForObservedTestState { replayed.value }
    let recorder = DeviceVideoSource(target: target, hub: hub, replaysLastFrame: false)
    let fresh = TestValue(false)
    recorder.start { if case .sample = $0 { fresh.value = true } }
    precondition(!fresh.value, "Recording must wait for a fresh timestamp")
    socket.append(Data(packet.dropFirst(17)))
    await waitForObservedTestState { fresh.value }
    await waitForActorTestState { socket.acknowledgmentCount == 2 }
    recorder.stop()
    await recorder.waitUntilStopped()
    first.stop()
    await first.waitUntilStopped()
    precondition(!socket.isClosed)
    second.stop()
    await second.waitUntilStopped()
    precondition(socket.isClosed)
  }

  static func rgbaFrame() -> Data {
    var packet = Data([1])
    for value in [UInt32(2), 2, 160, 0] {
      withUnsafeBytes(of: value.bigEndian) { packet.append(contentsOf: $0) }
    }
    packet.append(4)
    for value in [UInt32(2), 2, 0, 123, 15] {
      withUnsafeBytes(of: value.bigEndian) { packet.append(contentsOf: $0) }
    }
    packet.append(contentsOf: [120, 1, 251, 207, 192, 240, 255, 63, 18, 6, 0, 67, 204, 7, 249])
    return packet
  }

  static func assertOpened(_ expected: Int, probe: VideoConnectionProbe) async {
    let opened = await probe.opened
    precondition(opened == expected)
  }

  static func waitForReads(_ socket: ADBSocketConnection) async {
    // The shell header and video magic are read before waiting for the first video packet.
    await waitForActorTestState { socket.readCount >= 3 }
  }

  static func requestsKeyFrameOnlyForJoinedConsumers() async {
    let target = target()
    let socket = ADBSocketConnection()
    _ = prepare(target, socket)
    let hub = DeviceVideoHub()
    let first = DeviceVideoSource(target: target, hub: hub)
    first.start { _ in }
    await waitForReads(socket)
    precondition(socket.writeCount == 0, "Starting the encoder must not request another keyframe")

    let second = DeviceVideoSource(target: target, hub: hub)
    second.start { _ in }
    second.requestKeyFrame()
    socket.append(rgbaFrame())
    await waitForActorTestState { socket.acknowledgmentCount == 1 }
    precondition(socket.writeCount == 0, "Early joiners share the encoder's first keyframe")
    let third = DeviceVideoSource(target: target, hub: hub)
    third.start { _ in }
    third.requestKeyFrame()
    await waitForActorTestState { socket.writeCount == 1 }
    third.stop()
    await third.waitUntilStopped()
    first.stop()
    await first.waitUntilStopped()
    precondition(!socket.isClosed)
    second.stop()
    await second.waitUntilStopped()
    precondition(socket.isClosed)
  }

  static func discoveryStreamsBeforeWindowAttachment() async throws {
    let target = target()
    let socket = ADBSocketConnection()
    let probe = prepare(target, socket)
    let discovered = try #require(DiscoveredVideo(target: target))
    _ = try await discovered.stream.value
    precondition(socket.activity == [5], "Discovery must start capture before a window attaches")
    socket.append(rgbaFrame())
    let hub = DeviceVideoHub()
    hub.preparePreview(for: target, discovered: discovered)
    let source = DeviceVideoSource(target: target, hub: hub)
    let frames = TestValue(0)
    source.start { if case .sample = $0 { frames.value += 1 } }
    await waitForObservedTestState { frames.value == 1 }
    precondition(socket.activity == [5], "The window must reuse the running stream")
    let recording = DeviceVideoSource(target: target, hub: hub)
    recording.start { _ in }
    source.stop()
    await source.waitUntilStopped()
    let redundantSocket = ADBSocketConnection()
    _ = prepare(target, redundantSocket)
    let redundant = try #require(DiscoveredVideo(target: target))
    _ = try await redundant.stream.value
    hub.preparePreview(for: target, discovered: redundant)
    await waitForActorTestState { redundantSocket.isClosed }
    await hub.releasePreview(for: target)
    await hub.releasePreview(for: target)
    precondition(!socket.isClosed, "Recording must keep the discovered stream after the preview closes")
    recording.stop()
    await recording.waitUntilStopped()
    await assertOpened(1, probe: probe)
    precondition(socket.isClosed)

    let unused = ADBSocketConnection()
    _ = prepare(target, unused)
    let abandoned = try #require(DiscoveredVideo(target: target))
    _ = try await abandoned.stream.value
    await abandoned.close()
    precondition(unused.isClosed, "Abandoning a discovered stream must stop device capture")
  }

  static func hiddenDiscoveryResumesOnTheSameHelper() async throws {
    let target = target()
    let socket = ADBSocketConnection()
    let gate = TestGate()
    let probe = prepare(target, socket, startup: gate)
    let discovered = try #require(DiscoveredVideo(target: target))
    let hub = DeviceVideoHub()
    hub.preparePreview(for: target, discovered: discovered)
    await gate.waitUntilEntered()
    hub.pauseUnclaimedPreview(for: target)
    await gate.open()
    await waitForActorTestState { socket.activity == [5, 4] }

    let source = DeviceVideoSource(target: target, hub: hub)
    let frames = TestValue(0)
    source.start { if case .sample = $0 { frames.value += 1 } }
    socket.append(rgbaFrame() + Data([5]))
    await waitForActorTestState { socket.activity == [5, 4, 5] }
    precondition(frames.value == 0, "Frames from before the pause must not appear after reopening")
    socket.append(rgbaFrame())
    await waitForObservedTestState { frames.value == 1 }
    await hub.releasePreview(for: target)
    source.stop()
    await source.waitUntilStopped()
    await assertOpened(1, probe: probe)
    precondition(socket.isClosed)
  }

  static func pausedHelperDiscardsOldFramesAndSharesRecordings() async {
    let target = target()
    let socket = ADBSocketConnection()
    let probe = prepare(target, socket)
    let hub = DeviceVideoHub()
    hub.preparePreview(for: target)
    await waitForReads(socket)
    precondition(socket.activity.isEmpty, "Prewarming must not start capture")
    let first = DeviceVideoSource(target: target, hub: hub)
    first.start { _ in }
    await waitForActorTestState { socket.activity == [5] }
    let recording = DeviceVideoSource(target: target, hub: hub, replaysLastFrame: false)
    let recordingFrames = TestValue(0)
    recording.start { if case .sample = $0 { recordingFrames.value += 1 } }
    first.stop()
    await first.waitUntilStopped()
    hub.pauseUnclaimedPreview(for: target)
    socket.append(rgbaFrame())
    await waitForObservedTestState { recordingFrames.value == 1 }
    precondition(socket.activity == [5], "Hiding the preview must leave the recording running")
    recording.stop()
    await recording.waitUntilStopped()
    await waitForActorTestState { socket.activity == [5, 4] }

    let next = DeviceVideoSource(target: target, hub: hub)
    let frames = TestValue(0)
    next.start { if case .sample = $0 { frames.value += 1 } }
    socket.append(rgbaFrame() + Data([5]))
    await waitForActorTestState { socket.activity == [5, 4, 5] }
    precondition(frames.value == 0, "Buffered frames before the pause acknowledgment belong to the old capture")
    socket.append(rgbaFrame())
    await waitForObservedTestState { frames.value == 1 }
    await hub.releasePreview(for: target)
    precondition(!socket.isClosed)
    next.stop()
    await next.waitUntilStopped()
    await assertOpened(1, probe: probe)
    precondition(socket.isClosed)
  }

  static func pauseDeadlineSurvivesVisibilityChanges(acknowledged: Bool) async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target()
      let socket = ADBSocketConnection()
      let probe = prepare(target, socket)
      let hub = DeviceVideoHub()
      hub.preparePreview(for: target)
      let preview = PreviewVideo {
        LivePreviewSession(deviceID: target.serial, densityScale: nil, source: DeviceVideoSource(target: target, hub: hub))
      } canReconnect: { true }
      preview.start()
      await waitForActorTestState { socket.activity == [5] }
      socket.append(rgbaFrame())
      await waitForObservedTestState { preview.phase == .streaming }

      preview.setActive(false, delayPause: true)
      await clock.advance(by: .seconds(3))
      await waitForActorTestState { socket.activity == [5, 4] }
      await clock.advance(by: .seconds(2))
      preview.setActive(true, delayPause: true)
      await waitForObservedTestState { preview.session != nil && preview.phase == .starting }
      if !acknowledged {
        preview.setActive(false, delayPause: true)
        await waitForObservedTestState { preview.session == nil && preview.phase == .idle }
      }

      await clock.advance(by: .seconds(5))
      precondition(!socket.isClosed && socket.activity == [5, 4])
      if acknowledged {
        socket.append(Data([5]))
        await waitForActorTestState { socket.activity == [5, 4, 5] }
        await clock.advance(by: .seconds(7))
        precondition(!socket.isClosed, "The new stream gets its full deadline after the pause acknowledgment")
      }
      await clock.advance(by: .seconds(1))
      await waitForActorTestState { socket.isClosed }

      await preview.close()
      await hub.releasePreview(for: target)
      await assertOpened(1, probe: probe)
      try await clock.checkSuspension()
    }
  }

  static func consumersReleaseIndependently() async {
    let target = target()
    let socket = ADBSocketConnection()
    let probe = prepare(target, socket)
    let hub = DeviceVideoHub()
    let first = DeviceVideoSource(target: target, hub: hub)
    let second = DeviceVideoSource(target: target, hub: hub)
    first.start { _ in }
    second.start { _ in }
    await waitForReads(socket)
    await assertOpened(1, probe: probe)
    first.stop()
    await first.waitUntilStopped()
    precondition(!socket.isClosed)
    let density = TestValue<CGFloat?>(nil)
    // The remaining subscription must still receive live data.
    socket.append(Data([1, 0, 0, 0, 100, 0, 0, 0, 100, 0, 0, 1, 64, 0, 0, 0, 0]))
    let third = DeviceVideoSource(target: target, hub: hub)
    third.start { if case .density(let scale) = $0 { density.value = scale } }
    await waitForObservedTestState { density.value == 2 }
    second.stop()
    await second.waitUntilStopped()
    precondition(!socket.isClosed)
    third.stop()
    await third.waitUntilStopped()
    precondition(socket.isClosed)
    first.start { _ in preconditionFailure("Stopped subscription restarted") }
    await assertOpened(1, probe: probe)
  }

  static func restartWaitsForFinalConsumerCleanup() async {
    let target = target()
    let oldSocket = ADBSocketConnection()
    oldSocket.holdReaderAfterClose()
    let newSocket = ADBSocketConnection()
    let probe = prepare(target, oldSocket, newSocket)
    let hub = DeviceVideoHub()
    let old = DeviceVideoSource(target: target, hub: hub)
    old.start { _ in }
    await waitForReads(oldSocket)
    old.stop()
    let completed = TestValue(false)
    let stopping = await startTestTask {
      await old.waitUntilStopped()
      completed.value = true
    }
    precondition(!completed.value)
    let next = DeviceVideoSource(target: target, hub: hub)
    next.start { _ in }
    await assertOpened(1, probe: probe)
    oldSocket.releaseReader()
    await stopping.value
    await waitForReads(newSocket)
    await assertOpened(2, probe: probe)
    next.stop()
    await next.waitUntilStopped()
  }

  static func oldSubscriptionCannotRemoveReplacement() async {
    let target = target()
    let oldSocket = ADBSocketConnection()
    let newSocket = ADBSocketConnection()
    let probe = prepare(target, oldSocket, newSocket)
    let hub = DeviceVideoHub()
    let old = DeviceVideoSource(target: target, hub: hub)
    let failed = TestValue(false)
    old.start { if case .stopped = $0 { failed.value = true } }
    await waitForReads(oldSocket)
    oldSocket.append(Data([255]))
    await waitForObservedTestState { failed.value }
    let next = DeviceVideoSource(target: target, hub: hub)
    next.start { _ in }
    await waitForReads(newSocket)
    old.stop()
    await old.waitUntilStopped()
    precondition(!newSocket.isClosed)
    let sibling = DeviceVideoSource(target: target, hub: hub)
    sibling.start { _ in }
    await assertOpened(2, probe: probe)
    next.stop()
    await next.waitUntilStopped()
    precondition(!newSocket.isClosed)
    sibling.stop()
    await sibling.waitUntilStopped()
    precondition(newSocket.isClosed)
  }

  static func cancelDuringConnectionCreationJoinsLateSocket() async {
    let target = target()
    let socket = ADBSocketConnection()
    let startup = TestGate()
    _ = prepare(target, socket, startup: startup)
    let source = DeviceVideoSource(target: target, hub: DeviceVideoHub())
    source.start { _ in preconditionFailure("Cancelled source delivered an event") }
    await waitForActorTestState { await startup.waitCount == 1 }
    source.stop()
    let completed = TestValue(false)
    let stopping = await startTestTask {
      await source.waitUntilStopped()
      completed.value = true
    }
    precondition(!completed.value)
    await startup.open()
    await stopping.value
    precondition(socket.isClosed && socket.readCount == 0)
  }

  static func replacementConnectionDoesNotWaitForOldTarget() async {
    let oldTarget = target()
    let newTarget = target()
    let oldSocket = ADBSocketConnection()
    oldSocket.holdReaderAfterClose()
    let newSocket = ADBSocketConnection()
    _ = prepare(oldTarget, oldSocket)
    _ = prepare(newTarget, newSocket)
    let hub = DeviceVideoHub()
    let old = DeviceVideoSource(target: oldTarget, hub: hub)
    old.start { _ in }
    await waitForReads(oldSocket)
    oldTarget.invalidate()
    old.stop()
    let next = DeviceVideoSource(target: newTarget, hub: hub)
    next.start { _ in }
    await waitForReads(newSocket)
    oldSocket.releaseReader()
    await old.waitUntilStopped()
    precondition(!newSocket.isClosed)
    next.stop()
    await next.waitUntilStopped()
  }

  static func deadlineJoinsTransportCleanup() async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target()
      let socket = ADBSocketConnection()
      socket.holdReaderAfterClose()
      _ = prepare(target, socket)
      let source = DeviceVideoSource(target: target, hub: DeviceVideoHub())
      let failed = TestValue(false)
      source.start { if case .stopped(let error) = $0 { failed.value = error != nil } }
      await waitForReads(socket)
      await clock.advance(by: .seconds(8))
      await waitForObservedTestState { failed.value }
      source.stop()
      let completed = TestValue(false)
      let stopping = await startTestTask {
        await source.waitUntilStopped()
        completed.value = true
      }
      precondition(socket.isClosed && !completed.value)
      socket.releaseReader()
      await stopping.value
      try await clock.checkSuspension()
    }
  }

  static func recordingWaitersJoinSourceCleanup() async {
    let source = HeldFrameSource()
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
    let recording = NativeScreenRecording(source: source, destination: destination)
    let completed = TestValue(0)
    let first = await startTestTask { try? await recording.stop()
      completed.value += 1
    }
    let second = await startTestTask { await recording.close()
      completed.value += 1
    }
    await waitForActorTestState { await source.cleanup.waitCount == 1 }
    precondition(source.stops == 1 && completed.value == 0)
    await source.cleanup.open()
    await first.value
    await second.value
    precondition(completed.value == 2)
  }

  static func emulatorSubscribersShareStartupAndFinalCleanup() async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target("emulator-5554")
      let gate = TestGate()
      let probe = EmulatorEndpointProbe(gate: gate)
      EmulatorEndpointRegistry.shared.register(probe, serial: target.serial)
      let hub = DeviceVideoHub()
      let first = LivePreviewSession(
        deviceID: target.serial, densityScale: nil, source: DeviceVideoSource(target: target, hub: hub)
      )
      let second = LivePreviewSession(
        deviceID: target.serial, densityScale: nil, source: DeviceVideoSource(target: target, hub: hub)
      )
      await gate.waitUntilEntered()
      first.cancel()
      _ = await first.waitUntilStop()
      precondition(probe.requestCount == 1 && probe.closeCount == 0)
      second.cancel()
      let completed = TestValue(false)
      let close = await startTestTask {
        _ = await second.waitUntilStop()
        completed.value = true
      }
      precondition(!completed.value)
      await gate.open()
      await close.value
      precondition(probe.closeCount == 1)
      try await clock.checkSuspension()
    }
  }

  static func emulatorCancellationJoinsEndpointLookup() async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target("emulator-5554")
      let gate = TestGate()
      let probe = EmulatorEndpointProbe(gate: gate)
      EmulatorEndpointRegistry.shared.register(probe, serial: target.serial)
      let source = EmulatorPreviewFrameSource(target: target)
      let session = LivePreviewSession(deviceID: target.serial, densityScale: nil, source: source)
      await waitForActorTestState { await gate.waitCount == 1 }
      session.cancel()
      let completed = TestValue(false)
      let stop = await startTestTask {
        _ = await session.waitUntilStop()
        completed.value = true
      }
      precondition(!completed.value && probe.closeCount == 0)
      await gate.open()
      await stop.value
      precondition(probe.closeCount == 1)
      try await clock.checkSuspension()
    }
  }

  static func emulatorInvalidationEndsSession() async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target("emulator-5556")
      let probe = EmulatorEndpointProbe()
      EmulatorEndpointRegistry.shared.register(probe, serial: target.serial)
      let source = EmulatorPreviewFrameSource(target: target)
      let session = LivePreviewSession(deviceID: target.serial, densityScale: nil, source: source)
      await waitForActorTestState { probe.requestCount == 1 }
      target.invalidate()
      let error = await session.waitUntilStop()
      precondition(error != nil && probe.closeCount == 1)
      try await clock.checkSuspension()
    }
  }

  static func emulatorDeadlineEndsSession() async throws {
    let clock = TestClock()
    try await withDependencies { $0.continuousClock = clock } operation: {
      let target = target("emulator-5558")
      let gate = TestGate()
      let probe = EmulatorEndpointProbe(gate: gate)
      EmulatorEndpointRegistry.shared.register(probe, serial: target.serial)
      let source = EmulatorPreviewFrameSource(target: target)
      let session = LivePreviewSession(deviceID: target.serial, densityScale: nil, source: source)
      await waitForActorTestState { await gate.waitCount == 1 }
      source.setFrameSize(.preview(CGSize(width: 540, height: 1200)))
      let ready = Task { try await session.waitUntilReady() }
      await clock.advance(by: .seconds(15))
      do {
        _ = try await ready.value
        preconditionFailure("Timed-out emulator became ready")
      } catch {
        precondition(error is EmulatorPreviewError)
      }
      await gate.open()
      let error = await session.waitUntilStop()
      precondition(error is EmulatorPreviewError && probe.closeCount == 1)
      try await clock.checkSuspension()
    }
  }

  static func sessionWaitersJoinCleanup() async {
    let source = HeldFrameSource()
    let session = LivePreviewSession(deviceID: "test", densityScale: nil, source: source)
    let ready = Task { try await session.waitUntilReady() }
    let completed = TestValue(0)
    let first = await startTestTask { _ = await session.waitUntilStop()
      completed.value += 1
    }
    let second = await startTestTask { _ = await session.waitUntilStop()
      completed.value += 1
    }
    session.cancel()
    session.cancel()
    do {
      _ = try await ready.value
      preconditionFailure("Cancelled session became ready")
    } catch is CancellationError {} catch {
      preconditionFailure("Unexpected readiness error: \(error)")
    }
    await waitForActorTestState { await source.cleanup.waitCount == 2 }
    precondition(source.stops == 1 && completed.value == 0)
    await source.cleanup.open()
    await first.value
    await second.value
    precondition(completed.value == 2)
    _ = await session.waitUntilStop()
  }
}

@MainActor
private final class HeldFrameSource: LivePreviewFrameSource {
  let hasIndependentFrames = true
  let cleanup = TestGate()
  var stops = 0
  func start(deliver: @escaping @MainActor @Sendable (LivePreviewFrameEvent) -> Void) {}
  func stop() {
    stops += 1
  }

  func waitUntilStopped() async {
    await cleanup.wait()
  }
}
