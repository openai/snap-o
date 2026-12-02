import Foundation
import Testing

struct ADBShellRetryTests {
  @Test(arguments: [false, true])
  func lostKeyEventReplyDoesNotRepeatThePress(duringSend: Bool) async throws {
    let command = "shell:input keyevent 26"
    let connection = ScriptedADBConnection(reads: [.failure(POSIXError(.ECONNRESET))])
    if duringSend {
      connection.respond = { request in
        if request == command { throw POSIXError(.ECONNRESET) }
        return nil
      }
    }
    let client = ADBClient(serverID: .local) { connection }
    do {
      try await client.keyEvent(deviceID: "phone", keyCode: "26")
      Issue.record("A lost reply must fail the request")
    } catch ADBError.actionUnconfirmed {}
    #expect(connection.commands == ["host:transport:phone", command])
    #expect(connection.isClosed)
  }
}
