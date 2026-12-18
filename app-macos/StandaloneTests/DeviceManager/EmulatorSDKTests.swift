import Foundation
import Synchronization

private let imageID = "system-images;android-36;google_apis;arm64-v8a"
private let packagePath = "system-images/android-36/google_apis/arm64-v8a"

private extension HostFixture {
  func readAVD(_ path: String) throws -> String {
    try String(contentsOf: avd.appendingPathComponent(path), encoding: .utf8)
  }

  func tool(_ name: String, script: String) throws {
    let path = "sdk/cmdline-tools/12.0/bin/" + name
    try write(path, "#!/bin/sh\nset -eu\n" + script + "\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent(path).path)
  }

  func configureAVDManager(fail: Bool = false, producedProfile: String = "Test Profile") throws {
    try write("sdk/\(packagePath)/system.img", "fixture")
    try tool("avdmanager", script: """
    if [ "$1 $2" = "list device" ]; then
      printf 'id: 4 or "Test Profile"\\n    Name: Test Profile\\n'
      exit
    fi
    test "$1 $2 $3" = "create avd --name"
    test "$5 $6" = "--package \(imageID)"
    test "$7 $8" = "--device Test Profile"
    test "$9" = "--path"
    folder=${10}
    test "$folder" = "$ANDROID_AVD_HOME/$4.avd"
    mkdir "$folder"
    relative="avd/${ANDROID_AVD_HOME##*/}/$4.avd"
    printf 'target=android-36\\npath=%s\\npath.rel=%s\\n' "$folder" "$relative" > "$ANDROID_AVD_HOME/$4.ini"
    \(fail ? "echo 'creation failed' >&2; exit 1" : "")
    cat > "$folder/config.ini" <<'EOF'
    abi.type=arm64-v8a
    hw.ramSize=3G
    hw.cpu.ncore=2
    disk.dataPartition.size=6G
    hw.device.name=\(producedProfile)
    hw.device.hash2=MD5:test
    hw.lcd.width=1200
    hw.lcd.height=2400
    hw.lcd.density=420
    hw.sensor.hinge=no
    image.sysdir.1=\(packagePath)/
    EOF
    """)
  }

  func configureInstaller(_ install: String) throws {
    try tool("avdmanager", script: "exit 1")
    try tool("java", script: """
    while [ "$#" -gt 2 ]; do shift; done
    destination="$ANDROID_HOME/\(packagePath)"
    test "$1" = "install"
    test "$2" = "\(imageID)"
    \(install)
    echo '{"installed":true}'
    """)
  }

  var installed: Bool {
    FileManager.default.fileExists(atPath: root.appendingPathComponent("sdk/\(packagePath)/system.img").path)
  }

  func savedFiles() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: avd.deletingLastPathComponent().path).sorted()
  }

  func request(name: String) -> EmulatorCreation {
    var settings = EmulatorSettings(name: name)
    settings.cores = "6"
    return EmulatorCreation(profileID: "Test Profile", imageID: imageID, settings: settings)
  }

  func existingProfile() throws -> (EmulatorHost, EmulatorConfiguration) {
    try configureAVDManager()
    try write("sdk/\(packagePath)/source.properties", "AndroidVersion.ApiLevel=36\nSystemImage.TagId=google_apis")
    try write(".android/devices.xml", """
    <devices><device>
      <name>Test Profile</name>
      <hardware><screen>
        <dimensions><x-dimension>1200</x-dimension><y-dimension>2400</y-dimension></dimensions>
      </screen></hardware>
      <software><api-level>35-</api-level></software>
    </device></devices>
    """)
    try write("avds/Test.avd/config.ini", """
    # Test device
    avd.ini.displayname=Original
    image.sysdir.1=\(root.path)/sdk/\(packagePath)/
    hw.device.name=Retired Profile
    hw.device.hash=obsolete
    hw.sensor.hinge=yes
    hw.sensor.hinge.areas=10-0-0-10
    hw.resizable.configs=phone,tablet
    hw.lcd.width=600
    hw.lcd.height=800
    hw.ramSize=2G
    hw.cpu.ncore=6
    hw.gpu.enabled=yes
    hw.gpu.mode=host
    hw.keyboard=yes
    skin.name=old
    skin.path.backup=old
    disk.dataPartition.size=8G
    custom = test value
    """)
    let host = host()
    return try (host, host.configuration(avd.path))
  }
}

