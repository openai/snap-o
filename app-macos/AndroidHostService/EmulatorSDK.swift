import Foundation
import Synchronization

final class EmulatorSDK: Sendable {
  let home: URL
  let environment: [String: String]
  private let cancelled = Mutex(false)

  init(home: URL, environment: [String: String]) {
    self.home = home
    self.environment = environment
  }

  func cancel() {
    cancelled.withLock { $0 = true }
  }

  func checkCancellation() throws {
    if cancelled.withLock({ $0 }) { throw CancellationError() }
  }

  private func directory(_ variable: String) -> URL? {
    guard let path = environment[variable], !path.isEmpty else { return nil }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  var avdHome: URL {
    let emulatorHome = directory("ANDROID_EMULATOR_HOME") ?? androidHome
    return directory("ANDROID_AVD_HOME") ?? emulatorHome.appendingPathComponent("avd")
  }

  private var androidHome: URL {
    let legacyHome = directory("ANDROID_SDK_HOME") ?? home
    return directory("ANDROID_USER_HOME") ?? legacyHome.appendingPathComponent(".android")
  }

  func root() throws -> URL {
    let candidates = [directory("ANDROID_HOME"), directory("ANDROID_SDK_ROOT"), home.appendingPathComponent("Library/Android/sdk")]
    for case let path? in candidates
      where FileManager.default.isExecutableFile(atPath: path.appendingPathComponent("emulator/emulator").path) {
      return path
    }
    throw AndroidHostServiceError(message: "Install the Android Emulator package in Android Studio’s SDK Manager, then try again.")
  }

  func environment(for root: URL) -> [String: String] {
    var env = environment
    env["ANDROID_HOME"] = root.path
    env["ANDROID_SDK_ROOT"] = root.path
    env["ANDROID_AVD_HOME"] = avdHome.path
    return env
  }

  private func commandLineTools(in root: URL) throws -> URL {
    let tools = root.appendingPathComponent("cmdline-tools")
    let versions = (try? FileManager.default.contentsOfDirectory(atPath: tools.path)) ?? []
    let directories = ["latest"] + versions.filter { $0.first?.isNumber == true }.sorted {
      $0.localizedStandardCompare($1) == .orderedDescending
    }
    for directory in directories {
      let version = tools.appendingPathComponent(directory)
      if FileManager.default.isExecutableFile(atPath: version.appendingPathComponent("bin/avdmanager").path) { return version }
    }
    throw AndroidHostServiceError(message: "Install Android SDK Command-line Tools (latest) in Android Studio’s SDK Manager.")
  }

  private func javaEnvironment(for root: URL) -> [String: String] {
    var env = environment(for: root)
    if directory("JAVA_HOME") == nil {
      // Finder may launch Snap-O on a Mac that only has Android Studio’s bundled JDK.
      let applications = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
      let runtimes = applications.map { $0.appendingPathComponent("Android Studio.app/Contents/jbr/Contents/Home") }
      env["JAVA_HOME"] = runtimes.first { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent("bin/java").path) }?.path
    }
    env["TERM"] = "dumb"
    return env
  }

  func avdManager(_ arguments: [String], avdDirectory: URL? = nil) throws -> EmulatorCommand {
    let root = try root()
    let binary = try commandLineTools(in: root).appendingPathComponent("bin/avdmanager")
    var env = javaEnvironment(for: root)
    if let avdDirectory { env["ANDROID_AVD_HOME"] = avdDirectory.path }
    return EmulatorCommand(executable: binary, arguments: arguments, environment: env, checkCancellation: checkCancellation)
  }

  func packageCommand(_ arguments: [String], root: URL) throws -> EmulatorCommand {
    let library = try commandLineTools(in: root).appendingPathComponent("lib/avdmanager-classpath.jar")
    guard let source = Bundle.main.url(forResource: "SystemImagePackages", withExtension: "java") else {
      throw AndroidHostServiceError(message: "The system image installer is missing. Reinstall Snap-O.")
    }
    let env = javaEnvironment(for: root)
    let java = URL(fileURLWithPath: env["JAVA_HOME"] ?? "/usr").appendingPathComponent("bin/java")
    return EmulatorCommand(
      executable: java,
      arguments: ["-Djava.awt.headless=true", "-Dfile.encoding=UTF-8", "--class-path", library.path, "--source", "17", source.path] +
        arguments,
      environment: env, checkCancellation: checkCancellation,
      protocolFailure: "Could not run the SDK package manager. Update Android SDK Command-line Tools and use JDK 17 or newer."
    )
  }

