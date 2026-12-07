import SwiftUI

struct EmulatorSettingsFields: View {
  @Binding var settings: EmulatorSettings
  let client: AndroidHostClient
  let profile: EmulatorProfile?
  let defaults: EmulatorSettings?
  var configuration: EmulatorConfiguration?
  var changeProfile: (() -> Void)?

  @FocusState private var nameFocused: Bool
  @State private var nameSelection: TextSelection?
  @State private var webcams: [EmulatorWebcam] = []

  private var profileName: String {
    profile?.name ?? configuration?.profile ?? "—"
  }

  private var details: EmulatorProfileDetails? {
    profile?.details ?? configuration?.details
  }

  private var cameras: [EmulatorCamera] {
    guard profile != nil || configuration != nil else { return [] }
    return EmulatorCamera.available(family: profile?.family ?? configuration?.image?.family, details: details)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      nameField
      if let changeProfile { profileField(changeProfile) }
      HStack(spacing: 12) {
        resourceField("RAM (MB)", field: \.memoryMB, unit: "MB")
        resourceField("CPU cores", field: \.cores, unit: defaults?.cores == "1" ? "core" : "cores")
        storageField
      }
      HStack(spacing: 12) {
        graphicsField
        bootField
      }
      if !cameras.isEmpty {
        HStack(spacing: 12) {
          ForEach(cameras, id: \.self) { cameraField($0) }
        }
        .task {
          if let list = try? await client.emulatorWebcams(), !Task.isCancelled { webcams = list }
        }
      }
      Toggle("Hardware keyboard", isOn: $settings.keyboard)
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private func profileField(_ change: @escaping () -> Void) -> some View {
    field("Hardware profile", note: profile == nil ? nil : "Cold boot on next start") {
      HStack {
        Text(profileName).lineLimit(1).layoutPriority(1)
        if let details {
          Text(details.display).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer()
        Button("Change…", action: change)
          .accessibilityLabel("Change hardware profile")
          .disabled(configuration?.image == nil)
          .help(configuration?.image == nil ? "The SDK could not identify this emulator’s system image." : "")
      }
    }
  }

  private func field(_ title: String, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text(title).font(.callout.weight(.medium)).fixedSize()
        if let note {
          Spacer(minLength: 6)
          Text(note).font(.caption).foregroundStyle(.secondary).fixedSize()
        }
      }
      .accessibilityHidden(true)
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var nameField: some View {
    field("Emulator name") {
      TextField("Emulator name", text: $settings.name, selection: $nameSelection)
        .focused($nameFocused)
        .task {
          guard changeProfile == nil else { return }
          await Task.yield()
          guard !Task.isCancelled else { return }
          nameFocused = true
          let name = settings.name
          nameSelection = TextSelection(range: name.startIndex ..< name.endIndex)
        }
        .onDisappear { nameSelection = nil }
        .accessibilityLabel("Emulator name")
    }
  }

  private var graphicsField: some View {
    field("Graphics") {
      Picker("Graphics", selection: $settings.graphics) {
        ForEach(EmulatorSettings.graphicsModes, id: \.id) { mode in
          Text(mode.title).tag(mode.id)
        }
        if let current = configuration?.settings.graphics, !EmulatorSettings.graphicsModes.contains(where: { $0.id == current }) {
          if current.lowercased() == "off" {
            if settings.graphics == current { Text("Legacy renderer").tag(current).selectionDisabled() }
          } else {
            Text(current).tag(current)
          }
        }
      }
      .labelsHidden()
      .buttonSizing(.flexible)
      .help(graphicsHelp)
    }
  }

  private var graphicsHelp: String {
    switch settings.graphics.lowercased() {
    case "auto": "The Android Emulator picks a renderer based on your Mac’s GPU and the system image."
    case "off": "This emulator uses a retired graphics setting. Choose Automatic to let the emulator select a renderer."
    default: ""
    }
  }

  private var bootField: some View {
    field("Startup") {
      Picker("Startup", selection: $settings.coldBoot) {
        Text("Quick Boot").tag(false)
        Text("Cold Boot").tag(true)
      }
      .labelsHidden()
      .buttonSizing(.flexible)
      .help(
        settings.coldBoot
          ? "Starts Android from power-off each time. Installed apps and data persist."
          : "Resumes the previous session when a saved snapshot is available."
      )
    }
  }

  private func cameraSource(_ camera: EmulatorCamera) -> String {
    settings.cameras[camera] ?? defaults?.cameras[camera] ?? camera.fallback
  }

  private func cameraField(_ camera: EmulatorCamera) -> some View {
    let title = camera == .front ? "Front camera" : "Back camera"
    let source = Binding(get: { cameraSource(camera) }, set: { settings.cameras[camera] = $0 })
    let otherSource = cameras.first { $0 != camera }.map(cameraSource)
    let current = source.wrappedValue
    return field(title) {
      Picker(title, selection: source) {
        Text("None").tag("none")
        Text("Emulated").tag("emulated")
        if camera == .back { Text("Virtual scene").tag("virtualscene") }
        if !webcams.isEmpty {
          Divider()
          ForEach(webcams) { webcam in
            Text("Webcam \(webcam.id.dropFirst(6)) · \(webcam.name)").tag(webcam.id).selectionDisabled(webcam.id == otherSource)
          }
        }
        if current.hasPrefix("webcam"), !webcams.contains(where: { $0.id == current }) {
          Text("Webcam \(current.dropFirst(6)) (unavailable)").tag(current)
        } else if !camera.supports(current) {
          Text(current).tag(current)
        }
      }
      .labelsHidden()
      .buttonSizing(.flexible)
      .help(cameraHelp(current))
    }
  }

  private func cameraHelp(_ source: String) -> String {
    switch source {
    case "emulated": "Shows the emulator’s test pattern."
    case "virtualscene": "Shows a 3D room rendered by the emulator."
    default: source
      .hasPrefix("webcam") ? "The emulator saves the camera number. Connecting or disconnecting a camera can change its number." : ""
    }
  }

  @ViewBuilder private var storageField: some View {
    let title = "Internal storage (GB)"
    if let configuration, let disk = configuration.dataDisk {
      let value = disk.capacityGB ?? configuration.settings.storageGB
      let size = value.isEmpty ? "Unknown" : "\(value) GB"
      let reason = "Storage size is fixed on first boot. Create a new emulator to use a different size."
      let help = disk.capacityGB == nil ? "Showing the configured size. \(reason)" : reason
      field("Internal storage") {
        HStack(spacing: 0) {
          Text(size).help(help)
          Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
            .frame(width: 20, height: 24)
            .contentShape(.rect)
            .help(help)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Internal storage")
        .accessibilityValue(size)
        .accessibilityHint(help)
      }
    } else {
      resourceField(title, field: \.storageGB, unit: "GB", note: "Space for apps and data, set on first boot.")
    }
  }

  private func resourceField(
    _ title: String, field: WritableKeyPath<EmulatorSettings, String>, unit: String, note: String = ""
  ) -> some View {
    let value = defaults?[keyPath: field] ?? ""
    let hint: String = if !value.isEmpty {
      "\(value) (default)"
    } else {
      profile != nil || configuration != nil ? "Default" : ""
    }
    let help = value.isEmpty ? "" : "\(profileName) defaults to \(value) \(unit)."
    return self.field(title) {
      TextField(title, text: $settings[dynamicMember: field], prompt: Text(hint))
        .accessibilityLabel(title)
        .help([note, help].filter { !$0.isEmpty }.joined(separator: " "))
    }
  }
}