private func createsAVDWithProfileAndOverrides(_ fixture: HostFixture) throws {
  try fixture.configureAVDManager()
  let sdk = fixture.host().sdk
  let defaults = try sdk.defaults(profileID: "Test Profile", imageID: imageID)
  try expect(defaults.memoryMB == "3072" && defaults.cores == "2", "Use actual SDK defaults from the profile")
  try expect(defaults.storageGB == "6", "Read the SDK data partition size")
  let request = fixture.request(name: "Café Test")
  var settings = request.settings
  settings.storageGB = "10"
  settings.cameras = [.front: "emulated", .back: "virtualscene"]
  settings.coldBoot = true
  let device = try sdk.create(EmulatorCreation(profileID: request.profileID, imageID: imageID, settings: settings))
  let url = URL(fileURLWithPath: device.id)
  let config = try ManagedEmulator.properties(String(contentsOf: url.appendingPathComponent("config.ini"), encoding: .utf8))
  try expect(config["hw.device.name"] == "Test Profile", "Keep the selected hardware profile")
  try expect(config["disk.dataPartition.size"] == "10G", "Use the requested internal storage")
  try expect(config["hw.camera.front"] == "emulated" && config["hw.camera.back"] == "virtualscene", "Apply both camera sources")
  try expect(config["fastboot.forceColdBoot"] == "yes" && config["fastboot.forceFastBoot"] == "no", "Apply the startup preference")
  try expect(config["hw.ramSize"] == "3G" && config["hw.cpu.ncore"] == "6", "Apply only user overrides to SDK resource defaults")
  try expect(config["avd.ini.displayname"] == "Café Test" && device.avdName == "Cafe_Test", "Keep the display name separate from the ID")
  let indexURL = sdk.avdHome.appendingPathComponent("Cafe_Test.ini")
  for (file, mode) in [(url, 0o700), (indexURL, 0o600)] {
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    try expect(attributes[.posixPermissions] as? Int == mode, "Keep the new AVD private to its owner")
  }
  let index = try ManagedEmulator.properties(String(contentsOf: indexURL, encoding: .utf8))
  try expect(index["path"] == sdk.avdHome.appendingPathComponent("Cafe_Test.avd").path, "Publish the final folder in the AVD index")
  try expect(index["path.rel"] == "avd/Cafe_Test.avd", "Preserve the SDK’s relative path after moving out of staging")
  try expect(try fixture.savedFiles() == ["Cafe_Test.avd", "Cafe_Test.ini", "Test.avd", "Test.ini"], "Only publish the completed AVD")
}

private func readsSDKProfileDetails(_ fixture: HostFixture) throws {
  try fixture.configureAVDManager()
  let directory = "sdk/" + packagePath
  try fixture.write(directory + "/devices.xml", """
  <?xml version="1.0"?>
  <d:devices xmlns:d="urn:test:old">
    <d:device>
      <d:name>Test Tablet</d:name>
      <d:hardware><d:screen>
        <d:diagonal-length>8</d:diagonal-length>
        <d:pixel-density>xhdpi</d:pixel-density>
        <d:dimensions><d:x-dimension>1600</d:x-dimension><d:y-dimension>2560</d:y-dimension></d:dimensions>
      </d:screen></d:hardware>
      <d:software><d:api-level>24-</d:api-level></d:software>
    </d:device>
  </d:devices>
  <?xml version="1.0" encoding="UTF-8"?>
  <devices xmlns="urn:test:new">
    <device>
      <id>test_foldable</id><name>Test Foldable</name>
      <playstore-enabled>true</playstore-enabled>
      <hardware><screen>
        <diagonal-length>7.6</diagonal-length>
        <pixel-density>420dpi</pixel-density>
        <dimensions><x-dimension>1768</x-dimension><y-dimension>2208</y-dimension></dimensions>
        <foldable-region/>
      </screen><camera><location>back</location></camera></hardware>
      <software><api-level>30-33</api-level></software><software><api-level>36</api-level></software>
    </device>
  </devices>
  """)
  let profiles = fixture.host().sdk.profileDetails(imageDirectory: fixture.root.appendingPathComponent(directory))
  try expect(profiles["Test Tablet"] == EmulatorProfileDetails(
    name: "Test Tablet",
    diagonal: 8, width: 1600, height: 2560, density: 320, apiLevels: [24 ... Int.max],
    isTablet: true, supportsPlayStore: false
  ), "Read older profiles by name and translate the SDK density")
  try expect(profiles["test_foldable"] == EmulatorProfileDetails(
    name: "Test Foldable",
    diagonal: 7.6, width: 1768, height: 2208, density: 420, apiLevels: [30 ... 33, 36 ... 36],
    isTablet: false, supportsPlayStore: true, hasPostures: true, cameras: [.back]
  ), "Read multiple SDK profile files and match newer profiles by ID")
}

