import Foundation
import Testing

struct EmulatorConfigurationTests {
  @Test
  func profilesUseSDKIdentifiersAndNames() {
    let profiles = EmulatorProfile.parse("""
    Available devices definitions:
    id: 1 or "6in Foldable"
        Name: 6" Foldable
        OEM : Generic
    ---------
    id: 2 or "watch"
        Name: Round Watch
        OEM : Generic
        Tag : android-wear
    """)
    #expect(profiles == [
      EmulatorProfile(id: "6in Foldable", name: "6\" Foldable", tag: ""),
      EmulatorProfile(id: "watch", name: "Round Watch", tag: "android-wear")
    ])
  }

  @Test
  func installedImageWinsOverDownloadAndUpdateRows() {
    let id = "system-images;android-35-ext14;google_apis;arm64-v8a"
    let catalog: [EmulatorSystemImage.CatalogEntry] = [
      .init(id: id, description: "Google APIs ARM 64 v8a System Image", installed: true),
      .init(id: id, description: "Google APIs ARM 64 v8a System Image", installed: false),
      .init(id: "system-images;android-36.1;default;x86_64", description: "Intel x86_64 Atom System Image", installed: false)
    ]
    let images = EmulatorSystemImage.catalog(catalog)
    #expect(images.map(\.api) == ["35-ext14", "36.1"])
    #expect(images.map(\.name) == ["Google APIs", "AOSP"])
    #expect(images.map(\.isInstalled) == [true, false])
    let missingLocalFile = EmulatorSystemImage.catalog(catalog) { !$0.isInstalled }
    let download = missingLocalFile.first { $0.id == id }
    #expect(download?.isInstalled == false)
  }

  @Test
  func versionFirstRowsDistinguishDistributionsAndVariants() {
    func entry(_ tag: String, _ name: String, installed: Bool = false) -> EmulatorSystemImage.CatalogEntry {
      .init(id: "system-images;android-\(tag);arm64-v8a", description: name + " ARM 64 v8a System Image", installed: installed)
    }
    let images = EmulatorSystemImage.catalog([
      entry("canary-20260701;google_apis_ps16k", "16 KB Page Size Google APIs"),
      entry("36.1-beta2;google_apis_playstore_ps16k", "16 KB Page Size Google Play"),
      entry("36-ext10;google_apis", "Google APIs"),
      entry("36.1;google_apis_tablet", "Google APIs Tablet"),
      entry("30;aosp_atd", "AOSP ATD", installed: true)
    ])
    #expect(images.map(\.release) == ["30", "36.1", "36 ext. 10", "36.1 beta 2", "Canary 20260701"])
    #expect(images.map(\.name) == ["AOSP", "Google APIs", "Google APIs", "Google Play", "Google APIs"])
    #expect(images.map(\.variant) == ["ATD", "Tablet", "", "16 KB pages", "16 KB pages"])
    #expect(images.filter { $0.matches(["play", "36.1", "16kb"]) }.map(\.release) == ["36.1 beta 2"])
    #expect(images.filter { $0.matches(["google", "apis", "16k"]) }.map(\.release) == ["Canary 20260701"])
  }

  @Test(arguments: [
    "platform-tools", "--update", "system-images;android-35;../tools;arm64-v8a",
    "system-images;android-35;..;arm64-v8a", "system-images;android-35;google_apis;arm64-v8a;extra"
  ])
  func rejectsInvalidSystemImageIDs(_ id: String) {
    #expect(EmulatorSystemImage(id: id, isInstalled: false) == nil)
  }

  @Test(arguments: ["", "/SDK With Spaces/"])
  func findsImagePackageForAnExistingAVD(_ prefix: String) {
    let image = EmulatorSystemImage(directory: prefix + "system-images/android-36.1/google_apis/arm64-v8a/")
    #expect(image?.id == "system-images;android-36.1;google_apis;arm64-v8a")
  }

  @Test
  func profileOrderFollowsSelectedImage() throws {
    let phone = EmulatorProfileDetails(
      name: "Phone",
      diagonal: 6, width: 1080, height: 2400, density: 420, apiLevels: [35 ... Int.max],
      isTablet: false, supportsPlayStore: true
    )
    let tablet = EmulatorProfileDetails(
      name: "Tablet",
      diagonal: 8, width: 1600, height: 2560, density: 320, apiLevels: [24 ... Int.max],
      isTablet: true, supportsPlayStore: true
    )
    let profiles = [
      EmulatorProfile(id: "car", name: "Car", tag: "android-automotive-playstore", details: tablet),
      EmulatorProfile(id: "watch", name: "Watch", tag: "android-wear"),
      EmulatorProfile(id: "resizable", name: "Resizable", tag: ""),
      EmulatorProfile(id: "medium_tablet", name: "Tablet", tag: "", details: tablet),
      EmulatorProfile(id: "medium_phone", name: "Phone", tag: "", details: phone)
    ]
    func ids(_ package: String, level: Int = 36, tags: Set<String> = ["google_apis"], replacing: Bool = false) throws -> [String] {
      let image = try #require(EmulatorSystemImage(id: "system-images;android-\(package);arm64-v8a", isInstalled: true))
      return EmulatorProfile.choices(from: profiles, for: image, level: level, tags: tags, replacing: replacing).map(\.id)
    }
    #expect(try ids("36;google_apis") == ["medium_phone", "medium_tablet", "resizable"])
    let tags: Set = ["google_apis_playstore", "tablet"]
    #expect(try ids("36;google_apis_playstore_tablet", tags: tags) == ["medium_tablet", "medium_phone", "resizable"])
    #expect(try ids("36;google_apis_playstore_tablet", tags: tags, replacing: true) == ["medium_tablet"])
    #expect(try ids("canary;google_apis", level: 33) == ["medium_tablet", "medium_phone"])
    #expect(try ids("36;android-wear-signed", tags: ["android-wear"]) == ["watch"])
    let automotive: Set = ["android-automotive", "google_apis_playstore"]
    #expect(try ids("36;android-automotive-playstore", tags: automotive, replacing: true) == ["car"])
  }

  @Test
  func profileReplacementsRespectTheInstalledImagesTagsAndAPI() throws {
    let phone = EmulatorProfile(id: "test", name: "Phone", tag: "", details: EmulatorProfileDetails(
      name: "Phone", diagonal: 6, width: 1080, height: 2400, density: 420,
      apiLevels: [34 ... 36], isTablet: false, supportsPlayStore: false
    ))
    func matches(_ tag: String, tags: Set<String>, api: Int = 36) throws -> Bool {
      let image = try #require(EmulatorSystemImage(id: "system-images;android-canary;\(tag);arm64-v8a", isInstalled: true))
      return EmulatorProfile.choices(from: [phone], for: image, level: api, tags: tags, replacing: true) == [phone]
    }
    #expect(try matches("google_apis_ps16k", tags: ["google_apis", "page_size_16kb"]))
    #expect(try !matches("google_apis", tags: ["google_apis"], api: 37))
    #expect(try !matches("google_apis_playstore_ps16k", tags: ["page_size_16kb", "google_apis_playstore"]))
    #expect(try !matches("google_apis_tablet", tags: ["google_apis", "tablet"]))
    #expect(try !matches("aosp_tablet", tags: ["aosp_tablet"]))
    #expect(try !matches("android-wear-signed", tags: ["android-wear"]))
  }
}
