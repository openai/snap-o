import Foundation

enum EmulatorFamily: String, CaseIterable {
  case mobile
  case wear = "android-wear"
  case tv = "android-tv"
  case automotive = "android-automotive"
  case desktop = "android-desktop"
  case xr = "android-xr"
  case glasses = "ai-glasses"

  init(tag: String) {
    if tag.hasPrefix("google-tv") {
      self = .tv
    } else if tag.hasPrefix("google-xr") {
      self = .xr
    } else {
      self = Self.allCases.first { tag.hasPrefix($0.rawValue) } ?? .mobile
    }
  }
}

struct EmulatorProfileDetails: Codable, Hashable {
  let name: String
  let diagonal: Double?
  let width: Int
  let height: Int
  let density: Int?
  let apiLevels: [ClosedRange<Int>]
  let isTablet: Bool
  let supportsPlayStore: Bool
  var skin: String?
  var bootPropertyNames: [String] = []
  var hasPostures = false
  var cameras: Set<EmulatorCamera> = []
}

enum EmulatorCamera: String, CaseIterable, Codable {
  case front, back

  static func available(family: EmulatorFamily?, details: EmulatorProfileDetails?) -> [Self] {
    if family == .wear || family == .tv { return [] }
    return allCases.filter { details?.cameras.contains($0) ?? true }
  }

  var key: String {
    "hw.camera." + rawValue
  }

  var fallback: String {
    self == .front ? "none" : "emulated"
  }

  func supports(_ source: String) -> Bool {
    source == "none" || source == "emulated" || (self == .back && source == "virtualscene")
      || source.wholeMatch(of: /webcam[0-9]+/) != nil
  }
}

struct EmulatorWebcam: Codable, Identifiable, Equatable {
  let id: String
  let name: String

  static func parse(_ output: String) -> [Self] {
    output.matches(of: /Camera '(webcam[0-9]+)' is connected to device '(.+)' on channel/).map {
      Self(id: String($0.1), name: String($0.2))
    }
  }
}

enum EmulatorDisplayLayout: String, Codable {
  case standard, foldable, dualScreen

  init(profileID: String, hasPostures: Bool) {
    if profileID == "resizable" || (profileID.hasPrefix("pixel_") && profileID.hasSuffix("_fold")) {
      self = .dualScreen
    } else {
      self = hasPostures ? .foldable : .standard
    }
  }

  /// QEMU installs the dual-screen layout when it creates userdata. A generic foldable writes its
  /// postures at boot, and Android keeps them on disk even if a later profile has no hinge.
  func canChange(to target: Self) -> Bool {
    self == target || (self == .standard && target == .foldable)
  }
}

