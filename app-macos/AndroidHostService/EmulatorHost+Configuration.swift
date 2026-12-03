import CryptoKit
import Foundation

extension EmulatorSDK {
  func defaults(profileID: String, imageID: String) throws -> EmulatorSettings {
    let image = try installedImage(imageID)
    let config = try withGeneratedAVD(profileID: profileID, image: image) { $0.config }
    var settings = EmulatorSettings(properties: config, title: "")
    if (Double(settings.storageGB) ?? 0) < Double(image.minimumStorageGB) {
      settings.storageGB = String(image.minimumStorageGB)
    }
    return settings
  }

  func webcams() throws -> [EmulatorWebcam] {
    let root = try root()
    let command = EmulatorCommand(
      executable: root.appendingPathComponent("emulator/emulator"), arguments: ["-webcam-list"],
      environment: environment(for: root), checkCancellation: checkCancellation
    )
    return try EmulatorWebcam.parse(command.run())
  }

  func prepareProfile(_ id: String, for configuration: EmulatorConfiguration) throws -> EmulatorProfileUpdate {
    guard let imageID = configuration.image?.id else {
      throw AndroidHostServiceError(message: "The SDK could not identify this emulator’s system image.")
    }
    let image = try installedImage(imageID)
    guard let profile = try profiles(for: image, replacing: true).first(where: { $0.id == id }) else {
      throw AndroidHostServiceError(message: "Choose a hardware profile compatible with this emulator’s system image.")
    }
    let (hardware, boot) = try withGeneratedAVD(profileID: id, image: image, details: profile.details) {
      ($0.config, $0.boot)
    }
    let skins = try root().appendingPathComponent("skins")
    let skin = profile.details?.skin.map { skins.appendingPathComponent($0) }
    let availableSkin = skin.flatMap { FileManager.default.isReadableFile(atPath: $0.appendingPathComponent("layout").path) ? $0 : nil }
    var bootChanges = boot
    let wearKeys = profile.family == .wear ? ["ro.emulator.circular"] : []
    for name in (configuration.details?.bootPropertyNames ?? []) + wearKeys where boot[name] == nil {
      bootChanges[name] = ""
    }
    // A legacy AVD may refer to a profile the current SDK no longer ships.
    let previous = configuration
      .details == nil ? nil : try? withGeneratedAVD(profileID: configuration.profileID, image: image) { $0.config }
    try checkCancellation()
    return EmulatorProfileUpdate(
      revision: configuration.revision, previous: previous, hardware: hardware, bootChanges: bootChanges, skin: availableSkin
    )
  }

  private struct GeneratedAVD {
    let folder: URL
    let text: String
    let config: [String: String]
    let boot: [String: String]

    /// Keep the SDK's absolute and relative paths when moving the AVD up out of staging.
    func removingStagingDirectory(from text: String) -> String {
      let staging = folder.deletingLastPathComponent().lastPathComponent
      return text.replacingOccurrences(of: staging + "/", with: "")
    }
  }

