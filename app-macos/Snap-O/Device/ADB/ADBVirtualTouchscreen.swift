import CoreGraphics
import Foundation

public enum ADBDisplayRotation: Int, Sendable {
  case rotation0 = 0
  case rotation90 = 1
  case rotation180 = 2
  case rotation270 = 3
}

public enum ADBVirtualTouchAction: Sendable {
  case down
  case move
  case up
  case cancel
}

/// A virtual direct-touch device backed by a persistent Android `uinput` process.
public final class ADBVirtualTouchscreen: @unchecked Sendable {
  public let initialDisplayRotation: ADBDisplayRotation
  public let supportsSynchronization: Bool

  private let connection: any ADBConnection
  private var activeGeometry: UInputTouchscreenProtocol.Geometry?
  private var activeContactCount = 0
  private var nextTrackingID = 1
  private var synchronizationSequence: UInt64 = 0
  private var isClosed = false

  fileprivate init(
    connection: any ADBConnection,
    initialDisplayRotation: ADBDisplayRotation,
    supportsSynchronization: Bool
  ) {
    self.connection = connection
    self.initialDisplayRotation = initialDisplayRotation
    self.supportsSynchronization = supportsSynchronization
  }

  public func send(
    action: ADBVirtualTouchAction,
    locations: [CGPoint],
    displayWidth: Double,
    displayHeight: Double,
    rotation: ADBDisplayRotation
  ) throws {
    guard !isClosed else {
      throw ADBError.protocolFailure("virtual touchscreen is closed")
    }
    guard (1 ... 10).contains(locations.count) else {
      throw ADBError.protocolFailure("virtual touchscreen requires one to ten contacts")
    }

    switch action {
    case .down:
      guard activeGeometry == nil else {
        throw ADBError.protocolFailure("virtual touchscreen already has an active gesture")
      }
      let geometry = try UInputTouchscreenProtocol.Geometry(
        displayWidth: displayWidth, displayHeight: displayHeight, rotation: rotation
      )
      let trackingIDs = locations.map { _ in
        let id = nextTrackingID
        nextTrackingID = id == UInputTouchscreenProtocol.maximumTrackingID ? 1 : id + 1
        return id
      }
      try sendCommand(UInputTouchscreenProtocol.injectCommand(
        action: .down,
        points: locations.map { geometry.rawPoint(x: $0.x, y: $0.y) },
        trackingIDs: trackingIDs, contactCount: locations.count
      ))
      activeGeometry = geometry
      activeContactCount = locations.count

    case .move, .up, .cancel:
      guard let geometry = activeGeometry else { return }
      guard action == .cancel || locations.count == activeContactCount else {
        throw ADBError.protocolFailure("contact count changed during a gesture")
      }
      try sendCommand(UInputTouchscreenProtocol.injectCommand(
        action: action,
        points: locations.map { geometry.rawPoint(x: $0.x, y: $0.y) },
        trackingIDs: [], contactCount: activeContactCount
      ))
      if action == .up || action == .cancel {
        activeGeometry = nil
        activeContactCount = 0
      }
    }
  }

  private func sendCommand(_ command: String) throws {
    guard supportsSynchronization else {
      try connection.writeLine(command)
      return
    }
    synchronizationSequence &+= 1
    let sync = UInputTouchscreenProtocol.synchronizationCommand(sequence: synchronizationSequence)
    try connection.writeLine(command + "\n" + sync)
    // The barrier confirms kernel injection, not handling or drawing by the Android app.
    try UInputTouchscreenProtocol.waitForSynchronization(sequence: synchronizationSequence) {
      try connection.readChunk(maxLength: $0, deadline: $1)
    }
  }

  public func close() {
    guard !isClosed else { return }
    if activeGeometry != nil {
      try? connection.writeLine(
        UInputTouchscreenProtocol.injectCommand(
          action: .cancel,
          points: [],
          trackingIDs: [], contactCount: activeContactCount
        )
      )
    }
    activeGeometry = nil
    activeContactCount = 0
    isClosed = true
    connection.close()
  }
}