struct EmulatorProfile: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let tag: String
  var details: EmulatorProfileDetails?

  var family: EmulatorFamily {
    EmulatorFamily(tag: tag)
  }

  var displayLayout: EmulatorDisplayLayout {
    EmulatorDisplayLayout(profileID: id, hasPostures: details?.hasPostures == true)
  }

  private func supports(_ image: EmulatorSystemImage, level: Int) -> Bool {
    family == image.family && (id != "resizable" || level >= 34)
  }

  /// Installed images can have several SDK tags, even when their package path contains a single combined tag.
  private func matches(level: Int, tags: Set<String>) -> Bool {
    guard let details, details.apiLevels.contains(where: { $0.contains(level) }) else { return false }
    if !tags.isDisjoint(with: ["tablet", "aosp_tablet"]), !details.isTablet { return false }
    if !tags.isDisjoint(with: ["google_apis_playstore", "android-automotive-playstore"]), !details.supportsPlayStore { return false }
    switch family {
    case .mobile where tag.isEmpty || tag == "default": return !tags.contains("chromeos")
    case .tv: return !tags.isDisjoint(with: ["android-tv", "google-tv"])
    case .xr where id == "xr_glasses_device": return tags.contains("android-xr-ost")
    default: return tags.contains(tag)
    }
  }

  /// Require an SDK match when reusing a data disk. For new devices, show matching profiles first.
  static func choices(
    from profiles: [Self], for image: EmulatorSystemImage, level: Int, tags: Set<String>, replacing: Bool
  ) -> [Self] {
    let supported = profiles.filter { $0.supports(image, level: level) }.sorted(by: precedes)
    let imageTags = tags.union([image.tag])
    let grouped = Dictionary(grouping: supported) { $0.matches(level: level, tags: imageTags) }
    let matches = grouped[true] ?? []
    return replacing ? matches : matches + (grouped[false] ?? [])
  }

  private static func precedes(_ left: Self, _ right: Self) -> Bool {
    if left.rank != right.rank { return left.rank < right.rank }
    if left.pixelGeneration != right.pixelGeneration { return left.pixelGeneration > right.pixelGeneration }
    return left.name.localizedStandardCompare(right.name) == .orderedAscending
  }

  private var pixelGeneration: Int {
    guard id.hasPrefix("pixel_") else { return 0 }
    return Int(id.dropFirst("pixel_".count).prefix(while: \.isNumber)) ?? 0
  }

  private var rank: Int {
    switch id {
    case "medium_phone": 0
    case "small_phone": 1
    case "medium_tablet": 2
    case "resizable": 3
    default: id.hasPrefix("pixel") ? 4 : 5
    }
  }

  /// avdmanager list device prints a numeric index and a quoted, stable device ID.
  static func parse(_ output: String) -> [Self] {
    var seen = Set<String>()
    return output.components(separatedBy: "---------").compactMap { block in
      guard let match = block.firstMatch(of: /id:\s*\d+ or "([^"\r\n]+)"/),
            let name = block.firstMatch(of: /Name\s*:\s*([^\r\n]+)/) else { return nil }
      let id = String(match.1)
      guard !id.hasPrefix("-"), seen.insert(id).inserted else { return nil }
      let tag = block.firstMatch(of: /Tag\s*:\s*([^\s]+)/).map { String($0.1) } ?? ""
      return Self(id: id, name: name.1.trimmingCharacters(in: .whitespaces), tag: tag)
    }
  }
}

struct EmulatorSystemImage: Codable, Identifiable, Hashable {
  let id: String
  let api: String
  let tag: String
  let abi: String
  let name: String
  let variant: String
  let isInstalled: Bool

  var apiLevel: Int? {
    Int(api.prefix(while: \.isNumber))
  }

  /// The emulator raises smaller data partitions to 6 GiB on first boot for API 24+ and Play Store images.
  var minimumStorageGB: Int {
    (apiLevel ?? Int.max) >= 24 || tag.contains("playstore") ? 6 : 0
  }

  var family: EmulatorFamily {
    EmulatorFamily(tag: tag)
  }

  init?(id: String, description: String = "", isInstalled: Bool) {
    let pattern = /system-images;android-([A-Za-z0-9][A-Za-z0-9._-]*);([A-Za-z0-9][A-Za-z0-9._-]*);(arm64-v8a|x86_64|x86)/
    guard let match = id.wholeMatch(of: pattern) else { return nil }
    self.id = id
    api = String(match.1)
    tag = String(match.2)
    abi = String(match.3)
    self.isInstalled = isInstalled
    (name, variant) = Self.details(tag: tag, description: description)
  }

  private static func details(tag: String, description: String) -> (String, String) {
    switch tag {
    case "default": return ("AOSP", "")
    case "google_apis_playstore", "android-automotive-playstore": return ("Google Play", "")
    case "android-automotive": return ("Google APIs", "")
    case "android-automotive-distant-display-playstore": return ("Google Play", "Distant display")
    default: break
    }
    let label = description.replacing(/\s*(ARM 64( v8a)?|arm64-v8a|Intel x86(_64)?( Atom)?|x86(_64)?) System Image/, with: "")
    if label.hasPrefix("16 KB Page Size ") {
      return (String(label.dropFirst("16 KB Page Size ".count)), "16 KB pages")
    }
    if label.hasSuffix(" (Developer Preview)") {
      let name = label.dropLast(" (Developer Preview)".count).replacingOccurrences(of: " Preview API", with: " API")
      return (name, "Preview")
    }
    if label.hasSuffix(" Tablet") || label.hasSuffix(" ATD"), let index = label.lastIndex(of: " ") {
      return (String(label[..<index]), String(label[label.index(after: index)...]))
    }
    return (label.isEmpty ? tag : label, "")
  }

