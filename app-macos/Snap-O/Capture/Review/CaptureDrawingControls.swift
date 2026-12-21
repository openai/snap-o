import SwiftUI

struct CaptureDrawingControls: View {
  let review: CaptureReviewState
  @Binding var penInk: CaptureInk
  @Binding var highlighterInk: CaptureInk
  @State private var showsTools = false

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        historyButtons
        toolButtons.layoutPriority(1)
      }
      HStack(spacing: 8) {
        historyButtons
        toolMenu()
      }
      toolMenu(includesHistory: true)
    }
  }

  private var toolButtons: some View {
    HStack(spacing: 0) {
      Button {
        review.selectTool(.pointer)
      } label: {
        CaptureToolLabel(tool: .pointer, ink: nil, selected: review.tool == .pointer)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Pointer")
      .accessibilityAddTraits(review.tool == .pointer ? .isSelected : [])
      .help("Pointer (V) · Crop or drag")
      toolButton(.pen, ink: $penInk)
      toolButton(.highlighter, ink: $highlighterInk)
    }
    .snapOToolbarGroupStyle(horizontalPadding: 3)
  }

  private var activeInk: CaptureInk? {
    switch review.tool {
    case .pointer: nil
    case .pen: penInk
    case .highlighter: highlighterInk
    }
  }

  private func toolMenu(includesHistory: Bool = false) -> some View {
    Button { showsTools.toggle() } label: {
      HStack(spacing: 0) {
        CaptureToolLabel(tool: review.tool, ink: activeInk, selected: false)
          .frame(width: 26)
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .frame(width: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .glassEffect(.regular.interactive(), in: Capsule())
    .help("Drawing Tools")
    .accessibilityLabel("Drawing Tools")
    .accessibilityValue(review.tool.title)
    .popover(isPresented: $showsTools, arrowEdge: .bottom) {
      VStack(spacing: 0) {
        toolRow(.pointer)
        toolRow(.pen, ink: $penInk)
        toolRow(.highlighter, ink: $highlighterInk)
        if includesHistory {
          Divider().padding(.vertical, 4)
          historyActions(inMenu: true)
        }
      }
      .frame(minWidth: 188)
      .fixedSize()
      .padding(6)
      .buttonStyle(ToolMenuButtonStyle())
    }
  }

  private func toolRow(_ tool: CaptureReviewTool, ink: Binding<CaptureInk>? = nil) -> some View {
    let select = {
      review.selectTool(tool)
      showsTools = false
    }
    return HStack(spacing: 0) {
      Button(action: select) {
        menuLabel(tool.title, symbol: tool.symbol, selected: review.tool == tool)
      }
      .accessibilityLabel(tool.title)
      .accessibilityAddTraits(review.tool == tool ? .isSelected : [])
      .keyboardShortcut(KeyEquivalent(Character(tool.shortcut)), modifiers: [])
      if let ink {
        Divider().frame(height: 16)
        ToolColorButton(tool: tool, ink: ink, select: select)
      }
    }
  }

  private func menuLabel(_ title: String, symbol: String, selected: Bool = false) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark")
        .font(.system(size: 11, weight: .semibold))
        .opacity(selected ? 1 : 0)
        .accessibilityHidden(true)
      Image(systemName: symbol).frame(width: 16)
      Text(title)
      Spacer(minLength: 8)
    }
  }

  private var historyButtons: some View {
    HStack(spacing: 0) { historyActions(inMenu: false) }
      .snapOToolbarGroupStyle()
  }

  @ViewBuilder
  private func historyActions(inMenu: Bool) -> some View {
    Button {
      review.undo()
      showsTools = false
    } label: {
      historyLabel(review.undoTitle, symbol: "arrow.uturn.backward", inMenu: inMenu)
    }
    .disabled(review.undoName == nil)
    .help("\(review.undoTitle) (⌘Z)")
    .accessibilityLabel(review.undoTitle)

    Button {
      review.redo()
      showsTools = false
    } label: {
      historyLabel(review.redoTitle, symbol: "arrow.uturn.forward", inMenu: inMenu)
    }
    .disabled(review.redoName == nil)
    .help("\(review.redoTitle) (⇧⌘Z)")
    .accessibilityLabel(review.redoTitle)
  }

  @ViewBuilder
  private func historyLabel(_ title: String, symbol: String, inMenu: Bool) -> some View {
    if inMenu {
      menuLabel(title, symbol: symbol)
    } else {
      Image(systemName: symbol)
        .resizable()
        .scaledToFit()
        .frame(height: CaptureReviewLayout.toolbarIconHeight)
        .frame(minWidth: 22, maxWidth: 34, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
  }

  private func toolButton(_ tool: CaptureReviewTool, ink: Binding<CaptureInk>) -> some View {
    CaptureToolButton(tool: tool, ink: ink, selected: review.tool == tool) {
      review.selectTool(tool)
    }
  }
}

private struct ToolMenuButtonStyle: ButtonStyle {
  @State private var hovered = false
  @Environment(\.isEnabled)
  private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let hoverOpacity = hovered && isEnabled ? 0.08 : 0
    return configuration.label
      .padding(.horizontal, 8)
      .frame(height: 28)
      .contentShape(Rectangle())
      .background(.primary.opacity(configuration.isPressed ? 0.14 : hoverOpacity), in: RoundedRectangle(cornerRadius: 6))
      .onHover { hovered = $0 }
  }
}

private struct ToolColorButton: View {
  let tool: CaptureReviewTool
  @Binding var ink: CaptureInk
  let select: () -> Void
  @State private var showsColors = false

  var body: some View {
    Button { showsColors.toggle() } label: {
      HStack(spacing: 6) {
        ink.swatch.frame(width: 14, height: 14)
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityLabel("\(tool.title) Color")
    .accessibilityValue(ink.title)
    .help("Choose \(tool.title) Color")
    .popover(isPresented: $showsColors, arrowEdge: .trailing) {
      CaptureInkPalette(ink: $ink) {
        showsColors = false
        select()
      }
    }
  }
}

private extension CaptureReviewTool {
  var symbol: String {
    switch self {
    case .pointer: "cursorarrow"
    case .pen: "pencil"
    case .highlighter: "highlighter"
    }
  }
}

private struct CaptureToolLabel: View {
  let tool: CaptureReviewTool
  let ink: CaptureInk?
  let selected: Bool

  var body: some View {
    let offset: CGFloat = tool == .pointer ? 0 : -0.5
    ZStack {
      // Crop the highlighter's built-in rule so the two nibs have equal height.
      Image(systemName: tool.symbol)
        .resizable()
        .scaledToFit()
        .frame(height: CaptureReviewLayout.toolbarIconHeight + (tool == .highlighter ? 4 : 0))
        .frame(height: CaptureReviewLayout.toolbarIconHeight, alignment: .top)
        .clipped()
        .offset(x: offset, y: offset)
      if let ink {
        ink.swatch
          .frame(width: 6, height: 6)
          .offset(x: tool == .highlighter ? 5.5 : 5, y: 6.5)
      }
    }
    .frame(minWidth: 26, maxWidth: 35, maxHeight: .infinity)
    .background(selected ? Color.primary.opacity(0.13) : .clear, in: Capsule())
    .padding(.vertical, 1)
    .contentShape(Rectangle())
  }
}

private struct CaptureToolButton: View {
  let tool: CaptureReviewTool
  @Binding var ink: CaptureInk
  let selected: Bool
  let select: () -> Void
  @State private var showsColors = false

  var body: some View {
    Button(action: select) {
      CaptureToolLabel(tool: tool, ink: ink, selected: selected)
    }
    .buttonStyle(PressForColors { showsColors = true })
    .popover(isPresented: $showsColors, arrowEdge: .bottom) {
      CaptureInkPalette(ink: $ink) {
        showsColors = false
        select()
      }
    }
    .contextMenu { Button("Choose Color…") { showsColors = true } }
    .accessibilityLabel(tool.title)
    .accessibilityValue(ink.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityAction(named: "Choose Color") { showsColors = true }
    .help("\(tool.title) (\(tool.shortcut.uppercased())) · Hold to choose a color")
  }

  private struct PressForColors: PrimitiveButtonStyle {
    let showColors: () -> Void

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .gesture(
          LongPressGesture(minimumDuration: 0.35).exclusively(before: TapGesture())
            .onEnded { action in
              switch action {
              case .first: showColors()
              case .second: configuration.trigger()
              }
            }
        )
        .accessibilityAction { configuration.trigger() }
    }
  }
}

private struct CaptureInkPalette: View {
  @Binding var ink: CaptureInk
  let select: () -> Void

  var body: some View {
    HStack(spacing: 2) {
      ForEach(CaptureInk.allCases, id: \.self) { color in
        Button {
          ink = color
          select()
        } label: {
          color.swatch
            .frame(width: 20, height: 20)
            .padding(3)
            .overlay {
              if ink == color { Circle().strokeBorder(.primary, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(color.title)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(ink == color ? .isSelected : [])
      }
    }
    .padding(8)
  }
}

private extension CaptureInk {
  var swatch: some View {
    Circle()
      .fill(Color(cgColor: color))
      .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75) }
  }

  var title: String {
    rawValue.capitalized
  }
}

extension CaptureReviewState {
  var undoTitle: String {
    undoName.map { "Undo \($0)" } ?? "Undo"
  }

  var redoTitle: String {
    redoName.map { "Redo \($0)" } ?? "Redo"
  }
}
