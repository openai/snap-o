struct EmulatorEditDraft {
  let configuration: EmulatorConfiguration
  var settings: EmulatorSettings
  private(set) var replacement: EmulatorProfile?

  init(_ configuration: EmulatorConfiguration) {
    self.configuration = configuration
    settings = configuration.settings
  }

  var profileID: String {
    replacement?.id ?? configuration.profileID
  }

  mutating func selectProfile(_ profile: EmulatorProfile, defaults: EmulatorSettings?) {
    if replacement == nil, profile.id != configuration.profileID, let defaults {
      // An AVD stores values without marking which came from the profile.
      // Keep edits made in this form, even if they match the old defaults.
      let original = configuration.settings
      for field in [\EmulatorSettings.memoryMB, \.cores] {
        let value = settings[keyPath: field]
        if value == original[keyPath: field], value == defaults[keyPath: field] {
          settings[keyPath: field] = ""
        }
      }
      settings.cameras = settings.cameras.filter { camera, value in
        value != original.cameras[camera] || value != defaults.cameras[camera]
      }
    }
    replacement = profile.id == configuration.profileID ? nil : profile
  }

  func prepareSave(defaults: EmulatorSettings?) -> (request: EmulatorEdit?, error: String?) {
    let original = configuration.settings
    var values = replacement.map(settings.forProfile) ?? settings
    if let error = values.validationError(original: original, image: configuration.image) {
      return (nil, error)
    }
    // On a profile change, the SDK fills empty fields when it generates the new configuration.
    if replacement == nil {
      for field in [\EmulatorSettings.memoryMB, \.cores, \.storageGB] {
        if values[keyPath: field].isEmpty, !original[keyPath: field].isEmpty {
          guard let defaults else { return (nil, nil) }
          values[keyPath: field] = defaults[keyPath: field]
        }
      }
      guard !values.changes(original: original).isEmpty else { return (nil, nil) }
    }
    return (EmulatorEdit(revision: configuration.revision, settings: values, profileID: replacement?.id), nil)
  }
}
