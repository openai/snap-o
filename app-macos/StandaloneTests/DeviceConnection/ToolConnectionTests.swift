import Darwin
import Foundation

@main
struct ToolConnectionTests {
  private enum Interruption: CaseIterable {
    case cancelAfterTransfer, invalidateAfterTransfer, invalidateAfterWrite
  }

  static func main() async throws {
    for interruption in Interruption.allCases {
      try await check(interruption)
    }
    print("Cancellation and device invalidation close NIO-owned tool sockets")
  }

  private static func check(_ interruption: Interruption) async throws {
    var sockets: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw POSIXError(.EIO) }
    let connection = ADBSocketConnection(connectedSocket: sockets[0])
    let peer = ADBSocketConnection(connectedSocket: sockets[1])
    defer { connection.close()
      peer.close()
    }
    let target = DeviceTarget(serial: "synthetic", transportID: "1")
    try connection.bind(to: target)
    let input = try ToolHTTPRequestInput(request: URLRequest(url: ToolURL.api))
    let operation = ToolHTTPRequestOperation(input: input, makeExchange: { connection in
      let exchange = try await NIOToolHTTPExchange.connect(connection)
      switch interruption {
      case .cancelAfterTransfer: withUnsafeCurrentTask { $0?.cancel() }
      case .invalidateAfterTransfer: target.invalidate()
      case .invalidateAfterWrite: break
      }
      return exchange
    }, openConnection: { connection })
    let running = Task {
      try await operation.run(onResponse: { _ in }, onData: { _ in })
    }
    if interruption == .invalidateAfterWrite {
      try await readRequest(from: peer)
      target.invalidate()
    }
    guard case .failure(let error) = await running.result else {
      preconditionFailure("The interrupted request must fail")
    }
    if interruption == .cancelAfterTransfer { precondition(error is CancellationError) }
    let end = try peer.readChunk(maxLength: 1)
    precondition(end == nil, "The interrupted exchange must close without sending more bytes")
  }

  private static func readRequest(from peer: ADBSocketConnection) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      DispatchQueue.global().async {
        continuation.resume(with: Result {
          var request = Data()
          while request.range(of: Data("\r\n\r\n".utf8)) == nil {
            guard let chunk = try peer.readChunk(maxLength: 4096) else {
              throw ADBError.protocolFailure("Tool socket closed before its request")
            }
            request.append(chunk)
          }
        })
      }
    }
  }
}