  /// avdmanager resolves the hardware settings when it creates an AVD. Stage it outside SDK discovery.
  private func withGeneratedAVD<Result>(
    name: String = "Profile", profileID: String, image: EmulatorSystemImage, details: EmulatorProfileDetails? = nil,
    in parent: URL = FileManager.default.temporaryDirectory, use: (GeneratedAVD) throws -> Result
  ) throws -> Result {
    guard !profileID.isEmpty, !profileID.hasPrefix("-"), profileID.rangeOfCharacter(from: .controlCharacters) == nil else {
      throw AndroidHostServiceError(message: "Choose an SDK hardware profile.")
    }
    let staging = parent.appendingPathComponent(".snapo-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: staging) }
    let folder = staging.appendingPathComponent(name + ".avd")
    _ = try avdManager(
      ["create", "avd", "--name", name, "--package", image.id, "--device", profileID, "--path", folder.path],
      avdDirectory: staging
    ).run(timeout: 20)
    let text = try readPropertiesFile(folder.appendingPathComponent("config.ini").path)
    let config = ManagedEmulator.properties(text)
    let boot = try ManagedEmulator.properties(readBootProperties(folder.appendingPathComponent("boot.prop").path) ?? "")
    guard config["abi.type"] == image.abi, try configuredImage(config)?.id == image.id,
          config["hw.device.name"] == profileID,
          (config["hw.lcd.width"].flatMap(Int.init) ?? 0) > 0,
          (config["hw.lcd.height"].flatMap(Int.init) ?? 0) > 0,
          (details?.bootPropertyNames ?? []).allSatisfy({ boot[$0] != nil }) else {
      throw AndroidHostServiceError(message: "avdmanager returned an incomplete configuration. Try creating the emulator again.")
    }
    return try use(GeneratedAVD(folder: folder, text: text, config: config, boot: boot))
  }

  func create(_ request: EmulatorCreation) throws -> ManagedEmulator {
    let image = try installedImage(request.imageID)
    if let message = request.settings.validationError(image: image) { throw AndroidHostServiceError(message: message) }
    let manager = FileManager.default
    let name = request.settings.avdName
    let folder = avdHome.appendingPathComponent(name + ".avd")
    let index = avdHome.appendingPathComponent(name + ".ini")
    guard !manager.fileExists(atPath: folder.path), !manager.fileExists(atPath: index.path) else {
      throw AndroidHostServiceError(message: "An emulator named “\(name)” already exists. Choose another name.")
    }
    guard let profile = try profiles(for: image, replacing: false).first(where: { $0.id == request.profileID }) else {
      throw AndroidHostServiceError(message: "Choose a hardware profile that supports the selected system image.")
    }

    try manager.createDirectory(at: avdHome, withIntermediateDirectories: true)
    return try withGeneratedAVD(name: name, profileID: profile.id, image: image, details: profile.details, in: avdHome) { staged in
      let stagedIndex = staged.folder.deletingLastPathComponent().appendingPathComponent(index.lastPathComponent)
      let indexText = try staged.removingStagingDirectory(from: readPropertiesFile(stagedIndex.path))
      let paths = ManagedEmulator.properties(indexText)
      guard let target = paths["target"], !target.isEmpty, let path = paths["path"],
            URL(fileURLWithPath: path).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path else {
        throw AndroidHostServiceError(message: "avdmanager returned an incomplete configuration. Try creating the emulator again.")
      }
      try indexText.write(to: stagedIndex, atomically: true, encoding: .utf8)
      let config = EmulatorSettings.replacingProperties(
        in: staged.removingStagingDirectory(from: staged.text),
        with: request.settings.changes()
      )
      try config.write(to: staged.folder.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
      try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: staged.folder.path)
      try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagedIndex.path)
      try checkCancellation()
      try Self.publish(staged.folder, to: folder)
      do {
        // The SDK discovers the new AVD through its index.
        try Self.publish(stagedIndex, to: index)
      } catch {
        try manager.removeItem(at: folder)
        throw error
      }
      return ManagedEmulator(folder: folder, name: name, target: target, config: ManagedEmulator.properties(config))
    }
  }

  private static func publish(_ source: URL, to destination: URL) throws {
    // Another SDK client can create the same name after our initial check.
    guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
      if errno == EEXIST {
        throw AndroidHostServiceError(message: "An emulator with this name already exists. Choose another name.")
      }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }
}

private extension EmulatorDisplayLayout {
  init(hardware: [String: String]) {
    let hasPostures = ["hw.sensor.hinge", "hw.sensor.roll"].contains { EmulatorSettings.enabled(hardware[$0]) }
    self.init(profileID: hardware["hw.device.name"] ?? "", hasPostures: hasPostures)
  }
}

struct EmulatorProfileUpdate {
  let revision: Data
  let previous: [String: String]?
  let hardware: [String: String]
  let bootChanges: [String: String]
  let skin: URL?

  /// Geometry and posture must describe one device. Drop features (such as hinges) absent from the new profile.
  private func replaces(_ key: String, value: String?) -> Bool {
    switch key {
    case "hw.lcd.width", "hw.lcd.height", "hw.lcd.density", "hw.lcd.circular", "hw.lcd.transparent",
         "hw.mainKeys", "hw.trackBall", "hw.dPad", "display.settings.xml":
      return true
    case "hw.ramSize", "hw.cpu.ncore", "hw.keyboard", "hw.gpu.mode", "hw.gpu.enabled", "hw.camera.front", "hw.camera.back":
      return false
    case "vm.heapSize":
      return value == nil || value.map(EmulatorSettings.megabytes) == previous?[key].map(EmulatorSettings.megabytes)
    default: break
    }
    let geometry = ["hw.device.", "hw.displayRegion.", "hw.sensor.", "hw.resizable.", "hw.display6.", "hw.display7."]
    if geometry.contains(where: key.hasPrefix) { return true }
    // Other hardware values follow the profile when the user kept the original SDK default.
    guard key.hasPrefix("hw."), let previous, previous[key] != hardware[key] else { return false }
    return value == nil || value == previous[key]
  }

