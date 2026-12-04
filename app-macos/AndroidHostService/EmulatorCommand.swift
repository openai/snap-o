import Foundation

struct AndroidHostServiceError: LocalizedError {
  let message: String
  var errorDescription: String? {
    message
  }
}

/// SDK commands run on service workers, never the app's main thread.
struct EmulatorCommand {
  let executable: URL
  let arguments: [String]
  var environment: [String: String]?
  var checkCancellation: (() throws -> Void)?
  /// A structured command reserves stdout for messages and supplies a failure if it cannot start the protocol.
  var protocolFailure: String?

  func run(
    timeout: TimeInterval = 5, timeoutMessage: String = "The Android SDK command timed out. Try again.",
    outputLimit: Int = 64 * 1024, interact: ((Data, FileHandle) throws -> Void)? = nil
  ) throws -> String {
    try checkCancellation?()
    let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
    defer { try? FileManager.default.removeItem(at: outputURL) }
    let output = try FileHandle(forWritingTo: outputURL)
    defer { try? output.close() }
    let reader = try FileHandle(forReadingFrom: outputURL)
    defer { try? reader.close() }
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    let input = interact == nil ? nil : Pipe()
    if let input {
      // The command may exit before a license reply reaches its input.
      guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw POSIXError(.EIO) }
      process.standardInput = input
    } else {
      process.standardInput = FileHandle.nullDevice
    }
    process.standardOutput = output
    process.standardError = protocolFailure == nil ? output : FileHandle.nullDevice
    try process.run()
    defer {
      if process.isRunning {
        process.terminate()
        Thread.sleep(forTimeInterval: 0.1)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      }
      process.waitUntilExit()
    }
    let deadline = ContinuousClock.now + .seconds(timeout)
    while process.isRunning {
      try checkCancellation?()
      guard ContinuousClock.now < deadline else { throw AndroidHostServiceError(message: timeoutMessage) }
      if let interact, let input {
        try interact(reader.read(upToCount: 64 * 1024) ?? Data(), input.fileHandleForWriting)
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    try checkCancellation?()
    var offset: UInt64 = 0
    if interact != nil {
      // Keep the final diagnostics after a potentially long progress log.
      let end = try reader.seekToEnd()
      offset = end - min(end, UInt64(outputLimit))
      try reader.seek(toOffset: offset)
    }
    var data = try reader.read(upToCount: outputLimit) ?? Data()
    // The tail may begin in the middle of a UTF-8 character.
    if offset > 0 { data = data.drop { $0 & 0xC0 == 0x80 } }
    guard let output = String(data: data, encoding: .utf8) else {
      throw AndroidHostServiceError(message: "The Android SDK command returned invalid text.")
    }
    return try result(output, status: process.terminationStatus)
  }

  private func result(_ output: String, status: Int32) throws -> String {
    let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard status == 0 else {
      if let protocolFailure { throw AndroidHostServiceError(message: protocolFailure) }
      throw AndroidHostServiceError(message: text.isEmpty ? "The Android SDK command failed." : String(text.suffix(1500)))
    }
    return text
  }
}
