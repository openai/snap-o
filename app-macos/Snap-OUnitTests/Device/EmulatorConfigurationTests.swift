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
  func nameProducesAnSDKIdentifier() {
    let settings = EmulatorSettings(name: "../Café Phone / 35.1")
    #expect(settings.avdName == "Cafe_Phone_35.1")
    #expect(EmulatorSettings(name: "...").avdName == "Emulator")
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

  @Test
  func profileChangeRespectsTheInitializedDisplayLayout() {
    let phone = EmulatorDisplayLayout(profileID: "medium_phone", hasPostures: false)
    let tablet = EmulatorDisplayLayout(profileID: "medium_tablet", hasPostures: false)
    let fold = EmulatorDisplayLayout(profileID: "pixel_9_pro_fold", hasPostures: true)
    let resizable = EmulatorDisplayLayout(profileID: "resizable", hasPostures: true)
    let singleScreen = EmulatorDisplayLayout(profileID: "6.7in Foldable", hasPostures: true)
    #expect(phone.canChange(to: tablet))
    #expect(!phone.canChange(to: fold))
    #expect(!fold.canChange(to: tablet))
    #expect(fold.canChange(to: resizable))
    #expect(phone.canChange(to: singleScreen))
    #expect(!singleScreen.canChange(to: phone))
  }

  @Test
  func profileChangeUsesNewDefaultsAndKeepsOverrides() throws {
    let defaults = EmulatorSettings(properties: ["hw.ramSize": "2G", "hw.cpu.ncore": "4"], title: "")
    var draft = editDraft(EmulatorSettings(properties: ["hw.ramSize": "2048", "hw.cpu.ncore": "2"], title: "My Device"))
    draft.selectProfile(EmulatorProfile(id: "tablet", name: "Tablet", tag: ""), defaults: defaults)
    let edit = try #require(draft.prepareSave(defaults: nil).request)
    #expect(edit.profileID == "tablet")
    #expect(edit.settings.memoryMB.isEmpty)
    #expect(edit.settings.cores == "2")
    #expect(edit.settings.name == "My Device")
    draft.selectProfile(EmulatorProfile(id: "phone", name: "Phone", tag: ""), defaults: nil)
    #expect(draft.prepareSave(defaults: defaults).request == nil)
  }

  @Test
  func switchingProfilesKeepsExplicitChangesThatMatchTheOldDefaults() throws {
    let original = EmulatorSettings(properties: ["hw.ramSize": "4096", "hw.cpu.ncore": "8", "hw.camera.back": "webcam0"], title: "Phone")
    let defaults = EmulatorSettings(properties: ["hw.ramSize": "2048", "hw.cpu.ncore": "4", "hw.camera.back": "emulated"], title: "")
    var draft = editDraft(original)
    draft.settings.memoryMB = "2048"
    draft.settings.cores = "4"
    draft.settings.cameras[.back] = "emulated"
    draft.selectProfile(EmulatorProfile(id: "tablet", name: "Tablet", tag: ""), defaults: defaults)
    let edit = try #require(draft.prepareSave(defaults: nil).request)
    #expect(edit.settings.memoryMB == "2048")
    #expect(edit.settings.cores == "4")
    #expect(edit.settings.cameras[.back] == "emulated")
  }

  @Test(arguments: ["", " ", "Phone\nhw.cpu.ncore=16", "Device\u{0}"])
  func rejectsInvalidNames(_ name: String) {
    #expect(EmulatorSettings(name: name).validationError() != nil)
  }

  @Test
  func editingPreservesProfileDefaultsAndCustomGraphics() {
    let properties = ["hw.ramSize": "3G", "hw.gpu.enabled": "yes", "hw.gpu.mode": "swiftshader_indirect"]
    let original = EmulatorSettings(properties: properties, title: "Phone")
    #expect(original.memoryMB == "3072")
    var settings = original
    settings.keyboard = true
    #expect(settings.validationError(original: original) == nil)
    #expect(settings.changes(original: original) == ["hw.keyboard": "yes"])
  }

  @Test
  func graphicsFollowTheRendererModeAndPreserveRetiredValues() {
    let automatic = EmulatorSettings(properties: ["hw.gpu.enabled": "no", "hw.gpu.mode": "auto"], title: "Phone")
    #expect(automatic.graphics == "auto")
    let original = EmulatorSettings(properties: ["hw.gpu.enabled": "no", "hw.gpu.mode": "off"], title: "Phone")
    #expect(original.graphics == "off")
    #expect(original.validationError(original: automatic) != nil)
    #expect(original.validationError() != nil)
    var draft = original
    draft.name = "Renamed"
    #expect(draft.changes(original: original) == ["avd.ini.displayname": "Renamed"])
    #expect(draft.validationError(original: original) == nil)
    draft.graphics = "auto"
    #expect(draft.changes(original: original)["hw.gpu.mode"] == "auto")
    #expect(draft.changes(original: original)["hw.gpu.enabled"] == "yes")
  }

  @Test
  func clearingAnOverrideRestoresOnlyThatDefault() throws {
    let defaults = EmulatorSettings(properties: ["hw.ramSize": "2G", "hw.cpu.ncore": "4"], title: "")
    let original = EmulatorSettings(properties: ["hw.ramSize": "3072"], title: "Test")
    var draft = editDraft(original)
    draft.settings.memoryMB = ""
    #expect(draft.prepareSave(defaults: nil).request == nil)
    let edit = try #require(draft.prepareSave(defaults: defaults).request)
    #expect(edit.settings.changes(original: original) == ["hw.ramSize": "2048"])
  }

  @Test
  func readsStorageInSdkUnitsAndRetainsTheOriginalSpelling() throws {
    for size in ["6442450944", "6G", "6 GB", "6144m", "6291456K"] {
      let original = EmulatorSettings(properties: ["disk.dataPartition.size": size], title: "Phone")
      #expect(original.storageGB == "6")
      var draft = original
      draft.name = "Tablet"
      #expect(draft.changes(original: original) == ["avd.ini.displayname": "Tablet"])
    }
    let original = EmulatorSettings(properties: ["disk.dataPartition.size": "6656 MB"], title: "Phone")
    #expect(original.storageGB == "6.5")
    #expect(original.changes()["disk.dataPartition.size"] == "6656M")
    var draft = editDraft(original)
    draft.settings.storageGB = ""
    let defaults = EmulatorSettings(properties: ["disk.dataPartition.size": "6g"], title: "")
    let edit = try #require(draft.prepareSave(defaults: defaults).request)
    #expect(edit.settings.changes(original: original) == ["disk.dataPartition.size": "6G"])
    #expect(EmulatorSettings().changes()["disk.dataPartition.size"] == nil)
  }

  @Test
  func validatesStorageAgainstTheSystemImage() throws {
    let image = try #require(EmulatorSystemImage(id: "system-images;android-36;google_apis;arm64-v8a", isInstalled: true))
    let legacy = try #require(EmulatorSystemImage(id: "system-images;android-23;default;x86", isInstalled: true))
    var settings = EmulatorSettings(name: "Phone")
    for size in ["0", "-1", "2.3.4", "99999999999999", "6\nhw.cpu.ncore=16"] {
      settings.storageGB = size
      #expect(settings.validationError(image: legacy) != nil)
    }
    settings.storageGB = "2"
    #expect(settings.validationError(image: image) != nil)
    #expect(settings.validationError(image: legacy) == nil)
    #expect(settings.validationError(original: settings, image: image) == nil)
  }

  @Test
  func changesOnlySelectedCamerasAndValidatesWebcamAssignments() {
    let original = EmulatorSettings(properties: ["hw.camera.back": "videoplayback"], title: "Phone")
    var draft = original
    draft.cameras[.front] = "webcam0"
    #expect(draft.validationError(original: original) == nil)
    #expect(draft.changes(original: original) == ["hw.camera.front": "webcam0"])
    draft.cameras[.back] = "webcam0"
    #expect(draft.validationError() != nil)
    draft.cameras[.back] = "virtualscene"
    #expect(draft.validationError() == nil)
    draft.cameras[.front] = "virtualscene"
    #expect(draft.validationError() != nil)
    draft.cameras[.front] = "webcam0\nhw.ramSize=2"
    #expect(draft.validationError() != nil)
  }

  @Test
  func parsesSdkWebcamIdsAndNames() {
    let webcams = EmulatorWebcam.parse("""
    List of web cameras connected to the computer:
     Camera 'webcam0' is connected to device 'Built-in Camera' on channel 0 using pixel format 'YV12'
     Camera 'webcam2' is connected to device 'Tester's Camera' on channel 0 using pixel format 'YV12'
    """)
    #expect(webcams == [.init(id: "webcam0", name: "Built-in Camera"), .init(id: "webcam2", name: "Tester's Camera")])
  }

  @Test
  func updatesStudioBootFlagsTogether() {
    let original = EmulatorSettings(properties: ["fastboot.forceChosenSnapshotBoot": "yes"], title: "Phone")
    var draft = original
    draft.coldBoot = true
    let changes = draft.changes(original: original)
    #expect(changes == ["fastboot.forceColdBoot": "yes", "fastboot.forceChosenSnapshotBoot": "no", "fastboot.forceFastBoot": "no"])
    let cold = EmulatorSettings(properties: changes, title: "Phone")
    #expect(cold.coldBoot)
    draft = cold
    draft.coldBoot = false
    #expect(draft.changes(original: cold)["fastboot.forceFastBoot"] == "yes")
    #expect(draft.changes(original: cold)["fastboot.forceColdBoot"] == "no")
  }

  @Test
  func settingValuesCannotIntroduceOtherProperties() {
    var settings = EmulatorSettings(name: "Test")
    settings.memoryMB = "2048\nhw.cpu.ncore=16"
    #expect(settings.validationError() != nil)
    settings.memoryMB = "2048"
    settings.cores = "0"
    #expect(settings.validationError() != nil)
    settings.cores = "4"
    settings.graphics = "auto\nimage.sysdir.1=/changed"
    #expect(settings.validationError() != nil)
  }

  @Test
  func replacesOnlySelectedPropertiesAndPreservesLineEndings() {
    let original = "# Test\r\nhw.ramSize = 2G\r\n\r\nhw.ramSize=3G\r\nhw.cpu.ncore=4\r\ncustom = a=b  "
    let result = EmulatorSettings.replacingProperties(
      in: original, with: ["hw.ramSize": "4096", "hw.cpu.ncore": "", "hw.keyboard": "yes"]
    )
    #expect(result == "# Test\r\nhw.ramSize=4096\r\n\r\ncustom = a=b  \r\nhw.keyboard=yes\r\n")
  }

  private func editDraft(_ settings: EmulatorSettings) -> EmulatorEditDraft {
    EmulatorEditDraft(EmulatorConfiguration(
      revision: Data(), profileID: "phone", details: nil, dataDisk: nil, image: nil, imageDescription: "", settings: settings
    ))
  }
}