  func applying(to current: [String: String], settings: EmulatorSettings, changes: inout [String: String]) {
    for key in Set(current.keys).union(hardware.keys) where current[key] != hardware[key] && replaces(key, value: current[key]) {
      changes[key] = hardware[key] ?? ""
    }
    if settings.memoryMB.isEmpty { changes["hw.ramSize"] = hardware["hw.ramSize"] ?? "" }
    if settings.cores.isEmpty { changes["hw.cpu.ncore"] = hardware["hw.cpu.ncore"] ?? "" }
    if changes["disk.dataPartition.size"] == "" { changes["disk.dataPartition.size"] = hardware["disk.dataPartition.size"] ?? "" }
    for camera in EmulatorCamera.allCases where settings.cameras[camera] == nil {
      changes[camera.key] = hardware[camera.key] ?? ""
    }
    if bootChanges["ro.emulator.circular"] == "true" { changes["hw.lcd.circular"] = "true" }
    // Studio can store a device frame and a backup frame. Both encode the old display dimensions.
    if current["skin.name"] != nil || current["skin.path"] != nil, current["skin.name"] != "_no_skin" {
      changes["skin.name"] = skin?.lastPathComponent ?? hardware["skin.name"] ?? ""
      changes["skin.path"] = skin?.path ?? hardware["skin.path"] ?? ""
    }
    if current["skin.path.backup"] != nil { changes["skin.path.backup"] = skin?.path ?? "" }
  }
}

private func fileError() -> POSIXError {
  POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

private func openAVDFile(_ name: String, in directory: Int32) throws -> FileHandle {
  let flags = directory == AT_FDCWD ? O_NOFOLLOW : O_NOFOLLOW_ANY | O_RESOLVE_BENEATH
  let descriptor = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NONBLOCK | flags)
  guard descriptor >= 0 else { throw fileError() }
  let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  var info = stat()
  guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
    throw AndroidHostServiceError(message: "The emulator’s \(URL(fileURLWithPath: name).lastPathComponent) must be a regular file.")
  }
  return handle
}

private func readPropertiesFile(_ name: String, in directory: Int32 = AT_FDCWD) throws -> String {
  let file = try openAVDFile(name, in: directory)
  guard let text = try String(data: file.readToEnd() ?? Data(), encoding: .utf8) else {
    throw CocoaError(.fileReadInapplicableStringEncoding)
  }
  return text
}

private func readBootProperties(_ name: String, in directory: Int32 = AT_FDCWD) throws -> String? {
  do {
    return try readPropertiesFile(name, in: directory)
  } catch let error as POSIXError where error.code == .ENOENT {
    return nil
  }
}

/// Use the opened directory for the lock, configuration files, and rollback even if its path moves.
private struct AVDDirectory {
  struct Update {
    let config: String
    var boot: (original: String?, updated: String)?
  }

  let folder: URL
  let handle: FileHandle
  private let identity: stat
  private let text: String
  let config: [String: String]

