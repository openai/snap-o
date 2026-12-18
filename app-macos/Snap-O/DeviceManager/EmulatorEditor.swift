import SwiftUI

struct EmulatorEditor: View {
  let manager: DeviceManager
  let device: ManagedEmulator?

  private enum Page {
    case images
    case profiles(EmulatorSystemImage)
    case create(EmulatorSystemImage, EmulatorProfile)
    case edit(ManagedEmulator)

    var showsList: Bool {
      switch self {
      case .images, .profiles: true
      case .create, .edit: false
      }
    }
  }

  @Environment(\.dismiss)
  private var dismiss
  @State private var page: Page
  @State private var hasAppeared = false
  @State private var images = EmulatorImagePicker.Selection()
  @State private var profiles = EmulatorProfilePicker.Selection()
  @State private var creation = EmulatorSettings()
  @State private var suggestion = ""
  @State private var draft: EmulatorEditDraft?
  @State private var defaults: [DefaultsKey: EmulatorSettings] = [:]
  @State private var loadAttempt = UUID()
  @State private var error: String?
  @State private var saving: Task<Void, Never>?

  init(manager: DeviceManager, device: ManagedEmulator?) {
    self.manager = manager
    self.device = device
    _page = State(initialValue: device.map(Page.edit) ?? .images)
  }

  private struct DefaultsKey: Hashable {
    let profileID: String
    let imageID: String
  }

  private var defaultsKey: DefaultsKey? {
    if case .create(let image, let profile) = page {
      return DefaultsKey(profileID: profile.id, imageID: image.id)
    }
    guard let draft, !draft.profileID.isEmpty, let image = draft.configuration.image else { return nil }
    return DefaultsKey(profileID: draft.profileID, imageID: image.id)
  }

  /// Nil while we wait for the SDK. Older AVDs can have no profile to look up.
  private var currentDefaults: EmulatorSettings? {
    guard let key = defaultsKey else { return EmulatorSettings() }
    return defaults[key]
  }

  private var serials: [String] {
    manager.connectedDevices.filter(\.isLocalEmulator).map(\.id)
  }

  /// Fit a dated Canary, its distribution, and the page size. Intel rows also show the ABI.
  private static let creationWidth: CGFloat = EmulatorSystemImage.showsABI ? 612 : 556

  var body: some View {
    VStack {
      switch page {
      case .images:
        EmulatorImagePicker(client: manager.client, selection: $images) { image in
          if profiles.imageID != image.id { profiles = .init(imageID: image.id) }
          page = .profiles(image)
        }
      case .profiles(let image):
        EmulatorProfilePicker(
          client: manager.client, selection: $profiles, image: image, configuration: draft?.configuration,
          awaitingDefaults: currentDefaults == nil, back: { page = device.map(Page.edit) ?? .images },
          create: { showCreation(image, profile: $0) }, replace: selectReplacement
        )
      case .create(let image, let profile):
        createPage(image, profile: profile)
      case .edit(let device):
        editPage(device)
      }
    }
    .padding(24)
    .frame(minWidth: device == nil ? Self.creationWidth : 492, maxWidth: .infinity, minHeight: page.showsList ? 404 : nil)
    // Fitting both axes at presentation makes the sheet resizable. Then fit each form while keeping the user's width.
    .presentationSizing(.form.fitted(horizontal: !hasAppeared, vertical: true).sticky(horizontal: true, vertical: page.showsList))
    .onAppear { hasAppeared = true }
    .interactiveDismissDisabled(saving != nil)
    .disabled(manager.isShuttingDown || saving != nil)
    .task(id: defaultsKey) { await loadDefaults() }
    .onDisappear { saving?.cancel() }
  }

  private func showCreation(_ image: EmulatorSystemImage, profile: EmulatorProfile) {
    let name = suggestedName(for: profile.name + " " + image.version)
    if creation.name == suggestion { creation.name = name }
    suggestion = name
    error = nil
    page = .create(image, profile)
  }

  private func suggestedName(for base: String) -> String {
    let used = Set(manager.emulators.map { $0.avdName.lowercased() })
    for index in 1 ... (used.count + 1) {
      let name = index == 1 ? base : base + " (\(index))"
      if !used.contains(EmulatorSettings(name: name).avdName.lowercased()) { return name }
    }
    return base
  }

  private func createPage(_ image: EmulatorSystemImage, profile: EmulatorProfile) -> some View {
    let settings = creation.forProfile(profile)
    let validation = settings.validationError(image: image) ?? nameConflict(settings.avdName)
    return EmulatorEditorPage(
      title: device == nil ? "Configure Emulator" : "Create Emulator",
      subtitle: profile.name + " · " + image.label(),
      step: device == nil ? 3 : nil, message: error ?? validation, feedback: saving == nil ? nil : .progress("Creating emulator"),
      back: ("Back to Hardware Profiles", { page = .profiles(image) })
    ) {
      EmulatorSettingsFields(settings: $creation, client: manager.client, profile: profile, defaults: currentDefaults)
    } action: {
      Button("Create") {
        let request = EmulatorCreation(profileID: profile.id, imageID: image.id, settings: creation.forProfile(profile))
        save { try await manager.client.createEmulator(request) }
      }
      .disabled(validation != nil)
    }
    .onChange(of: creation) { error = nil }
  }

  private func nameConflict(_ name: String) -> String? {
    if manager.emulators.contains(where: { $0.avdName.caseInsensitiveCompare(name) == .orderedSame }) {
      return "An emulator named “\(name)” already exists. Choose another name."
    }
    return nil
  }