  var version: String {
    api.first?.isNumber == true ? "API " + release : release
  }

  var release: String {
    if api.first?.isNumber == true {
      return api.replacingOccurrences(of: "-ext", with: " ext. ").replacingOccurrences(of: "-beta", with: " beta ")
    }
    if api.lowercased() == "canary" { return "Canary" }
    if api.hasPrefix("canary-") { return "Canary " + api.dropFirst("canary-".count) }
    return api
  }

  func matches(_ words: [Substring]) -> Bool {
    if words.isEmpty { return true }
    let description = "\(version) \(name) \(variant) \(api) \(abi)".replacingOccurrences(of: " ", with: "")
    return words.allSatisfy { word in
      description.localizedStandardContains(String(word)) || (word.contains("_") && tag.localizedStandardContains(String(word)))
    }
  }

  init?(directory: String) {
    // image.sysdir.1 can be relative to the SDK or an absolute path.
    self.init(id: directory.split(separator: "/").suffix(4).joined(separator: ";"), isInstalled: true)
  }

  func directory(in sdk: URL) -> URL {
    sdk.appendingPathComponent(id.replacingOccurrences(of: ";", with: "/"), isDirectory: true)
  }

  #if arch(arm64)
  private static let nativeABIs = ["arm64-v8a"]
  #else
  private static let nativeABIs = ["x86_64", "x86"]
  #endif

  static var showsABI: Bool {
    nativeABIs.count > 1
  }

  var isNative: Bool {
    Self.nativeABIs.contains(abi)
  }

  var detail: String {
    [variant, Self.showsABI ? abi : ""].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  func label(separator: String = " · ", includeABI: Bool = showsABI) -> String {
    [version, name, variant, includeABI ? abi : ""].filter { !$0.isEmpty }.joined(separator: separator)
  }

  struct CatalogEntry: Decodable {
    let id: String
    let description: String
    let installed: Bool
  }

  static func catalog(_ entries: [CatalogEntry], including include: (Self) -> Bool = { _ in true }) -> [Self] {
    var images: [String: Self] = [:]
    for entry in entries {
      guard images[entry.id]?.isInstalled != true,
            let image = Self(id: entry.id, description: entry.description, isInstalled: entry.installed),
            include(image) else { continue }
      images[entry.id] = image
    }
    return images.values.sorted(by: precedes)
  }

  private var channelOrder: Int {
    if api.first?.isNumber == false { return 2 }
    return api.contains("beta") || api.contains("preview") ? 1 : 0
  }

  static func precedes(_ left: Self, _ right: Self) -> Bool {
    if left.isInstalled != right.isInstalled { return left.isInstalled }
    if left.channelOrder != right.channelOrder { return left.channelOrder < right.channelOrder }
    if left.api != right.api { return left.api.localizedStandardCompare(right.api) == .orderedDescending }
    if left.name.hasPrefix("Google ") != right.name.hasPrefix("Google ") { return left.name.hasPrefix("Google ") }
    if left.name != right.name { return left.name.localizedStandardCompare(right.name) == .orderedAscending }
    if left.variant != right.variant { return left.variant.localizedStandardCompare(right.variant) == .orderedAscending }
    return left.id < right.id
  }
}

struct SDKPackageChange: Codable, Identifiable {
  let id: String
  let installedVersion: String?
  let version: String
  let source: String
  let archive: String?
}

struct EmulatorCreation: Codable {
  let profileID: String
  let imageID: String
  let settings: EmulatorSettings
}

struct EmulatorConfiguration: Codable {
  struct DataDisk: Codable {
    let layout: EmulatorDisplayLayout
    let capacityGB: String?
  }

