enum CaptureReviewEscapeAction {
  case ignore
  case cancelTrim
  case stopDrawing
  case confirmDiscard

  init(isNaming: Bool, isSaving: Bool, isClosing: Bool, hasError: Bool, isTrimming: Bool, isDrawing: Bool = false) {
    if isNaming || isSaving || isClosing || hasError {
      self = .ignore
    } else if isDrawing {
      self = .stopDrawing
    } else {
      self = isTrimming ? .cancelTrim : .confirmDiscard
    }
  }
}
