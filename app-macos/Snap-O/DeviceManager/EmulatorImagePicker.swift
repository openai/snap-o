import SwiftUI

struct EmulatorImagePicker: View {
  struct Selection {
    var family = EmulatorFamily.mobile
    var filter = EmulatorPickerFilter()
    var images: [EmulatorSystemImage]?
    var hasCatalog = false

    var families: [EmulatorFamily] {
      guard hasCatalog, let images else { return EmulatorFamily.allCases }
      let supported = Set(images.map(\.family))
      return EmulatorFamily.allCases.filter(supported.contains)
    }

    var choices: [EmulatorSystemImage] {
      let words = filter.words
      return images?.filter { $0.family == family && $0.matches(words) } ?? []
    }
  }

  let client: AndroidHostClient
  @Binding var selection: Selection
  let advance: (EmulatorSystemImage) -> Void

  @State private var catalogError: String?
  @State private var attempt = UUID()
  @State private var installation: ImageInstallation?
  @State private var installError: String?

  var body: some View {
    VStack {
      if let installation, let terms = installation.terms {
        license(terms, installation: installation)
      } else {
        imagePage
      }
    }
    .interactiveDismissDisabled(installation != nil)
    .sheet(isPresented: reviewingPackages) {
      if let installation, let packages = installation.packages {
        SystemImageDownloadReview(image: installation.image, packages: packages, respond: installation.respond)
      }
    }
    .task(id: attempt) { await loadImages() }
    .task(id: installation?.id) {
      if let installation { await install(installation) }
    }
  }

  private var reviewingPackages: Binding<Bool> {
    Binding(get: { installation?.packages != nil }, set: { visible in
      if !visible, installation?.packages != nil { installation?.respond(false) }
    })
  }

  private var imagePage: some View {
    let choices = selection.choices
    let current = selection.filter.selected(in: choices)
    return EmulatorEditorPage(title: "Choose a System Image", step: 1, message: installError) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 20) {
          deviceTypes
          EmulatorPicker(
            filter: $selection.filter, prompt: "Filter by API, image, or variant", label: "system images",
            choices: choices, loading: !selection.hasCatalog && catalogError == nil, loadingHelp: "Checking for downloadable images"
          ) { selected in
            List(selection: selected) {
              imageSection("Installed", choices: choices.filter(\.isInstalled), selected: current?.id)
              imageSection("Available to download", choices: choices.filter { !$0.isInstalled }, selected: current?.id)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListHeaderHeight, 20)
            .environment(\.defaultMinListRowHeight, 24)
          }
        }
        .disabled(selection.images == nil || installation != nil)
        if let catalogError {
          HStack {
            Text(catalogError).foregroundStyle(.secondary).font(.callout)
              .fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { attempt = UUID() }
          }
        }
      }
    } action: {
      Button("Continue") {
        guard installation == nil, let current = selection.filter.selected(in: selection.choices), current.isInstalled else { return }
        selection.filter.id = current.id
        advance(current)
      }
      .disabled(current?.isInstalled != true || installation != nil)
    }
    .onChange(of: current?.id) { installError = nil }
    .onChange(of: selection.family) { selection.filter = .init() }
  }

  private var deviceTypes: some View {
    List(selection.families, id: \.self, selection: $selection.family) { item in
      HStack(spacing: 8) {
        Image(systemName: item.symbol)
          .font(.system(size: 14))
          .frame(width: 20)
          .accessibilityHidden(true)
        Text(item.title).fixedSize()
      }
      .tag(item)
      .listRowSeparator(.hidden)
    }
    .listStyle(.inset)
    .scrollContentBackground(.hidden)
    .environment(\.defaultMinListRowHeight, 30)
    // Align the inset selection with the edge of the image picker.
    .padding(-10)
    .frame(width: 136)
    .accessibilityLabel("Device type")
  }

  @ViewBuilder
  private func imageSection(_ title: String, choices: [EmulatorSystemImage], selected: String?) -> some View {
    if !choices.isEmpty {
      Section {
        ForEach(choices) { item in
          imageRow(item, selected: item.id == selected)
            .tag(item.id)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
            .listRowSeparator(.hidden)
        }
      } header: {
        Text(title).padding(.top, 4).padding(.leading, 4)
      }
    }
  }

  private func imageRow(_ item: EmulatorSystemImage, selected: Bool) -> some View {
    let observer = installation?.id == item.id ? installation : nil
    let status = observer?.status ?? (item.isInstalled ? "Installed" : "Download required")
    return HStack(spacing: 6) {
      imageAction(item, installation: observer)
        .frame(width: 26, height: 24)
      HStack(spacing: 10) {
        Text(item.release).fontWeight(.medium).monospacedDigit()
          .frame(minWidth: item.release.hasPrefix("Canary") ? 116 : 74, alignment: .leading)
          .fixedSize()
        Text(item.name).frame(maxWidth: .infinity, alignment: .leading)
        if !item.detail.isEmpty {
          Text(item.detail).font(.callout)
            .foregroundStyle(selected ? .primary : .secondary)
        }
      }
      .lineLimit(1)
      .help(item.label() + "\n" + item.id)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.label(separator: ", "))
    .accessibilityValue(status)
    .accessibilityActions {
      if !item.isInstalled, installation == nil {
        Button("Download") { download(item) }
      }
    }
  }

  @ViewBuilder
  private func imageAction(_ item: EmulatorSystemImage, installation: ImageInstallation?) -> some View {
    if item.isInstalled {
      Color.clear
    } else if let installation {
      if let percent = installation.percent, percent < 100 {
        Text("\(percent)%").font(.subheadline).monospacedDigit()
      } else {
        ProgressView().controlSize(.small)
      }
    } else {
      ImageDownloadButton(label: "Download \(item.label(separator: ", "))") { download(item) }
    }
  }

  private func license(_ terms: String, installation: ImageInstallation) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("Android SDK License").font(.title2.bold())
      ScrollView {
        Text(verbatim: terms).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(minHeight: 240, idealHeight: 280, maxHeight: .infinity)
      HStack {
        Spacer()
        Button("Decline", role: .cancel) { installation.respond(false) }.keyboardShortcut(.cancelAction)
        Button("Accept and Continue") { installation.respond(true) }
      }
    }
  }

  private func loadImages() async {
    guard !selection.hasCatalog else { return }
    catalogError = nil
    do {
      if selection.images == nil {
        let installed = try await client.systemImages(installedOnly: true)
        try Task.checkCancellation()
        selection.images = installed
        selection.filter.id = selection.choices.first?.id
      }
      let catalog = try await client.systemImages(installedOnly: false)
      try Task.checkCancellation()
      selection.images = catalog
      selection.hasCatalog = true
      if !selection.families.contains(selection.family), let family = selection.families.first {
        selection.family = family
      }
    } catch {
      if !Task.isCancelled { catalogError = error.localizedDescription }
    }
  }

  private func download(_ image: EmulatorSystemImage) {
    guard !image.isInstalled, installation == nil else { return }
    installError = nil
    selection.filter.id = image.id
    installation = ImageInstallation(image: image)
  }

  private func install(_ observer: ImageInstallation) async {
    defer {
      observer.finish()
      installation = nil
    }
    do {
      let installed = try await client.installSystemImage(observer.id, observer: observer)
      try Task.checkCancellation()
      if let index = selection.images?.firstIndex(where: { $0.id == installed.id }) {
        selection.images?[index] = installed
        selection.images?.sort(by: EmulatorSystemImage.precedes)
      }
    } catch {
      if !Task.isCancelled, !observer.declined { installError = error.localizedDescription }
    }
  }
}

