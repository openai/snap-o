import Foundation

private let packagePath = "system-images/android-36/google_apis/arm64-v8a"

private extension HostFixture {
  func tool(_ name: String, script: String) throws {
    let path = "sdk/cmdline-tools/12.0/bin/" + name
    try write(path, "#!/bin/sh\nset -eu\n" + script + "\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent(path).path)
  }
}

private func readsSDKProfileDetails(_ fixture: HostFixture) throws {
  try fixture.tool("avdmanager", script: "exit 0")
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

func runEmulatorSDKTests() throws {
  for test in [
    readsSDKProfileDetails, resolvesSDKDirectoryOverrides
  ] {
    let fixture = try HostFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try test(fixture)
  }
  print("Emulator SDK tests passed (profiles)")
}