private func rejectsDuplicateName(_ fixture: HostFixture) throws {
  try fixture.configureAVDManager()
  try expectFailure("already exists") { _ = try fixture.host().sdk.create(fixture.request(name: "Test")) }
  try expect(try fixture.savedFiles() == ["Test.avd", "Test.ini"], "Do not publish the duplicate")
  try expect(try fixture.readAVD("config.ini") == "avd.ini.displayname=Test\n", "Preserve the existing AVD")
}

private func resolvesSDKDirectoryOverrides(_ fixture: HostFixture) throws {
  var environment: [String: String] = [:]
  for (key, suffix) in [
    ("ANDROID_SDK_HOME", ".android/avd"), ("ANDROID_USER_HOME", "avd"), ("ANDROID_EMULATOR_HOME", "avd"), ("ANDROID_AVD_HOME", "")
  ] {
    let root = fixture.root.appendingPathComponent(key)
    environment[key] = root.path
    let location = root.appendingPathComponent(suffix).path
    let sdk = EmulatorSDK(home: fixture.root, environment: environment)
    try expect(sdk.avdHome.path == location, "\(key) should determine where AVDs are created")
    try expect(sdk.environment(for: fixture.root)["ANDROID_AVD_HOME"] == location, "Discover and start AVDs in the same directory")
  }
}

private func cleansUpFailedCreation(_ fixture: HostFixture) throws {
  try fixture.configureAVDManager(fail: true)
  try expectFailure("creation failed") { _ = try fixture.host().sdk.create(fixture.request(name: "New")) }
  try expect(try fixture.savedFiles() == ["Test.avd", "Test.ini"], "Remove staged files when the SDK fails")
}

private func rejectsIncorrectGeneratedProfile(_ fixture: HostFixture) throws {
  try fixture.configureAVDManager(producedProfile: "Other Profile")
  try expectFailure("incomplete configuration") { _ = try fixture.host().sdk.create(fixture.request(name: "New")) }
  try expect(try fixture.savedFiles() == ["Test.avd", "Test.ini"], "Publish only the requested profile")
}

private func editPreservesUnrelatedFiles(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let text = "# preserve\r\nhw.ramSize=3G\r\nhw.keyboard=no\r\n"
  try fixture.write("avds/Test.avd/config.ini", text)
  let config = try host.configuration(fixture.avd.path)
  var settings = config.settings
  settings.name = "Updated"
  let device = try host.saveConfiguration(fixture.avd.path, revision: config.revision, settings: settings, serials: [])
  try expect(try host.snapshot(serials: []).devices == [device] && device.title == "Updated", "Immediately rediscover the edited device")
  try expect(try fixture.readAVD("config.ini") == text + "avd.ini.displayname=Updated\r\n", "Edit only the display name")
  try expect(try fixture.readAVD("disk.img") == "saved data", "Keep user data")
}