  init(_ device: ManagedEmulator) throws {
    folder = device.folder
    let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard descriptor >= 0 else { throw fileError() }
    handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw fileError() }
    identity = info
    text = try readPropertiesFile("config.ini", in: descriptor)
    config = ManagedEmulator.properties(text)
    // avdmanager --path accepts custom directory names. Its configuration identifies the system image.
    let knownConfig = config["avd.ini.displayname"] != nil || config.keys.contains { $0.hasPrefix("hw.") }
    guard config["image.sysdir.1"]?.isEmpty == false || (folder.pathExtension == "avd" && knownConfig) else {
      throw AndroidHostServiceError(message: "The AVD folder could not be verified. Reveal it in Finder to inspect it.")
    }
  }

  private var descriptor: Int32 {
    handle.fileDescriptor
  }

  var revision: Data {
    var digest = SHA256()
    digest.update(data: Data("\(identity.st_dev):\(identity.st_ino)\n".utf8))
    digest.update(data: Data(text.utf8))
    return Data(digest.finalize())
  }

  func isCurrent() throws -> Bool {
    var info = stat()
    guard lstat(folder.path, &info) == 0, identity.st_dev == info.st_dev, identity.st_ino == info.st_ino else { return false }
    return try text == readPropertiesFile("config.ini", in: descriptor)
  }

  func prepareUpdate(_ changes: [String: String], bootChanges: [String: String]?) throws -> Update {
    var update = Update(config: EmulatorSettings.replacingProperties(in: text, with: changes))
    if let bootChanges {
      let original = try readBootProperties("boot.prop", in: descriptor)
      let updated = EmulatorSettings.replacingProperties(in: original ?? "", with: bootChanges)
      if updated != (original ?? "") { update.boot = (original, updated) }
    }
    return update
  }

  func write(_ update: Update) throws {
    if let boot = update.boot { try replace("boot.prop", with: boot.updated) }
    do {
      try replace("config.ini", with: update.config)
    } catch {
      if let boot = update.boot {
        if let original = boot.original {
          try replace("boot.prop", with: original)
        } else if unlinkat(descriptor, "boot.prop", 0) != 0 {
          throw fileError()
        }
      }
      throw error
    }
  }

  private func replace(_ name: String, with contents: String) throws {
    var info = stat()
    let exists = fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0
    guard exists || errno == ENOENT else { throw fileError() }
    let temp = ".\(name)-\(UUID().uuidString)"
    let file = openat(descriptor, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard file >= 0 else { throw fileError() }
    defer { unlinkat(descriptor, temp, 0) }
    let writer = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    try writer.write(contentsOf: Data(contents.utf8))
    if exists {
      guard info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
      guard fchmod(file, info.st_mode & 0o777) == 0 else { throw fileError() }
    }
    try writer.close()
    guard renameat(descriptor, temp, descriptor, name) == 0 else { throw fileError() }
  }

  private var booted: [String: String] {
    (try? readPropertiesFile("hardware-qemu.ini", in: descriptor)).map(ManagedEmulator.properties) ?? [:]
  }

  func dataDisk() -> EmulatorConfiguration.DataDisk? {
    func disk(_ capacity: String?) -> EmulatorConfiguration.DataDisk {
      // Several edits can precede a boot. Use the hardware that last ran against the data partition.
      let hardware = booted
      let layout = EmulatorDisplayLayout(hardware: hardware["hw.device.name"] == nil ? config : hardware)
      return .init(layout: layout, capacityGB: capacity)
    }
    let path = config["disk.dataPartition.path"] ?? "<temp>"
    let name = path.isEmpty || path == "<temp>" ? "userdata-qemu.img" : path
    let data = URL(fileURLWithPath: name, relativeTo: folder).standardizedFileURL.path
    let prefix = folder.path + "/"
    // A disk outside the AVD can contain user data. Keep it locked and show its configured size.
    guard data.hasPrefix(prefix) else { return disk(nil) }
    let relative = String(data.dropFirst(prefix.count))
    for file in [relative + ".qcow2", relative] {
      do {
        let handle = try openAVDFile(file, in: descriptor)
        return disk(try? Self.capacity(handle))
      } catch let error as POSIXError where error.code == .ENOENT {
        continue
      } catch {
        return disk(nil)
      }
    }
    return nil
  }

  private static func capacity(_ file: FileHandle) throws -> String? {
    let header = try file.read(upToCount: 32) ?? Data()
    let size: UInt64
    if header.starts(with: [0x51, 0x46, 0x49, 0xFB]) {
      // Bytes 24–31 of a QCOW2 header give the virtual size without opening any backing files.
      guard header.count == 32 else { return nil }
      size = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: UInt64.self).bigEndian }
    } else {
      size = try file.seekToEnd()
    }
    guard size > 0, size <= Int.max else { return nil }
    let gb = EmulatorSettings.gigabytes(String(size))
    return gb == "0" ? nil : gb
  }
}

extension EmulatorHost {
  /// The console and PID files can disappear while the emulator still holds the snapshot lock.
  func instanceIsLocked(_ device: ManagedEmulator) -> Bool {
    let path = device.folder.appendingPathComponent("multiinstance.lock").path
    guard let file = try? openAVDFile(path, in: AT_FDCWD) else { return false }
    // Query a conflicting lock without taking one during discovery.
    var lock = flock()
    lock.l_type = Int16(F_WRLCK)
    return fcntl(file.fileDescriptor, F_GETLK, &lock) == 0 && lock.l_type != F_UNLCK
  }