  private func selectReplacement(_ profile: EmulatorProfile) {
    guard let device else { return }
    draft?.selectProfile(profile, defaults: currentDefaults)
    error = nil
    page = .edit(device)
  }

  private func editPage(_ device: ManagedEmulator) -> some View {
    let current = manager.emulators.first { $0.id == device.id }
    let stopped = current?.isStopped == true && manager.actions[device.id] == nil
    let prepared = draft?.prepareSave(defaults: currentDefaults)
    let validation = current == nil ? "This emulator no longer exists." : prepared?.error
    return EmulatorEditorPage(
      title: "Edit Emulator", subtitle: draft?.configuration.imageDescription ?? "Loading configuration",
      message: error ?? validation, feedback: current.flatMap(editFeedback)
    ) {
      EmulatorSettingsFields(
        settings: Binding($draft)?.settings ?? .constant(EmulatorSettings(name: device.title)),
        client: manager.client,
        profile: draft?.replacement,
        defaults: currentDefaults,
        configuration: draft?.configuration
      ) {
        guard let draft, let image = draft.configuration.image else { return }
        profiles.filter = .init(id: draft.profileID)
        error = nil
        page = .profiles(image)
      }
      .disabled(draft == nil)
    } action: {
      if draft == nil, error != nil {
        Button("Try Again") { loadAttempt = UUID() }
      } else {
        Button("Save") {
          guard let request = draft?.prepareSave(defaults: currentDefaults).request else { return }
          save { try await manager.client.saveEmulatorConfiguration(device.id, edit: request, serials: serials) }
        }
        .disabled(!stopped || prepared?.request == nil)
      }
    }
    .onChange(of: draft?.settings) { error = nil }
    .onChange(of: stopped) {
      if stopped, draft != nil { error = nil }
    }
    .task(id: loadAttempt) { await load(device) }
  }

  private func editFeedback(_ device: ManagedEmulator) -> EmulatorEditorFeedback? {
    if saving != nil { return .progress("Saving settings") }
    let action = manager.actions[device.id]
    if device.isStopping(during: action) { return .progress("Stopping emulator") }
    if device.canStop, action == nil {
      return .stop {
        error = nil
        manager.stop(device) { error = $0 }
      }
    }
    if let status = manager.startupStatus(for: device) { return .progress(status) }
    return device.isStopped ? nil : .note("Emulator unavailable")
  }

  private func load(_ device: ManagedEmulator) async {
    guard draft == nil else { return }
    error = nil
    do {
      let config = try await manager.client.emulatorConfiguration(device.id)
      try Task.checkCancellation()
      draft = EmulatorEditDraft(config)
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }

  private func loadDefaults() async {
    guard let key = defaultsKey, defaults[key] == nil else { return }
    // Older AVDs can still be edited if the SDK no longer ships their profile.
    let result = try? await manager.client.emulatorDefaults(profileID: key.profileID, imageID: key.imageID)
    if !Task.isCancelled { defaults[key] = result ?? EmulatorSettings() }
  }

  private func save(_ operation: @escaping () async throws -> ManagedEmulator) {
    guard saving == nil, !manager.isShuttingDown else { return }
    error = nil
    saving = Task {
      defer { saving = nil }
      do {
        let saved = try await operation()
        manager.didSaveEmulator(saved)
        if !Task.isCancelled { dismiss() }
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}

enum EmulatorEditorFeedback: View {
  case note(String)
  case progress(String)
  case stop(() -> Void)

  var body: some View {
    switch self {
    case .note(let text):
      Text(text).font(.callout).foregroundStyle(.secondary)
    case .progress(let text):
      ProgressView().controlSize(.small)
      Text(text)
    case .stop(let action):
      HStack(spacing: 4) {
        Image(systemName: "info.circle.fill")
          .font(.title3).foregroundStyle(.blue).accessibilityHidden(true)
        Text("Can’t save changes while running.").font(.callout.weight(.medium))
      }
      Button("Stop", action: action).accessibilityLabel("Stop Emulator")
    }
  }
}

/// The wizard and editor use the same header, feedback, and keyboard actions.
struct EmulatorEditorPage<Content: View, Action: View>: View {
  let title: String
  var subtitle: String?
  var step: Int?
  var message: String?
  var feedback: EmulatorEditorFeedback?
  var cancel: (() -> Void)?
  var back: (label: String, action: () -> Void)?
  @ViewBuilder let content: () -> Content
  /// Return can invoke the original button action. Read the current selection or draft inside that action.
  @ViewBuilder let action: () -> Action

  @Environment(\.dismiss)
  private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      header
      content()
      if let message {
        Text(message).foregroundStyle(.red).font(.callout)
          .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        feedback
        Spacer()
        Button("Cancel", role: .cancel) {
          if let cancel { cancel() } else { dismiss() }
        }
        .keyboardShortcut(.cancelAction)
        action().keyboardShortcut(.defaultAction)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 12) {
      if let back {
        Button(action: back.action) {
          Label(back.label, systemImage: "chevron.backward")
            .labelStyle(.iconOnly)
            .font(SnapOToolbarStyle.iconFont)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .help(back.label)
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline) {
          Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
          if let step {
            Spacer()
            Text("\(step) of 3").font(.callout).foregroundStyle(.secondary)
          }
        }
        if let subtitle {
          Text(subtitle).foregroundStyle(.secondary).font(.callout)
        }
      }
    }
  }
}
