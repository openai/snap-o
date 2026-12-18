import SwiftUI

struct EmulatorPickerFilter {
  var id: String?
  var query = ""

  var words: [Substring] {
    query.split(whereSeparator: \.isWhitespace)
  }

  func selected<Item: Identifiable>(in choices: [Item]) -> Item? where Item.ID == String {
    choices.first { $0.id == id } ?? choices.first
  }
}

struct EmulatorPicker<Item: Identifiable & Equatable, Content: View>: View where Item.ID == String {
  @Binding var filter: EmulatorPickerFilter
  let prompt: String
  let label: String
  let choices: [Item]
  let loading: Bool
  var loadingHelp: String?
  @ViewBuilder let content: (Binding<String?>) -> Content

  @FocusState private var listFocused: Bool

  private var list: some View {
    let selected = filter.selected(in: choices)?.id
    return ScrollViewReader { reader in
      content(Binding(get: { selected }, set: { filter.id = $0 }))
        .onChange(of: choices, initial: true) {
          if let selected { reader.scrollTo(selected, anchor: .center) }
        }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        TextField(prompt, text: $filter.query)
          .textFieldStyle(.plain)
          .accessibilityLabel("Filter \(label)")
          .onKeyPress(.downArrow) {
            guard !choices.isEmpty else { return .ignored }
            listFocused = true
            return .handled
          }
        if !filter.query.isEmpty {
          Button("Clear filter", systemImage: "xmark.circle.fill") { filter.query = "" }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }
        if loading, !choices.isEmpty {
          ProgressView().controlSize(.small).help(loadingHelp ?? "Loading \(label)")
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 32)
      Divider()
      list
        .scrollContentBackground(.hidden)
        .accessibilityLabel(label.capitalized)
        .focused($listFocused)
        .overlay {
          if choices.isEmpty {
            if loading {
              HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading \(label)")
              }
            } else {
              Text(filter.query.isEmpty ? "No \(label) available" : "No matching \(label)").foregroundStyle(.secondary)
            }
          }
        }
    }
    .background(Color(nsColor: .textBackgroundColor))
    .clipShape(.rect(cornerRadius: 7))
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator, lineWidth: 1))
  }
}