private func replacesRetiredProfileWithoutRecreatingAVD(_ fixture: HostFixture) throws {
  let (host, config) = try fixture.existingProfile()
  let update = try host.sdk.prepareProfile("Test Profile", for: config)
  var settings = config.settings
  settings.memoryMB = ""
  let saved = try host.saveConfiguration(fixture.avd.path, revision: config.revision, settings: settings, profile: update, serials: [])
  try expect(saved.avdName == "Test" && saved.title == "Original", "Preserve the AVD identifier and display name")
  let text = try fixture.readAVD("config.ini")
  let props = ManagedEmulator.properties(text)
  try expect(props["hw.device.name"] == "Test Profile" && props["hw.device.hash2"] == "MD5:test", "Use the SDK profile identity")
  try expect(props["hw.lcd.width"] == "1200" && props["hw.lcd.height"] == "2400" && props["hw.lcd.density"] == "420", "Use the new screen")
  try expect(props["hw.sensor.hinge"] == "no", "Use the new hinge setting")
  for key in ["hw.device.hash", "hw.sensor.hinge.areas", "hw.resizable.configs", "skin.name", "skin.path.backup"] {
    try expect(props[key] == nil, "Remove obsolete profile key \(key)")
  }
  let current = try host.configuration(saved.id)
  settings.memoryMB = "3072"
  try expect(current.settings == settings, "Use the new RAM default and keep the CPU, graphics and keyboard overrides")
  try expect(props["image.sysdir.1"] == fixture.root.path + "/sdk/\(packagePath)/", "Preserve the absolute image path")
  try expect(props["disk.dataPartition.size"] == "8G" && text.contains("custom = test value"), "Keep unrelated properties")
  try expect(try fixture.readAVD("disk.img") == "saved data", "Keep the user disk")
}

private func checksCompatibilityAgainOnSave(_ fixture: HostFixture) throws {
  let (host, config) = try fixture.existingProfile()
  let image = try host.sdk.installedImage(imageID)
  try expect(try host.sdk.profiles(for: image, replacing: true).map(\.id) == ["Test Profile"], "Offer the compatible profile")
  try fixture.write("sdk/\(packagePath)/package.xml", """
  <repository><localPackage><type-details>
    <api-level>36.1</api-level><tag><id>google_apis</id></tag><tag><id>tablet</id></tag>
  </type-details><display-name>Google APIs Tablet ARM 64 v8a System Image</display-name></localPackage></repository>
  """)
  try expectFailure("compatible") { _ = try host.sdk.prepareProfile("Test Profile", for: config) }
  let current = try host.configuration(fixture.avd.path)
  try expect(current.revision == config.revision, "Keep the original configuration")
  try expect(current.imageDescription == "API 36 · Google APIs · Tablet · arm64-v8a", "Show the installed package's variant in the editor")
}

private func checksEmulatorLockAfterPreparingProfile(_ fixture: HostFixture) throws {
  let (host, config) = try fixture.existingProfile()
  let update = try host.sdk.prepareProfile("Test Profile", for: config)
  let lock = open(fixture.avd.appendingPathComponent("multiinstance.lock").path, O_CREAT | O_RDWR, 0o600)
  defer { close(lock) }
  try expect(lock >= 0 && flock(lock, LOCK_SH | LOCK_NB) == 0, "Simulate the SDK opening the emulator")
  try expectFailure("Stop the emulator") {
    _ = try host.saveConfiguration(fixture.avd.path, revision: config.revision, settings: config.settings, profile: update, serials: [])
  }
  try expect(try host.configuration(fixture.avd.path).revision == config.revision, "Do not edit a starting emulator")
}

private func checksDisplayLayoutOnSave(_ fixture: HostFixture) throws {
  let (host, config) = try fixture.existingProfile()
  let id = fixture.avd.path
  try expect(config.dataDisk == nil, "Allow a different layout before the SDK creates the data partition")
  let update = try host.sdk.prepareProfile("Test Profile", for: config)
  try fixture.write("avds/Test.avd/hardware-qemu.ini", "hw.device.name=pixel_fold\nhw.sensor.hinge=true\n")
  try fixture.write("avds/Test.avd/userdata-qemu.img", "initialized")
  let current = try host.configuration(id)
  try expect(current.dataDisk?.layout == .dualScreen, "Use the layout that last booted against the disk")
  try expectFailure("new emulator") {
    _ = try host.saveConfiguration(id, revision: config.revision, settings: config.settings, profile: update, serials: [])
  }
  try expect(try host.configuration(id).revision == config.revision, "Keep the layout if the disk needs it")
}

private func checksForADataDiskWhenSavingStorage(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let id = fixture.avd.path
  let config = try host.configuration(id)
  var settings = config.settings
  settings.storageGB = "8"
  _ = try host.saveConfiguration(id, revision: config.revision, settings: settings, serials: [])
  let beforeBoot = try host.configuration(id)
  try expect(beforeBoot.settings.storageGB == "8", "Apply a storage edit before the disk exists")
  // A concurrent first boot can create the disk without changing config.ini.
  try fixture.write("avds/Test.avd/userdata-qemu.img.qcow2", "user data")
  settings.storageGB = "12"
  try expectFailure("first boot") { _ = try host.saveConfiguration(id, revision: beforeBoot.revision, settings: settings, serials: []) }
  settings = beforeBoot.settings
  settings.coldBoot = true
  settings.cameras[.front] = "emulated"
  _ = try host.saveConfiguration(id, revision: beforeBoot.revision, settings: settings, serials: [])
  try expect(try host.configuration(id).settings == settings, "Edit cameras and startup independently of storage")
}