@Observable
@MainActor
private final class ImageInstallation: NSObject, SystemImageInstallObserver {
  let image: EmulatorSystemImage
  var id: String {
    image.id
  }

  private(set) var percent: Int?
  private(set) var terms: String?
  private(set) var packages: [SDKPackageChange]?
  private(set) var declined = false
  private var reply: (@Sendable (Bool) -> Void)?
  private var finished = false

  init(image: EmulatorSystemImage) {
    self.image = image
  }

  var status: String {
    percent.map { "Installing image, \($0)%" } ?? "Installing image"
  }

  nonisolated func progress(_ percent: Int) {
    Task { @MainActor in self.percent = percent }
  }

  nonisolated func reviewPackages(_ packages: Data, reply: @escaping @Sendable (Bool) -> Void) {
    Task { @MainActor in
      guard !self.finished, let changes = try? JSONDecoder().decode([SDKPackageChange].self, from: packages) else { return reply(false) }
      self.reply = reply
      self.packages = changes
    }
  }

  nonisolated func reviewLicense(_ text: String, reply: @escaping @Sendable (Bool) -> Void) {
    Task { @MainActor in
      guard !self.finished else { return reply(false) }
      self.reply = reply
      self.terms = text
    }
  }

  func respond(_ accept: Bool) {
    declined = !accept
    reply?(accept)
    reply = nil
    terms = nil
    packages = nil
  }

  func finish() {
    finished = true
    respond(false)
  }
}

private struct ImageDownloadButton: View {
  let label: String
  let action: () -> Void

  @Environment(\.backgroundProminence)
  private var prominence
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: hovered ? "arrow.down.circle.fill" : "arrow.down.circle")
        .font(.system(size: 16))
        .foregroundStyle(prominence == .increased ? Color.primary : Color.accentColor)
        .frame(width: 26, height: 24)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .help(label)
    .accessibilityLabel(label)
  }
}

extension EmulatorFamily {
  var title: String {
    switch self {
    case .mobile: "Phone & tablet"
    case .wear: "Wear OS"
    case .tv: "TV"
    case .automotive: "Automotive"
    case .desktop: "Desktop"
    case .xr: "XR"
    case .glasses: "AI glasses"
    }
  }

  var symbol: String {
    switch self {
    case .mobile: "iphone"
    case .wear: "applewatch"
    case .tv: "tv"
    case .automotive: "car"
    case .desktop: "desktopcomputer"
    case .xr: "visionpro"
    case .glasses: "eyeglasses"
    }
  }
}