public extension ADBClient {
  /// Starts a virtual touchscreen when the device's Android build exposes a usable `uinput` tool.
  func startVirtualTouchscreen(deviceID: String) async throws -> ADBVirtualTouchscreen {
    let sdk = try await runShellString(deviceID: deviceID, command: .query("getprop ro.build.version.sdk"))
    let supportsSynchronization = UInputTouchscreenProtocol.supportsSynchronization(sdk: sdk)
    let identifier = UUID().uuidString
    let name = "Snap-O Live Preview \(identifier)"
    let port = "snapo:live-preview:\(identifier)"
    let registerCommand = try UInputTouchscreenProtocol.registerCommand(name: name, port: port)
    let connection = try await makeConnection()

    do {
      try connection.sendTransport(to: deviceID)
      try connection.sendShell("exec /system/bin/uinput -")
      try connection.writeLine(registerCommand)
      let rotation = try await waitForVirtualTouchscreen(deviceID: deviceID, name: name)
      return ADBVirtualTouchscreen(
        connection: connection,
        initialDisplayRotation: rotation,
        supportsSynchronization: supportsSynchronization
      )
    } catch {
      connection.close()
      throw error
    }
  }

  func displayRotation(deviceID: String) async throws -> ADBDisplayRotation {
    let output = try await runShellString(
      deviceID: deviceID,
      command: .query("dumpsys input | grep -m 1 'Viewport INTERNAL: displayId=0'")
    )
    guard let rotation = UInputTouchscreenProtocol.displayRotation(from: output) else {
      throw ADBError.parseFailure("Unable to determine display rotation")
    }
    return rotation
  }

  private func waitForVirtualTouchscreen(
    deviceID: String,
    name: String
  ) async throws -> ADBDisplayRotation {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))

    while true {
      try Task.checkCancellation()
      let output = try await runShellString(deviceID: deviceID, command: .query("dumpsys input"))
      if UInputTouchscreenProtocol.isRegisteredTouchscreen(named: name, in: output),
         let rotation = UInputTouchscreenProtocol.displayRotation(from: output) {
        return rotation
      }
      guard clock.now < deadline else { break }
      try await Task.sleep(for: .milliseconds(50))
    }

    throw ADBError.requestTimedOut("Android did not register the virtual touchscreen")
  }
}

enum UInputTouchscreenProtocol {
  static let maximumAxisValue = 32767
  static let maximumTrackingID = 65535