private func preventsResumingASnapshotThatPredatesAColdBoot(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let folder = "avds/Test.avd"
  let snapshot = "snapshots/default_boot/snapshot.pb"
  let named = "snapshots/test/snapshot.pb"
  let data = "userdata-qemu.img.qcow2"
  for file in [snapshot, named, data] {
    try fixture.write("\(folder)/\(file)", file)
  }
  func changeStartup(cold: Bool) throws {
    let config = try host.configuration(fixture.avd.path)
    var settings = config.settings
    settings.coldBoot = cold
    _ = try host.saveConfiguration(fixture.avd.path, revision: config.revision, settings: settings, serials: [])
  }
  let path = fixture.avd.appendingPathComponent(snapshot).path
  try fixture.write("\(folder)/hardware-qemu.ini", "fastboot.forceColdBoot=false")
  try changeStartup(cold: true)
  try changeStartup(cold: false)
  try expect(FileManager.default.fileExists(atPath: path), "Keep the snapshot when the emulator never started in Cold Boot mode")
  try changeStartup(cold: true)
  try fixture.write("\(folder)/hardware-qemu.ini", "fastboot.forceColdBoot=true")
  try changeStartup(cold: false)
  try expect(!FileManager.default.fileExists(atPath: path), "Invalidate the automatic snapshot after a persistent cold boot")
  for file in [named, data] {
    try expect(try fixture.readAVD(file) == file, "Keep \(file)")
  }
}

private func skipsOnlyTheSnapshotWithTheOldProfile(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let snapshot = "avds/Test.avd/snapshots/default_boot/hardware.ini"
  try fixture.write("avds/Test.avd/config.ini", "hw.device.name=tablet")
  try fixture.write(snapshot, "hw.device.name=phone")
  try expect(host.snapshotProfileChanged(in: fixture.avd), "Cold boot after changing the profile")
  try fixture.write(snapshot, "hw.device.name=tablet")
  try expect(!host.snapshotProfileChanged(in: fixture.avd), "Resume Quick Boot once the emulator has saved the new profile")
  try fixture.write(snapshot, "hw.lcd.width=1200")
  try expect(!host.snapshotProfileChanged(in: fixture.avd), "Let the SDK validate snapshots without a profile ID")
}

private func restoresBootPropertiesIfSavingFails(_ fixture: HostFixture) throws {
  let (host, config) = try fixture.existingProfile()
  let original = "# custom\nro.emulator.circular=true\n"
  try fixture.write("avds/Test.avd/boot.prop", original)
  let update = EmulatorProfileUpdate(
    revision: config.revision, previous: nil, hardware: ["hw.device.name": "square"],
    bootChanges: ["ro.emulator.circular": ""], skin: nil
  )
  let file = fixture.avd.appendingPathComponent("config.ini").path
  try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file)
  defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file) }
  do {
    _ = try host.saveConfiguration(fixture.avd.path, revision: config.revision, settings: config.settings, profile: update, serials: [])
    throw AndroidHostServiceError(message: "Should have refused to overwrite an immutable configuration")
  } catch is POSIXError {
    try expect(try fixture.readAVD("boot.prop") == original, "Roll back the watch shape when the config file cannot be replaced")
  }
}

private func bindsEditsToTheRegisteredDirectory(_ fixture: HostFixture) throws {
  let folder = fixture.root.appendingPathComponent("elsewhere").resolvingSymlinksInPath()
  try fixture.write("avds/Test.ini", "path.rel=elsewhere\n")
  try fixture.write("elsewhere/config.ini", "unrelated=yes\n")
  let host = fixture.host()
  try expectFailure("could not be verified") { _ = try host.configuration(folder.path) }
  // An AVD created by avdmanager --path can live outside the default directory.
  try fixture.write("elsewhere/config.ini", "image.sysdir.1=\(packagePath)/\n")
  let current = try host.configuration(folder.path)
  let new = EmulatorSettings(name: "Renamed")
  _ = try host.saveConfiguration(folder.path, revision: current.revision, settings: new, serials: [])
  let edited = try host.configuration(folder.path)
  try expect(edited.settings.name == "Renamed", "Edit a registered AVD with a custom location")
  let old = fixture.root.appendingPathComponent("old")
  try FileManager.default.moveItem(at: folder, to: old)
  try FileManager.default.copyItem(at: old, to: folder)
  try expectFailure("configuration changed") {
    _ = try host.saveConfiguration(folder.path, revision: edited.revision, settings: current.settings, serials: [])
  }
}

