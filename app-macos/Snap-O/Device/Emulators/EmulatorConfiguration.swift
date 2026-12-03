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

struct EmulatorProfile: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let tag: String
  var details: EmulatorProfileDetails?

  var family: EmulatorFamily {
    EmulatorFamily(tag: tag)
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