  func profiles(for image: EmulatorSystemImage, replacing: Bool) throws -> [EmulatorProfile] {
    let folder = try image.directory(in: root())
    let metadata = Self.imageMetadata(in: folder)
    if replacing, metadata == nil {
      throw AndroidHostServiceError(message: "The SDK could not identify the API level and device type of this system image.")
    }
    let output = try avdManager(["list", "device"]).run(timeout: 15, outputLimit: 1024 * 1024)
    var profiles = EmulatorProfile.parse(output)
    let details = profileDetails(imageDirectory: folder)
    for index in profiles.indices {
      profiles[index].details = details[profiles[index].id]
    }
    let (level, tags) = metadata ?? (image.apiLevel ?? Int.max, [])
    let choices = EmulatorProfile.choices(from: profiles, for: image, level: level, tags: tags, replacing: replacing)
    guard !choices.isEmpty else {
      throw AndroidHostServiceError(message: "The SDK has no hardware profiles compatible with this system image.")
    }
    return choices
  }

  private static func localPackage(in folder: URL) -> XMLElement? {
    let file = folder.appendingPathComponent("package.xml")
    guard hasReadableContents(file) else { return nil }
    let package = try? XMLDocument(contentsOf: file, options: .nodeLoadExternalEntitiesNever)
    return package?.rootElement()?.child("localPackage") as? XMLElement
  }

  static func installedPackage(_ image: EmulatorSystemImage, in root: URL) -> EmulatorSystemImage? {
    guard hasImage(image, in: root),
          let package = localPackage(in: image.directory(in: root)),
          package.attribute(forName: "path")?.stringValue == image.id,
          package.child("type-details")?.value("abi") == image.abi,
          let name = package.value("display-name"), !name.isEmpty else { return nil }
    return EmulatorSystemImage(id: image.id, description: name, isInstalled: true)
  }