private func readsCapacityOnlyInsideTheAVD(_ fixture: HostFixture) throws {
  let host = fixture.host()
  func disk() throws -> EmulatorConfiguration.DataDisk? {
    try host.configuration(fixture.avd.path).dataDisk
  }
  let data = fixture.avd.appendingPathComponent("userdata-qemu.img")
  try Data().write(to: data)
  let handle = try FileHandle(forWritingTo: data)
  try handle.truncate(atOffset: 1 << 30)
  try handle.close()
  try expect(try disk()?.capacityGB == "1", "Use the raw disk's logical size")
  let overlay = data.appendingPathExtension("qcow2")
  var header = Data(count: 32)
  header[0 ..< 4] = Data([0x51, 0x46, 0x49, 0xFB])
  header[7] = 3
  header[27] = 2
  try header.write(to: overlay)
  try expect(try disk()?.capacityGB == "8", "Use the QCOW2 virtual size when there is an overlay")
  let external = fixture.root.appendingPathComponent("external")
  try FileManager.default.moveItem(at: overlay, to: external)
  try FileManager.default.createSymbolicLink(at: overlay, withDestinationURL: external)
  try expect(try disk()?.capacityGB == nil, "Skip an external link")
  try fixture.write("avds/Test.avd/config.ini", "avd.ini.displayname=Test\ndisk.dataPartition.path=\(external.path)\n")
  let locked = try disk()
  try expect(locked != nil && locked?.capacityGB == nil, "Keep an external data disk locked and use the configured size")
}

private func rejectsExternalEdit(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let id = fixture.avd.path
  let config = try host.configuration(id)
  try fixture.write("avds/Test.avd/config.ini", "avd.ini.displayname=Changed\n")
  try expectFailure("configuration changed") {
    _ = try host.saveConfiguration(id, revision: config.revision, settings: EmulatorSettings(name: "Updated"), serials: [])
  }
  try expect(try host.configuration(id).settings.name == "Changed", "Keep the external edit")
}

private func refusesEditAfterStartup(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let id = fixture.avd.path
  let config = try host.configuration(id)
  try fixture.write("avds/Test.avd/hardware-qemu.ini.lock", "\(getpid())\0")
  try expectFailure("Stop the emulator") {
    _ = try host.saveConfiguration(id, revision: config.revision, settings: EmulatorSettings(name: "Updated"), serials: [])
  }
  try expect(try host.snapshot(serials: []).devices.first?.title == "Test", "Keep the active configuration")
}

private func draftSurvivesShutdown(_ fixture: HostFixture) throws {
  let host = fixture.host()
  let id = fixture.avd.path
  let serial = "emulator-5554"
  let lock = open(fixture.avd.appendingPathComponent("multiinstance.lock").path, O_CREAT | O_RDWR, 0o600)
  defer { close(lock) }
  try expect(lock >= 0 && flock(lock, LOCK_SH | LOCK_NB) == 0, "Simulate an emulator holding its lock")
  let device = try host.snapshot(serials: [serial]).devices[0]
  try expect(device.canEdit && device.canStop && !device.isStopped && !device.canDelete, "Allow opening the active emulator's editor")
  let config = try host.configuration(id)
  var draft = config.settings
  draft.name = "Updated"
  func save(_ serials: [String]) throws -> ManagedEmulator {
    try host.saveConfiguration(id, revision: config.revision, settings: draft, serials: serials)
  }
  try expectFailure("Stop the emulator") { _ = try save([serial]) }
  _ = try host.stop(id, serial: serial)
  let stopping = try host.snapshot(serials: []).devices[0]
  try expect(stopping.state == .stopping && !stopping.canStop, "Wait for the lock after the console disconnects")
  try expectFailure("Stop the emulator") { _ = try save([]) }
  try expect(try host.configuration(id).revision == config.revision, "Keep the original settings until Save")
  try expect(flock(lock, LOCK_UN) == 0, "Release the emulator lock")
  try expect(try host.snapshot(serials: []).devices[0].isStopped, "The stopped device is ready for Save")
  try expect(try save([]).title == draft.name, "Save the draft from the running emulator")
}