  let revision: Data
  let profileID: String
  let details: EmulatorProfileDetails?
  let dataDisk: DataDisk?
  let image: EmulatorSystemImage?
  let imageDescription: String
  let settings: EmulatorSettings

  var profile: String {
    details?.name ?? (profileID.isEmpty ? "Custom" : profileID.replacingOccurrences(of: "_", with: " ").capitalized)
  }
}

struct EmulatorEdit: Codable {
  let revision: Data
  let settings: EmulatorSettings
  let profileID: String?
}

struct EmulatorSettings: Codable, Equatable {
  static let graphicsModes: [(id: String, title: String)] = [
    ("auto", "Automatic"),
    ("host", "Hardware"),
    ("software", "Software")
  ]

  var name = ""
  var memoryMB = ""
  var cores = ""
  var storageGB = ""
  var cameras: [EmulatorCamera: String] = [:]
  var coldBoot = false
  var graphics = "auto"
  var keyboard = true

  init(name: String = "") {
    self.name = name
  }

  init(properties: [String: String], title: String) {
    name = title
    memoryMB = Self.megabytes(properties["hw.ramSize"] ?? "")
    cores = properties["hw.cpu.ncore"] ?? ""
    storageGB = Self.gigabytes(properties["disk.dataPartition.size"] ?? "")
    for camera in EmulatorCamera.allCases {
      cameras[camera] = properties[camera.key] ?? camera.fallback
    }
    coldBoot = Self.enabled(properties["fastboot.forceColdBoot"])
    if let mode = properties["hw.gpu.mode"], !mode.isEmpty { graphics = mode }
    keyboard = Self.enabled(properties["hw.keyboard"])
  }

  static func enabled(_ value: String?) -> Bool {
    ["yes", "true", "1"].contains(value?.lowercased() ?? "")
  }

  static func megabytes(_ value: String) -> String {
    guard let match = value.uppercased().wholeMatch(of: /(\d+)\s*([GM]?)B?/), let number = Int(match.1) else { return value }
    let (size, overflow) = number.multipliedReportingOverflow(by: match.2 == "G" ? 1024 : 1)
    return overflow ? value : String(size)
  }

  /// A bare disk size in config.ini is in bytes. The emulator also accepts binary unit suffixes.
  static func gigabytes(_ value: String) -> String {
    guard let match = value.uppercased().wholeMatch(of: /([0-9]+)\s*([KMGT]?)B?/), let size = Int(match.1) else { return value }
    if size == 0 { return "" }
    let scale = ["": 1, "K": 1024, "M": 1024 * 1024, "G": 1024 * 1024 * 1024, "T": 1024 * 1024 * 1024 * 1024]
    let amount = Double(size) * Double(scale[String(match.2)] ?? 1) / (1024 * 1024 * 1024)
    return amount.formatted(.number.grouping(.never).precision(.fractionLength(0 ... 3)).locale(Locale(identifier: "en_US_POSIX")))
  }

  private var storageMB: Int? {
    let input = storageGB.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
    guard input.wholeMatch(of: /[0-9]*\.?[0-9]*/) != nil, let gb = Double(input),
          let mb = Int(exactly: (gb * 1024).rounded()), mb > 0, mb <= Int.max / (1024 * 1024) else { return nil }
    return mb
  }

  var title: String {
    name.trimmingCharacters(in: .whitespaces)
  }

