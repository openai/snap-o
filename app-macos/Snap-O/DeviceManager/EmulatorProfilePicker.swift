import SwiftUI

struct EmulatorProfilePicker: View {
  struct Selection {
    var imageID: String?
    var filter = EmulatorPickerFilter()
    var profiles: [EmulatorProfile]?

    var choices: [EmulatorProfile] {
      let words = filter.words
      return profiles?.filter { $0.matches(words) } ?? []
    }
  }

  let client: AndroidHostClient
  @Binding var selection: Selection
  let image: EmulatorSystemImage
  let configuration: EmulatorConfiguration?
  let awaitingDefaults: Bool
  let back: () -> Void
  let create: (EmulatorProfile) -> Void
  let replace: (EmulatorProfile) -> Void

  @State private var attempt = UUID()
  @State private var error: String?

  var body: some View {
    let editing = configuration != nil
    let choices = selection.choices
    let profile = selection.filter.selected(in: choices)
    let separate = needsNewDevice(profile)
    EmulatorEditorPage(
      title: "Choose a Hardware Profile", subtitle: configuration?.imageDescription ?? image.family.title + " · " + image.label(),
      step: editing ? nil : 2, message: error, feedback: separate ? .note("This display layout needs a new emulator.") : nil,
      cancel: editing ? back : nil, back: editing ? nil : ("Back to System Images", back)
    ) {
      EmulatorPicker(
        filter: $selection.filter, prompt: "Filter by name or display", label: "hardware profiles",
        choices: choices, loading: selection.profiles == nil && error == nil
      ) { selected in
        Table(choices, selection: selected) {
          TableColumn("Profile") { item in
            Text(item.name).help(item.name)
          }
          TableColumn("Size") { Text($0.details?.size ?? "—") }.width(50)
          TableColumn("Resolution") { Text($0.details?.resolution ?? "—") }.width(96)
          TableColumn("Density") { Text($0.details?.dpi ?? "—") }.width(64)
        }
        .tableStyle(.bordered(alternatesRowBackgrounds: false))
        .monospacedDigit()
      }
    } action: {
      if error != nil {
        Button("Try Again") { attempt = UUID() }
      } else {
        let title = editing ? (separate ? "Create New…" : "Use Profile") : "Continue"
        Button(title) {
          guard let profile = selection.filter.selected(in: selection.choices) else { return }
          selection.filter.id = profile.id
          if editing, !needsNewDevice(profile) { replace(profile) } else { create(profile) }
        }
        .disabled(profile == nil || (!separate && awaitingDefaults))
      }
    }
    .task(id: attempt) {
      guard selection.profiles == nil else { return }
      error = nil
      do {
        let profiles = try await client.emulatorProfiles(imageID: image.id, replacing: editing)
        try Task.checkCancellation()
        selection.profiles = profiles
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }

  private func needsNewDevice(_ profile: EmulatorProfile?) -> Bool {
    guard let profile, profile.id != configuration?.profileID, let disk = configuration?.dataDisk else { return false }
    return !disk.layout.canChange(to: profile.displayLayout)
  }
}

extension EmulatorProfile {
  func matches(_ words: [Substring]) -> Bool {
    if words.isEmpty { return true }
    let description = [name, details?.size, details?.resolution, details?.dpi].compactMap(\.self).joined(separator: "|")
      .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "×", with: "x")
    return words.allSatisfy { word in description.localizedStandardContains(word.replacingOccurrences(of: "×", with: "x")) }
  }
}

extension EmulatorProfileDetails {
  var display: String {
    [size, resolution].compactMap(\.self).joined(separator: " · ")
  }

  var size: String? {
    diagonal.map { $0.formatted(.number.precision(.fractionLength(0 ... 2))) + "″" }
  }

  var resolution: String {
    "\(width) × \(height)"
  }

  var dpi: String? {
    density.map { "\($0) dpi" }
  }
}