private func refusesUnknownDevice(_ fixture: HostFixture) throws {
  let id = fixture.root.appendingPathComponent("unlisted.avd").path
  try fixture.write("unlisted.avd/config.ini", "avd.ini.displayname=Unlisted\n")
  try expectFailure("no longer exists") { _ = try fixture.host().configuration(id) }
}

private final class Observer: NSObject, SystemImageInstallObserver {
  let terms = Mutex<[String]>([])
  let packages = Mutex<[SDKPackageChange]>([])
  let percent = Mutex<Int?>(nil)
  let accept: Bool
  let cancel: EmulatorSDK?

  init(accept: Bool = false, cancel: EmulatorSDK? = nil) {
    self.accept = accept
    self.cancel = cancel
  }

  func progress(_ value: Int) {
    percent.withLock { $0 = value }
  }

  func reviewPackages(_ data: Data, reply: @escaping @Sendable (Bool) -> Void) {
    guard let changes = try? JSONDecoder().decode([SDKPackageChange].self, from: data) else { return reply(false) }
    packages.withLock { $0 = changes }
    reply(accept)
  }

  func reviewLicense(_ text: String, reply: @escaping @Sendable (Bool) -> Void) {
    terms.withLock { $0.append(text) }
    if let cancel { cancel.cancel() } else { reply(accept) }
  }
}

private let writeInstalledImage = """
mkdir -p "$destination"
echo fixture > "$destination/system.img"
cat > "$destination/package.xml" <<'EOF'
<sdk:repository xmlns:sdk="urn:test">
  <localPackage path="\(imageID)">
    <type-details><api-level>36</api-level><abi>arm64-v8a</abi></type-details>
    <revision><major>1</major></revision>
    <display-name>Google APIs ARM 64 v8a System Image</display-name>
  </localPackage>
</sdk:repository>
EOF
"""

private let interactiveInstall = """
echo '{"progress":30}'
for term in First Second; do
  printf '%s\\n' '{"license":"'"$term"'\\nAccept? (y/N):\\nFinal terms"}'
  read -r response
  if [ "$response" != "y" ]; then echo '{"error":"The download was canceled."}'; exit; fi
done
\(writeInstalledImage)
"""

private func reviewsPackagesBeforeInstalling(_ fixture: HostFixture) throws {
  try fixture.configureInstaller("""
  emulator='{"id":"emulator","installedVersion":"1","version":"2","source":"dl.google.com"}'
  image='{"id":"\(imageID)","version":"1","source":"https://example.org/catalog","archive":"https://example.net/image.zip"}'
  printf '{"packages":[%s,%s]}\\n' "$emulator" "$image"
  read -r answer
  if [ "$answer" != "y" ]; then echo '{"error":"The download was canceled."}'; exit; fi
  \(writeInstalledImage)
  """)
  let sdk = fixture.host().sdk
  let observer = Observer()
  try expectFailure("canceled") { _ = try sdk.install(imageID, observer: observer) }
  let packages = observer.packages.withLock { $0 }
  try expect(packages.map(\.id) == ["emulator", imageID], "Show every package in the plan")
  try expect(packages[0].installedVersion == "1" && packages[0].version == "2", "Show the shared tool update")
  try expect(
    packages[1].source == "https://example.org/catalog" && packages[1].archive == "https://example.net/image.zip",
    "Show the repository and the separate download location"
  )
  try expect(!fixture.installed, "Cancel before installing")
  _ = try sdk.install(imageID, observer: Observer(accept: true))
  try expect(fixture.installed, "Install an approved plan")
}

