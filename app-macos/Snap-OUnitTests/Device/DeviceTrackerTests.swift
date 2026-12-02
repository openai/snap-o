import Clocks
import Dependencies
import DependenciesTestSupport
import Testing

@Suite("Device tracker", .dependency(\.continuousClock, TestClock()))
struct DeviceTrackerTests {
  @Test func duplicateSerialsSuspendOnlyTheAffectedDevice() async throws {
    let client = ADBClient(serverID: .local) { ScriptedADBConnection() }
    let tracker = DeviceTracker(connect: { client })
    var previews = await tracker.previewDeviceStream().makeAsyncIterator()
    var ready = await tracker.deviceStream().makeAsyncIterator()

    func update(_ rows: [String]) async throws -> [Device] {
      await tracker.updateDeviceList(rows.joined(separator: "\n"), server: nil, exec: client)
      let connected = await previews.next()
      let devices = try #require(await ready.next())
      #expect(connected?.map(\.connection) == devices.map(\.connection))
      #expect(await previews.next() == devices)
      return devices
    }

    let first = "phone device transport_id:1"
    let second = "phone device transport_id:2"
    let tablet = "tablet device transport_id:3"
    let original = try await update([first, tablet])
    let phoneTarget = try #require(original.first?.connection)
    let tabletTarget = try #require(original.last?.connection)

    for rows in [[first, tablet, second], [second, first, tablet]] {
      let devices = try await update(rows)
      #expect(await tracker.serverState == .duplicateSerials(["phone"]))
      #expect(devices.map(\.connection) == [tabletTarget])
      #expect(!phoneTarget.isValid)
      #expect(tabletTarget.isValid)
    }

    let resolved = try await update([second, tablet])
    #expect(await tracker.serverState == .online)
    #expect(resolved.map(\.transportID) == ["2", "3"])
    #expect(resolved.first?.connection?.isValid == true)
    #expect(resolved.last?.connection == tabletTarget)
    await tracker.stopTracking()
  }
}