  private static func imageMetadata(in folder: URL) -> (Int, Set<String>)? {
    if let details = localPackage(in: folder)?.child("type-details"),
       let api = details.value("api-level"), let level = Int(api.prefix(while: \.isNumber)) {
      let tags = (details.children ?? []).filter { $0.localName == "tag" }.compactMap { $0.value("id") }
      if !tags.isEmpty { return (level, Set(tags)) }
    }
    // Older installations may only have source.properties.
    guard let source = try? String(contentsOf: folder.appendingPathComponent("source.properties"), encoding: .utf8) else { return nil }
    let metadata = ManagedEmulator.properties(source)
    guard let api = metadata["AndroidVersion.ApiLevel"], let level = Int(api.prefix(while: \.isNumber)),
          let tags = metadata["SystemImage.TagId"], !tags.isEmpty else { return nil }
    return (level, Set(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
  }

  /// avdmanager lists IDs and names. Its bundled device definitions also describe the screen and cameras.
  func profileDetails(imageDirectory: URL?) -> [String: EmulatorProfileDetails] {
    guard let tools = try? commandLineTools(in: root()) else { return [:] }
    var details: [String: EmulatorProfileDetails] = [:]
    for name in ["sdklib.core.jar", "tools.sdklib.jar"] {
      let archive = tools.appendingPathComponent("lib/sdklib/" + name)
      guard FileManager.default.isReadableFile(atPath: archive.path) else { continue }
      let extract = EmulatorCommand(
        executable: URL(fileURLWithPath: "/usr/bin/unzip"),
        arguments: ["-p", archive.path, "com/android/sdklib/devices/*.xml"],
        checkCancellation: checkCancellation
      )
      if let xml = try? extract.run(outputLimit: 4 * 1024 * 1024) {
        details = EmulatorProfileDetails.parse(xml)
        if !details.isEmpty { break }
      }
    }
    for case let folder? in [imageDirectory, androidHome] {
      if let xml = try? String(contentsOf: folder.appendingPathComponent("devices.xml"), encoding: .utf8) {
        details.merge(EmulatorProfileDetails.parse(xml)) { _, custom in custom }
      }
    }
    return details
  }

  func installedImage(_ id: String) throws -> EmulatorSystemImage {
    guard let image = EmulatorSystemImage(id: id, isInstalled: true), image.isNative, try Self.hasImage(image, in: root()) else {
      throw AndroidHostServiceError(message: "The selected system image is missing. Choose an installed image or download it again.")
    }
    return image
  }

  func configuredImage(_ config: [String: String]) throws -> EmulatorSystemImage? {
    guard let path = config["image.sysdir.1"], let image = EmulatorSystemImage(directory: path) else { return nil }
    let root = try root()
    let configured = URL(fileURLWithPath: path, relativeTo: root).resolvingSymlinksInPath()
    let expected = image.directory(in: root).resolvingSymlinksInPath()
    guard configured.path == expected.path else { return nil }
    let name = Self.localPackage(in: expected)?.value("display-name") ?? Self.tagLabel(config)
    return EmulatorSystemImage(id: image.id, description: name, isInstalled: true)
  }

  static func tagLabel(_ config: [String: String]) -> String {
    (config["tag.displaynames"] ?? config["tag.display"] ?? "")
      .replacingOccurrences(of: "Google APIs PlayStore", with: "Google Play")
      .replacingOccurrences(of: "Page Size 16KB", with: "16 KB pages")
      .replacingOccurrences(of: ",", with: " · ")
  }

  static func hasImage(_ image: EmulatorSystemImage, in root: URL) -> Bool {
    hasReadableContents(image.directory(in: root).appendingPathComponent("system.img"))
  }

  private static func hasReadableContents(_ file: URL) -> Bool {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isReadableKey, .fileSizeKey]
    guard let values = try? file.resolvingSymlinksInPath().resourceValues(forKeys: keys) else { return false }
    return values.isRegularFile == true && values.isReadable == true && (values.fileSize ?? 0) > 0
  }
}

extension EmulatorProfileDetails {
  static func parse(_ definitions: String) -> [String: Self] {
    // unzip concatenates the device lists, each with its own XML declaration and namespace.
    let lists = definitions.replacing(/<\?xml\s[^?]*\?>/, with: "")
    guard let document = try? XMLDocument(xmlString: "<root>\(lists)</root>", options: .nodeLoadExternalEntitiesNever),
          let devices = try? document.nodes(forXPath: "/root/*/*[local-name()='device']") else { return [:] }
    var details: [String: Self] = [:]
    for device in devices {
      guard let name = device.value("name"), !name.isEmpty,
            let hardware = device.child("hardware"), let screen = hardware.child("screen"),
            let dimensions = screen.child("dimensions"),
            let width = dimensions.value("x-dimension").flatMap(Int.init), width > 0,
            let height = dimensions.value("y-dimension").flatMap(Int.init), height > 0 else { continue }
      let diagonal = screen.value("diagonal-length").flatMap(Double.init)
      let bootProperties = device.child("boot-props")?.children ?? []
      let cameras = (hardware.children ?? []).filter { $0.localName == "camera" }
        .compactMap { $0.value("location").flatMap(EmulatorCamera.init(rawValue:)) }
      details[device.value("id") ?? name] = Self(
        name: name,
        diagonal: diagonal.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
        width: width,
        height: height,
        density: screen.value("pixel-density").flatMap(dpi),
        apiLevels: (device.children ?? []).filter { $0.localName == "software" }.compactMap { $0.value("api-level").flatMap(levels) },
        isTablet: (diagonal ?? 0) >= 7 && screen.child("foldable-region") == nil,
        supportsPlayStore: device.value("playstore-enabled") == "true" || device.value("tag-id") == "android-wear",
        skin: hardware.value("skin"),
        bootPropertyNames: bootProperties.compactMap { $0.value("prop-name") },
        hasPostures: hardware.child("hinge") != nil || screen.child("foldable-region") != nil,
        cameras: Set(cameras)
      )
    }
    return details
  }

  private static func levels(_ value: String) -> ClosedRange<Int>? {
    if let level = Int(value), level > 0 { return level ... level }
    guard let range = value.wholeMatch(of: /(\d*)-(\d*)/) else { return nil }
    let lower = Int(range.1) ?? 1
    let upper = Int(range.2) ?? Int.max
    return lower <= upper ? lower ... upper : nil
  }

  private static func dpi(_ density: String) -> Int? {
    switch density {
    case "ldpi": return 120
    case "mdpi": return 160
    case "tvdpi": return 213
    case "hdpi": return 240
    case "xhdpi": return 320
    case "xxhdpi": return 480
    case "xxxhdpi": return 640
    default:
      let value = density.hasSuffix("dpi") ? String(density.dropLast(3)) : density
      return Int(value).flatMap { $0 > 0 ? $0 : nil }
    }
  }
}

private extension XMLNode {
  func child(_ name: String) -> XMLNode? {
    children?.first { $0.kind == .element && $0.localName == name }
  }

  func value(_ name: String) -> String? {
    child(name)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