private func verifiesDownloadWithoutRelaunchingInstaller(_ fixture: HostFixture) throws {
  try fixture.tool("replacement", script: #"touch "$ANDROID_HOME/relaunched""#)
  try fixture.configureInstaller("""
  \(writeInstalledImage)
  mv "${0%/*}/replacement" "$0"
  """)
  let sdk = fixture.host().sdk
  let installed = try sdk.install(imageID, observer: Observer())
  try expect(installed.isInstalled && installed.id == imageID && installed.name == "Google APIs", "Read the installed package from disk")
  let retry = try sdk.install(imageID, observer: Observer())
  try expect(retry == installed, "Reusing the installed image should return the same details")
  let marker = fixture.root.appendingPathComponent("sdk/relaunched")
  try expect(!FileManager.default.fileExists(atPath: marker.path), "Verification must not run a tool replaced by the download")
}

private func rejectsIncompleteDownloads() throws {
  for change in [
    #"rm "$destination/package.xml""#,
    #"echo '<repository>' > "$destination/package.xml""#,
    #"sed -i '' 's/android-36/android-35/' "$destination/package.xml""#,
    #"sed -i '' 's/<abi>arm64-v8a/<abi>x86_64/' "$destination/package.xml""#,
    #"rm "$destination/system.img""#,
    #": > "$destination/system.img""#,
    #"rm "$destination/system.img" && mkdir "$destination/system.img""#
  ] {
    let fixture = try HostFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try fixture.configureInstaller(writeInstalledImage + "\n" + change)
    try expectFailure("could not install") { _ = try fixture.host().sdk.install(imageID, observer: Observer()) }
  }
}

private func installRequiresEachLicense(_ fixture: HostFixture) throws {
  try fixture.configureInstaller(interactiveInstall)
  let observer = Observer(accept: true)
  let installed = try fixture.host().sdk.install(imageID, observer: observer)
  try expect(installed.id == imageID && installed.isInstalled, "Return the installed SDK package")
  try expect(observer.percent.withLock { $0 } == 30, "Report SDK progress before the prompt")
  let expected = ["First", "Second"].map { $0 + "\nAccept? (y/N):\nFinal terms" }
  try expect(observer.terms.withLock { $0 } == expected, "Show each complete license, including text after an embedded prompt")
  try expect(fixture.installed, "Install the selected image")
}

private func declinePreventsInstall(_ fixture: HostFixture) throws {
  try fixture.configureInstaller(interactiveInstall)
  try expectFailure("canceled") { _ = try fixture.host().sdk.install(imageID, observer: Observer()) }
  try expect(!fixture.installed, "Declining a license stops the download")
}

private func cancellationStopsPendingPrompt(_ fixture: HostFixture) throws {
  try fixture.configureInstaller(interactiveInstall)
  let sdk = fixture.host().sdk
  do {
    _ = try sdk.install(imageID, observer: Observer(cancel: sdk))
    throw AndroidHostServiceError(message: "A canceled command must fail")
  } catch is CancellationError {
    try expect(!fixture.installed, "Cancel without accepting the license")
  }
}

private func skippedInstallationFails(_ fixture: HostFixture) throws {
  try fixture.configureInstaller("exit 0")
  try expectFailure("could not install") { _ = try fixture.host().sdk.install(imageID, observer: Observer()) }
}

func runEmulatorSDKTests() throws {
  for test in [
    readsSDKProfileDetails, createsAVDWithProfileAndOverrides, resolvesSDKDirectoryOverrides,
    rejectsDuplicateName, cleansUpFailedCreation, rejectsIncorrectGeneratedProfile,
    editPreservesUnrelatedFiles, replacesRetiredProfileWithoutRecreatingAVD, checksCompatibilityAgainOnSave,
    checksEmulatorLockAfterPreparingProfile, checksDisplayLayoutOnSave, checksForADataDiskWhenSavingStorage,
    preventsResumingASnapshotThatPredatesAColdBoot, skipsOnlyTheSnapshotWithTheOldProfile, restoresBootPropertiesIfSavingFails,
    bindsEditsToTheRegisteredDirectory, readsCapacityOnlyInsideTheAVD, rejectsExternalEdit, refusesEditAfterStartup, refusesUnknownDevice,
    draftSurvivesShutdown, reviewsPackagesBeforeInstalling, verifiesDownloadWithoutRelaunchingInstaller,
    installRequiresEachLicense, declinePreventsInstall, cancellationStopsPendingPrompt, skippedInstallationFails
  ] {
    let fixture = try HostFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try test(fixture)
  }
  try rejectsIncompleteDownloads()
  print("Emulator SDK tests passed (creation, configuration and image installation)")
}