  static func supportsSynchronization(sdk: String) -> Bool {
    // The JSON sync command is available from Android 15. Older tools retain paced writes.
    (Int(sdk.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) >= 35
  }

  static func synchronizationCommand(sequence: UInt64) -> String {
    #"{"id":1,"command":"sync","syncToken":""# + String(sequence) + #""}"#
  }

  static func waitForSynchronization(
    sequence: UInt64,
    readChunk: (Int, ContinuousClock.Instant) throws -> Data?
  ) throws {
    struct Response: Decodable {
      let reason: String
      let id: Int
      let syncToken: String
    }

    let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
    let maximumResponseBytes = 1024
    let decoder = JSONDecoder()
    var response = Data()
    while response.count < maximumResponseBytes {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else {
        throw ADBError.requestTimedOut("Waiting for uinput acknowledgment")
      }
      guard let chunk = try readChunk(maximumResponseBytes - response.count, deadline), !chunk.isEmpty else {
        throw ADBError.protocolFailure("uinput closed before acknowledging injection")
      }
      response.append(chunk)
      // uinput writes JSON objects without newline delimiters.
      if let decoded = try? decoder.decode(Response.self, from: response) {
        guard decoded.reason == "sync", decoded.id == 1, decoded.syncToken == String(sequence) else {
          throw ADBError.protocolFailure("Unexpected uinput acknowledgment")
        }
        return
      }
    }
    throw ADBError.protocolFailure("Invalid or oversized uinput acknowledgment")
  }

  struct Point: Equatable {
    let x: Int
    let y: Int
  }

  struct Geometry: Equatable {
    let displayWidth: Double
    let displayHeight: Double
    let rotation: ADBDisplayRotation

    init(
      displayWidth: Double,
      displayHeight: Double,
      rotation: ADBDisplayRotation
    ) throws {
      guard displayWidth > 0, displayHeight > 0 else {
        throw ADBError.protocolFailure("virtual touchscreen requires a positive display size")
      }
      self.displayWidth = displayWidth
      self.displayHeight = displayHeight
      self.rotation = rotation
    }

    func rawPoint(x: Double, y: Double) -> Point {
      let normalizedX = Self.normalize(x, maximum: displayWidth - 1)
      let normalizedY = Self.normalize(y, maximum: displayHeight - 1)
      let raw: (x: Double, y: Double) = switch rotation {
      case .rotation0:
        (normalizedX, normalizedY)
      case .rotation90:
        (1 - normalizedY, normalizedX)
      case .rotation180:
        (1 - normalizedX, 1 - normalizedY)
      case .rotation270:
        (normalizedY, 1 - normalizedX)
      }
      return Point(
        x: Int((raw.x * Double(maximumAxisValue)).rounded()),
        y: Int((raw.y * Double(maximumAxisValue)).rounded())
      )
    }

    private static func normalize(_ value: Double, maximum: Double) -> Double {
      guard maximum > 0 else { return 0 }
      return min(max(value, 0), maximum) / maximum
    }
  }

  static func registerCommand(name: String, port: String) throws -> String {
    let encodedName = try encodeString(name)
    let encodedPort = try encodeString(port)
    // A non-zero slot range makes InputReader retain unchanged axes as Type-B multitouch state.
    return
      #"{"id":1,"command":"register","name":"# + encodedName +
      #", "vid":6353,"pid":20199,"bus":"usb","port":"# + encodedPort +
      #", "configuration":[{"type":100,"data":[1,3]},{"type":101,"data":[330,325]},"# +
      #"{"type":103,"data":[47,53,54,57]},{"type":110,"data":[1]}],"# +
      #""abs_info":[{"code":47,"info":{"value":0,"minimum":0,"maximum":9,"fuzz":0,"flat":0,"resolution":0}},"# +
      #"{"code":53,"info":{"value":0,"minimum":0,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},"# +
      #"{"code":54,"info":{"value":0,"minimum":0,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},"# +
      #"{"code":57,"info":{"value":0,"minimum":0,"maximum":65535,"fuzz":0,"flat":0,"resolution":0}}]}"#
  }

  static func injectCommand(
    action: ADBVirtualTouchAction,
    point: Point?,
    trackingID: Int?
  ) -> String {
    injectCommand(
      action: action, points: point.map { [$0] } ?? [],
      trackingIDs: trackingID.map { [$0] } ?? [], contactCount: 1
    )
  }

  static func injectCommand(
    action: ADBVirtualTouchAction,
    points: [Point],
    trackingIDs: [Int],
    contactCount: Int
  ) -> String {
    // Array indices are stable slots for the lifetime of this gesture.
    var events: [Int] = []
    if action != .cancel {
      for (slot, point) in points.enumerated() {
        events += [3, 47, slot]
        if action == .down { events += [3, 57, trackingIDs[slot]] }
        events += [3, 53, point.x, 3, 54, point.y]
      }
      if action == .down { events += [1, 330, 1, 1, 325, 1] }
      if !events.isEmpty { events += [0, 0, 0] }
    }
    if action == .up || action == .cancel {
      // Deliver final positions before lifting all contacts in the next frame.
      for slot in 0 ..< contactCount {
        events += [3, 47, slot, 3, 57, -1]
      }
      events += [1, 330, 0, 1, 325, 0, 0, 0, 0]
    }
    let values = events.map(String.init).joined(separator: ",")
    return #"{"id":1,"command":"inject","events":["# + values + "]}"
  }

  static func displayRotation(from output: String) -> ADBDisplayRotation? {
    guard let viewport = output.split(separator: "\n").first(where: {
            $0.contains("Viewport INTERNAL: displayId=0")
          }),
          let marker = viewport.range(of: "orientation=") else { return nil }
    let suffix = viewport[marker.upperBound...]
    guard let value = suffix.first?.wholeNumberValue else { return nil }
    return ADBDisplayRotation(rawValue: value)
  }

  static func isRegisteredTouchscreen(named name: String, in output: String) -> Bool {
    let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let readerIndex = lines.firstIndex(where: { $0.hasPrefix("Input Reader State") }) else {
      return false
    }

    var foundDevice = false
    for line in lines[(readerIndex + 1)...] {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("Device "), let colon = trimmed.firstIndex(of: ":") {
        if foundDevice { return false }
        let deviceName = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        foundDevice = deviceName == name
        continue
      }
      if foundDevice, trimmed.hasPrefix("Sources:") {
        if trimmed.contains("TOUCHSCREEN") { return true }
        guard let hexadecimal = trimmed.split(separator: " ").last,
              hexadecimal.hasPrefix("0x"),
              let sources = UInt32(hexadecimal.dropFirst(2), radix: 16) else { return false }
        let sourceTypeMask: UInt32 = 0x0000_FF00
        let touchscreenType: UInt32 = 0x0000_1000
        let pointerClass: UInt32 = 0x0000_0002
        return sources & sourceTypeMask == touchscreenType && sources & pointerClass == pointerClass
      }
    }
    return false
  }

  private static func encodeString(_ value: String) throws -> String {
    let data = try JSONEncoder().encode(value)
    guard let encoded = String(data: data, encoding: .utf8) else {
      throw ADBError.parseFailure("Unable to encode uinput descriptor")
    }
    return encoded
  }
}
