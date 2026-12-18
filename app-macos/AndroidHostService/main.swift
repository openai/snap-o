import Foundation
import XPC

final class AndroidHostResources: @unchecked Sendable {
  let worker = DispatchQueue(label: "com.openai.snapo.emulators")
  let installWorker = DispatchQueue(label: "com.openai.snapo.system-image-install")
  // Preview startup must not wait for SDK scans or emulator start/stop commands.
  let endpointWorker = DispatchQueue(label: "com.openai.snapo.emulator-endpoints", qos: .userInitiated)
  let adbWorker = DispatchQueue(label: "com.openai.snapo.adb")
  let host = EmulatorHost()
  let discovery = EmulatorGRPCDiscovery()
}

/// Inventory, endpoint discovery, and ADB startup each have their own serial queue.
final class AndroidHostService: NSObject, AndroidHostServiceProtocol, NSXPCListenerDelegate, @unchecked Sendable {
  private let resources: AndroidHostResources
  private let tunnels = ADBTunnelHost()
  // Invalidating this connection cancels only its SDK commands.
  private let sdk: EmulatorSDK
  private var worker: DispatchQueue {
    resources.worker
  }

  private var endpointWorker: DispatchQueue {
    resources.endpointWorker
  }

  private var adbWorker: DispatchQueue {
    resources.adbWorker
  }

  private var host: EmulatorHost {
    resources.host
  }

  private var discovery: EmulatorGRPCDiscovery {
    resources.discovery
  }

  init(resources: AndroidHostResources = AndroidHostResources()) {
    self.resources = resources
    sdk = EmulatorSDK(home: resources.host.sdk.home, environment: resources.host.sdk.environment)
    super.init()
  }