  func configuration(_ id: String) throws -> EmulatorConfiguration {
    let device = try registeredDevice(id, serials: [])
    let files = try AVDDirectory(device)
    defer { try? files.handle.close() }
    let properties = files.config
    let profileID = properties["hw.device.name"] ?? ""
    let image = try sdk.configuredImage(properties)
    let description = image?.label(includeABI: true)
      ?? [device.platform, EmulatorSDK.tagLabel(properties), device.architecture].filter { !$0.isEmpty }.joined(separator: " · ")
    let root = try sdk.root()
    let details = profileID.isEmpty ? nil : sdk.profileDetails(imageDirectory: image?.directory(in: root))[profileID]
    return EmulatorConfiguration(
      revision: files.revision,
      profileID: profileID,
      details: details,
      dataDisk: files.dataDisk(),
      image: image,
      imageDescription: description,
      settings: EmulatorSettings(properties: properties, title: properties["avd.ini.displayname"] ?? device.title)
    )
  }

  func saveConfiguration(
    _ id: String, revision: Data, settings: EmulatorSettings, profile: EmulatorProfileUpdate? = nil, serials: [String]
  ) throws -> ManagedEmulator {
    var device = try registeredDevice(id, serials: serials)
    let inUse = AndroidHostServiceError(message: "Stop the emulator before saving changes.")
    guard device.isStopped else { throw inUse }
    let files = try AVDDirectory(device)
    defer { try? files.handle.close() }
    let conflict = AndroidHostServiceError(message: "The configuration changed while you were editing. Reopen the editor to load it again.")
    guard files.revision == revision, (profile?.revision ?? revision) == revision else { throw conflict }
    let lock = try files.lockForEdit()
    defer { close(lock) }
    let properties = files.config
    let original = EmulatorSettings(properties: properties, title: device.title)
    if let disk = files.dataDisk() {
      if settings.storageGB != original.storageGB {
        throw AndroidHostServiceError(message: "Internal storage is set on first boot. Create an emulator to use a different size.")
      }
      if let profile, !disk.layout.canChange(to: EmulatorDisplayLayout(hardware: profile.hardware)) {
        throw AndroidHostServiceError(message: "Create a new emulator to use this display layout.")
      }
    }
    let image = EmulatorSystemImage(directory: properties["image.sysdir.1"] ?? "")
    if let message = settings.validationError(original: original, image: image) { throw AndroidHostServiceError(message: message) }
    var changes = settings.changes(original: original)
    profile?.applying(to: properties, settings: settings, changes: &changes)
    let update = try files.prepareUpdate(changes, bootChanges: profile?.bootChanges)
    guard !hasLock(device) else { throw inUse }
    guard try files.isCurrent() else { throw conflict }
    if original.coldBoot, !settings.coldBoot { try files.invalidateStaleQuickBoot() }
    try files.write(update)
    device.title = settings.title
    return device
  }

  private func registeredDevice(_ id: String, serials: [String]) throws -> ManagedEmulator {
    guard let device = try snapshot(serials: serials).devices.first(where: { $0.id == id }) else {
      throw AndroidHostServiceError(message: "This emulator no longer exists. Refresh the list.")
    }
    return device
  }
}

private extension AVDDirectory {
  func invalidateStaleQuickBoot() throws {
    if let forced = booted["fastboot.forceColdBoot"], !EmulatorSettings.enabled(forced) { return }
    // Persistent Cold Boot skips snapshot saves. Resuming the old default_boot rolls back writes
    // to the data disk. Invalidate its descriptor before enabling Quick Boot, even across a failed start.
    let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY
    let directory = openat(descriptor, "snapshots/default_boot", flags | O_NOFOLLOW_ANY)
    guard directory >= 0 else {
      if errno == ENOENT { return }
      throw fileError()
    }
    defer { close(directory) }
    guard unlinkat(directory, "snapshot.pb", 0) == 0 || errno == ENOENT else {
      throw fileError()
    }
  }

  /// The emulator holds this lock throughout startup and shutdown, including while it saves a Quick Boot snapshot.
  func lockForEdit() throws -> Int32 {
    let file = openat(descriptor, "multiinstance.lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard file >= 0 else { throw fileError() }
    var info = stat()
    guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, flock(file, LOCK_EX | LOCK_NB) == 0 else {
      close(file)
      throw AndroidHostServiceError(message: "The emulator is in use. Wait for it to stop before saving.")
    }
    return file
  }
}
