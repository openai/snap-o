import CoreGraphics

struct CaptureEditHistory {
  private enum Edit {
    case crop(from: CGRect, to: CGRect)
    case stroke(CaptureStroke)

    var name: String {
      switch self {
      case .crop: "Crop"
      case .stroke(let stroke): stroke.brush.tool == .pen ? "Stroke" : "Highlight"
      }
    }

    var stroke: CaptureStroke? {
      if case .stroke(let stroke) = self { return stroke }
      return nil
    }

    func apply(to edits: inout MediaEdits, original: () throws -> CGImage) throws {
      switch self {
      case .crop(_, let to): edits.crop = to
      case .stroke(let stroke):
        edits.annotatedImage = try CaptureStroke.render([stroke], on: edits.annotatedImage ?? original())
      }
    }
  }

  private var past: [Edit] = []
  private var future: [Edit] = []
  private var continuesCrop = false

  var undoName: String? {
    past.last?.name
  }

  var redoName: String? {
    future.last?.name
  }

  mutating func record(_ stroke: CaptureStroke, in edits: inout MediaEdits, original: () throws -> CGImage) throws {
    let edit = Edit.stroke(stroke)
    try edit.apply(to: &edits, original: original)
    past.append(edit)
    future.removeAll()
    continuesCrop = false
  }

  mutating func recordCrop(from previous: CGRect, to crop: CGRect) {
    guard crop != previous else { return }
    future.removeAll()
    var start = previous
    if continuesCrop, case .crop(let original, _) = past.last {
      start = original
      past.removeLast()
    }
    continuesCrop = start != crop
    if continuesCrop { past.append(.crop(from: start, to: crop)) }
  }

  mutating func undo(_ edits: inout MediaEdits, original: () throws -> CGImage) throws {
    guard let edit = past.last else { return }
    switch edit {
    case .crop(let from, _): edits.crop = from
    case .stroke:
      let strokes = past.dropLast().compactMap(\.stroke)
      edits.annotatedImage = strokes.isEmpty ? nil : try CaptureStroke.render(strokes, on: original())
    }
    past.removeLast()
    future.append(edit)
    continuesCrop = false
  }

  mutating func redo(_ edits: inout MediaEdits, original: () throws -> CGImage) throws {
    guard let edit = future.last else { return }
    try edit.apply(to: &edits, original: original)
    future.removeLast()
    past.append(edit)
    continuesCrop = false
  }
}