  #if !DEBUG
  private let clientRequirement = AndroidHostAuthentication.clientRequirement()
  #endif

  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
    guard connection.effectiveUserIdentifier == getuid() else { return false }
    #if !DEBUG
    guard let clientRequirement else { return false }
    connection.setCodeSigningRequirement(clientRequirement)
    #endif
    connection.exportedInterface = AndroidHostInterface.make()
    let client = AndroidHostService(resources: resources)
    connection.exportedObject = client
    connection.invalidationHandler = {
      client.sdk.cancel()
      // Acquire before starting the task to prevent idle exit while cleanup is pending.
      xpc_transaction_begin()
      Task {
        defer { xpc_transaction_end() }
        await client.tunnels.closeAll()
      }
    }
    connection.resume()
    return true
  }

  func openADBTunnel(_ id: String, configuration: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
    Task(priority: .userInitiated) { [tunnels] in
      do {
        let configuration = try JSONDecoder().decode(SSHConfiguration.self, from: configuration)
        let handle = try await tunnels.open(id: id, configuration: configuration)
        try reply(JSONEncoder().encode(handle), nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  func connectADBTunnel(_ id: String, reply: @escaping @Sendable (FileHandle?, String?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [tunnels] in
      do {
        let handle = try tunnels.connect(id: id)
        defer { try? handle.close() }
        reply(handle, nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  func closeADBTunnel(_ id: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    Task(priority: .userInitiated) { [tunnels] in
      await tunnels.close(id: id)
      reply(Data(), nil)
    }
  }

  func snapshot(_ serials: [String], reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(reply: reply) { try self.host.snapshot(serials: serials) }
  }

  func systemImages(_ installedOnly: Bool, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: installedOnly ? .userInitiated : .utility), reply: reply) {
      try self.sdk.images(installedOnly: installedOnly)
    }
  }

  func emulatorProfiles(_ imageID: String, replacing: Bool, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: .userInitiated), reply: reply) { [sdk] in
      try sdk.profiles(for: sdk.installedImage(imageID), replacing: replacing)
    }
  }

  func emulatorWebcams(reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: .userInitiated), reply: reply) { try self.sdk.webcams() }
  }

  func emulatorDefaults(_ profileID: String, imageID: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: .userInitiated), reply: reply) { try self.sdk.defaults(profileID: profileID, imageID: imageID) }
  }

  func installSystemImage(_ id: String, observer: any SystemImageInstallObserver, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: resources.installWorker, reply: reply) { try self.sdk.install(id, observer: observer) }
  }

  func createEmulator(_ request: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: .userInitiated), reply: reply) {
      try self.sdk.create(JSONDecoder().decode(EmulatorCreation.self, from: request))
    }
  }

  func emulatorConfiguration(_ id: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(reply: reply) { try self.host.configuration(id) }
  }

  func saveEmulatorConfiguration(_ id: String, edit: Data, serials: [String], reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(on: .global(qos: .userInitiated), reply: reply) {
      let request = try JSONDecoder().decode(EmulatorEdit.self, from: edit)
      let profile = try request.profileID.map { profileID in
        let current = try self.worker.sync { try self.host.configuration(id) }
        return try self.sdk.prepareProfile(profileID, for: current)
      }
      return try self.worker.sync {
        try self.sdk.checkCancellation()
        return try self.host.saveConfiguration(
          id,
          revision: request.revision,
          settings: request.settings,
          profile: profile,
          serials: serials
        )
      }
    }
  }

  func rotationEndpoint(_ serial: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    endpointWorker.async { [self] in
      do {
        try reply(JSONEncoder().encode(discovery.endpoint(for: serial, access: .rotation)), nil)
      } catch { reply(nil, "The emulator's rotation connection is unavailable.") }
    }
  }

  func clipboardEndpoint(_ serial: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    endpointWorker.async { [self] in
      do {
        try reply(JSONEncoder().encode(discovery.endpoint(for: serial, access: .clipboard)), nil)
      } catch { reply(nil, "The emulator's authenticated clipboard connection is unavailable.") }
    }
  }

  func start(_ avdID: String, coldBoot: Bool, serials: [String], reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(reply: reply) { try self.host.start(avdID, coldBoot: coldBoot, serials: serials) }
  }

  func stop(_ avdID: String, serial: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(reply: reply) { try self.host.stop(avdID, serial: serial) }
  }

  func delete(_ avdID: String, serials: [String], reply: @escaping @Sendable (Data?, String?) -> Void) {
    perform(reply: reply) { try self.host.delete(avdID, serials: serials) }
  }

  func previewEndpoint(_ serial: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
    endpointWorker.async { [self] in
      do {
        let endpoint = try discovery.endpoint(for: serial)
        try reply(JSONEncoder().encode(endpoint), nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  func ensureADBServerRunning(_ environment: [String: String], reply: @escaping @Sendable (Data?, String?) -> Void) {
    adbWorker.async {
      do {
        let keys: Set = ["SNAPO_ADB", "ANDROID_HOME", "ANDROID_SDK_ROOT", "PATH"]
        let configuration = ProcessInfo.processInfo.environment.merging(environment.filter { keys.contains($0.key) }) { _, new in new }
        try ADBServer(environment: configuration).startIfNeeded()
        reply(Data(), nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  func controls(_ serial: String, native: Data, display: any EmulatorDisplayProvider, reply: @escaping @Sendable (Data?, String?) -> Void) {
    worker.async { [self] in
      do {
        let connection = try JSONDecoder().decode(EmulatorNativeConnection.self, from: native)
        try reply(JSONEncoder().encode(host.controls(serial: serial, native: connection, display: display)), nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  func control(
    _ serial: String, request: Data, display: any EmulatorDisplayProvider,
    reply: @escaping @Sendable (Data?, String?) -> Void
  ) {
    worker.async { [self] in
      do {
        let command = try JSONDecoder().decode(EmulatorControlRequest.self, from: request)
        try host.control(
          serial: serial, avdPath: command.avdPath, action: command.action.rawValue, native: command.native, display: display
        )
        reply(Data(), nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }

  private func perform(
    on queue: DispatchQueue? = nil,
    reply: @escaping @Sendable (Data?, String?) -> Void,
    action: @escaping @Sendable () throws -> some Encodable & Sendable
  ) {
    (queue ?? worker).async {
      do {
        try reply(JSONEncoder().encode(action()), nil)
      } catch {
        reply(nil, error.localizedDescription)
      }
    }
  }
}

let service = AndroidHostService()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