  var avdName: String {
    let latin = (title.applyingTransform(.toLatin, reverse: false) ?? title).folding(options: .diacriticInsensitive, locale: nil)
    let identifier = latin.replacing(/[^A-Za-z0-9._-]+/, with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
    return identifier.isEmpty ? "Emulator" : String(identifier.prefix(200))
  }

  func validationError(original: Self? = nil, image: EmulatorSystemImage? = nil) -> String? {
    if title.isEmpty { return "Enter a name for the emulator." }
    if name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) != nil { return "Enter a name on one line." }
    if memoryMB != original?.memoryMB, !memoryMB.isEmpty {
      guard let amount = Int(memoryMB), (128 ... 32768).contains(amount) else { return "Enter RAM between 128 and 32768 MB." }
    }
    if cores != original?.cores, !cores.isEmpty {
      guard let count = Int(cores), (1 ... 16).contains(count) else { return "Enter between 1 and 16 CPU cores." }
    }
    if storageGB != original?.storageGB, !storageGB.isEmpty {
      guard let storageMB else { return "Enter a positive storage size in GB." }
      if let image, storageMB < image.minimumStorageGB * 1024 {
        return "This system image needs at least \(image.minimumStorageGB) GB of internal storage."
      }
    }
    for (camera, source) in cameras where source != original?.cameras[camera] && !camera.supports(source) {
      return "Choose a source for the \(camera.rawValue) camera."
    }
    if cameras != original?.cameras, let front = cameras[.front], front.hasPrefix("webcam"), front == cameras[.back] {
      return "Choose a different webcam for each camera."
    }
    if graphics != original?.graphics, !Self.graphicsModes.contains(where: { $0.id == graphics }) {
      return "Choose a graphics mode."
    }
    return nil
  }

  func forProfile(_ profile: EmulatorProfile) -> Self {
    let available = EmulatorCamera.available(family: profile.family, details: profile.details)
    var settings = self
    settings.cameras = cameras.filter { available.contains($0.key) }
    return settings
  }

  func changes(original: Self? = nil) -> [String: String] {
    var changes: [String: String] = [:]
    if title != original?.name { changes["avd.ini.displayname"] = title }
    if memoryMB != (original?.memoryMB ?? "") { changes["hw.ramSize"] = Int(memoryMB).map(String.init) ?? "" }
    if cores != (original?.cores ?? "") { changes["hw.cpu.ncore"] = Int(cores).map(String.init) ?? "" }
    if storageGB != (original?.storageGB ?? "") {
      changes["disk.dataPartition.size"] = storageMB.map { $0.isMultiple(of: 1024) ? "\($0 / 1024)G" : "\($0)M" } ?? ""
    }
    for (camera, source) in cameras where source != original?.cameras[camera] {
      changes[camera.key] = source
    }
    if coldBoot != original?.coldBoot {
      changes["fastboot.forceColdBoot"] = coldBoot ? "yes" : "no"
      changes["fastboot.forceFastBoot"] = coldBoot ? "no" : "yes"
      changes["fastboot.forceChosenSnapshotBoot"] = "no"
    }
    if graphics != original?.graphics {
      changes["hw.gpu.enabled"] = "yes"
      changes["hw.gpu.mode"] = graphics
    }
    if keyboard != original?.keyboard { changes["hw.keyboard"] = keyboard ? "yes" : "no" }
    return changes
  }

  static func replacingProperties(in text: String, with changes: [String: String]) -> String {
    let newline = text.contains("\r\n") ? "\r\n" : "\n"
    var remaining = changes
    var result = ""
    var start = text.startIndex
    while start < text.endIndex {
      let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
      let next = end == text.endIndex ? end : text.index(after: end)
      let line = text[start ..< end]
      let key = line.firstIndex(of: "=").map { line[..<$0].trimmingCharacters(in: .whitespaces) }
      if let key, changes[key] != nil {
        if let value = remaining.removeValue(forKey: key), !value.isEmpty {
          result += "\(key)=\(value)" + text[end ..< next]
        }
      } else {
        result += text[start ..< next]
      }
      start = next
    }
    for (key, value) in remaining.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
      if result.last?.isNewline == false { result += newline }
      result += "\(key)=\(value)" + newline
    }
    return result
  }
}
