import SwiftUI

struct CaptureDrawingControls: View {
  let review: CaptureReviewState
  @Binding var penInk: CaptureInk
  @Binding var highlighterInk: CaptureInk

  var body: some View {
    HStack(spacing: 8) {
      historyButtons.snapOToolbarGroupStyle()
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
  }

  private var historyButtons: some View {
    HStack(spacing: 0) {
      Button(action: review.undo) {
        icon("arrow.uturn.backward")
      }
      .disabled(review.undoName == nil)
      .help("\(review.undoTitle) (⌘Z)")
      .accessibilityLabel(review.undoTitle)

      Button(action: review.redo) {
        icon("arrow.uturn.forward")
      }
      .disabled(review.redoName == nil)
      .help("\(review.redoTitle) (⇧⌘Z)")
      .accessibilityLabel(review.redoTitle)
    }
  }

  private func icon(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(SnapOToolbarStyle.iconFont)
      .frame(minWidth: 22, maxWidth: 34, minHeight: 32)
      .contentShape(Rectangle())
  }

  private func toolButton(_ tool: CaptureReviewTool, ink: Binding<CaptureInk>) -> some View {
    CaptureToolButton(tool: tool, ink: ink, selected: review.tool == tool) {
      review.selectTool(tool)
    }
  }
}

private struct CaptureToolLabel: View {
  let tool: CaptureReviewTool
  let ink: CaptureInk?
  let selected: Bool

  private var symbol: String {
    switch tool {
    case .pointer: "cursorarrow"
    case .pen: "pencil"
    case .highlighter: "highlighter"
    }
  }

  var body: some View {
    let offset: CGFloat = tool == .pointer ? 0 : -0.5
    ZStack {
      // Crop the highlighter's built-in rule so the two nibs have equal height.
      Image(systemName: symbol)
        .resizable()
        .scaledToFit()
        .frame(height: tool == .highlighter ? 20 : 16)
        .frame(height: 16, alignment: .top)
        .clipped()
        .offset(x: offset, y: offset)
      if let ink {
        Circle()
          .fill(Color(cgColor: ink.color))
          .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75) }
          .frame(width: 6, height: 6)
          .offset(x: tool == .highlighter ? 5.5 : 5, y: 6.5)
      }
    }
    .frame(minWidth: 26, maxWidth: 35, minHeight: 30, maxHeight: 30)
    .background(selected ? Color.primary.opacity(0.13) : .clear, in: Capsule())
    .frame(height: 32)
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
      HStack(spacing: 2) {
        ForEach(CaptureInk.allCases, id: \.self) { color in
          Button {
            ink = color
            showsColors = false
            select()
          } label: {
            swatch(color, size: 20)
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
    .contextMenu { Button("Choose Color…") { showsColors = true } }
    .accessibilityLabel(tool.title)
    .accessibilityValue(ink.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityAction(named: "Choose Color") { showsColors = true }
    .help("\(tool.title) (\(tool.shortcut.uppercased())) · Hold to choose a color")
  }

  private func swatch(_ color: CaptureInk, size: CGFloat) -> some View {
    Circle()
      .fill(Color(cgColor: color.color))
      .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75) }
      .frame(width: size, height: size)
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

private extension CaptureInk {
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
