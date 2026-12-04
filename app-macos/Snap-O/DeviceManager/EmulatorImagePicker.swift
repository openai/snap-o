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

  var body: some View {
    let choices = selection.choices
    let current = selection.filter.selected(in: choices)
    return EmulatorEditorPage(title: "Choose a System Image", step: 1) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 20) {
          deviceTypes
          EmulatorPicker(
            filter: $selection.filter, prompt: "Filter by API, image, or variant", label: "system images",
            choices: choices, loading: !selection.hasCatalog && catalogError == nil
          ) { selected in
            List(selection: selected) {
              ForEach(choices) { item in
                imageRow(item, selected: item.id == current?.id).tag(item.id)
                  .listRowSeparator(.hidden)
              }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListHeaderHeight, 20)
            .environment(\.defaultMinListRowHeight, 24)
          }
        }
        .disabled(selection.images == nil)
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
        guard let current = selection.filter.selected(in: selection.choices), current.isInstalled else { return }
        selection.filter.id = current.id
        advance(current)
      }
      .disabled(current?.isInstalled != true)
    }
    .task(id: attempt) { await loadImages() }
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

  private func imageRow(_ item: EmulatorSystemImage, selected: Bool) -> some View {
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
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.label(separator: ", "))
  }

  private func loadImages() async {
    guard !selection.hasCatalog else { return }
    catalogError = nil
    do {
      let catalog = try await client.systemImages(installedOnly: true)
      try Task.checkCancellation()
      selection.images = catalog
      selection.filter.id = selection.choices.first?.id
      selection.hasCatalog = true
      if !selection.families.contains(selection.family), let family = selection.families.first {
        selection.family = family
      }
    } catch {
      if !Task.isCancelled { catalogError = error.localizedDescription }
    }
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
