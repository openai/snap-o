import SwiftUI

struct CaptureReviewView: View {
  @Bindable var review: CaptureReviewState
  let destinationName: String?
  let confirmDiscard: (CaptureReviewState.DiscardAction) -> Void
  let returnToLive: () -> Void
  @State private var isNaming = false
  @State private var trimFieldsValid = true
  @AppStorage("screenshotPenInk")
  private var penInk = CaptureInk.red
  @AppStorage("screenshotHighlighterInk")
  private var highlighterInk = CaptureInk.yellow

  private var isScreenshot: Bool {
    review.currentCapture?.media.isImage == true
  }

  private var isConfirmingDiscard: Bool {
    review.pendingDiscard != nil
  }

  private var discardTitle: String {
    if case .newCapture(let kind) = review.pendingDiscard {
      return kind == .screenshot ? "Take a new screenshot?" : "Start a new recording?"
    }
    if let destinationName { return "Switch to \(destinationName)?" }
    return "Discard \(mediaName)?"
  }

  private var brush: CaptureBrush? {
    switch review.tool {
    case .pointer: nil
    case .pen: CaptureBrush(tool: .pen, ink: penInk)
    case .highlighter: CaptureBrush(tool: .highlighter, ink: highlighterInk)
    }
  }

  var body: some View {
    GeometryReader { geometry in
      let compact = geometry.size.width < 300
      ZStack(alignment: .topLeading) {
        Color.clear
        content(in: geometry.size)
        Group {
          if review.playback.isTrimming {
            CaptureTrimToolbar(canApply: trimFieldsValid) {
              review.playback.cancelTrimming()
            } apply: {
              review.setTrim(review.playback.confirmTrim())
            }
          } else {
            toolbar(compact: compact)
          }
        }
        .frame(height: CaptureReviewLayout.toolbarHeight)
        .padding(.horizontal, compact ? 4 : CaptureReviewLayout.edgeSpacing)
        .padding(.vertical, CaptureReviewLayout.toolbarSpacing)
        .frame(width: geometry.size.width, alignment: .trailing)
      }
    }
    .background(CaptureSheetAnchor(isPresented: isNaming || isConfirmingDiscard))
    .captureReviewKeyboard(onToolKey: handleToolKey, onExit: handleEscape)
    .focusedValue(\.captureReview, review.canCopy && !isNaming ? review : nil)
    .alert(discardTitle, isPresented: Binding(
      get: { isConfirmingDiscard },
      set: { if !$0 { review.pendingDiscard = nil } }
    ), presenting: review.pendingDiscard) { action in
      Button("Keep Editing", role: .cancel) {}
      switch action {
      case .returnToLive:
        Button("Discard", role: .destructive) { confirmDiscard(action) }
          .keyboardShortcut(.defaultAction)
      case .newCapture(let kind):
        Button(kind == .screenshot ? "Discard and Capture" : "Discard and Record", role: .destructive) {
          confirmDiscard(action)
        }
      case .selectDevice, .openDevice:
        Button("Discard and Switch", role: .destructive) { confirmDiscard(action) }
      }
    } message: { action in
      if action == .returnToLive {
        Text("This will return to Live Preview without saving to Capture History.")
      } else {
        Text("This will discard your unsaved \(mediaName.lowercased()).")
      }
    }
    .sheet(isPresented: $isNaming) {
      CaptureSaveSheet { name in
        try await review.saveToHistory(name: name)
        isNaming = false
        returnToLive()
      }
    }
    .alert("Capture Error", isPresented: Binding(
      get: { review.errorMessage != nil && !isNaming },
      set: { if !$0 { review.clearError() } }
    )) {
      Button("OK") { review.clearError() }
    } message: {
      Text(review.errorMessage ?? "")
    }
  }

  @ViewBuilder
  private func content(in size: CGSize) -> some View {
    if let capture = review.currentCapture {
      let frame = CaptureReviewLayout.mediaFrame(
        in: size, aspectRatio: capture.media.aspectRatio,
        showsPlayback: capture.media.isVideo, isTrimming: review.playback.isTrimming
      )
      let request = capture.media.isVideo ? try? review.exportRequest() : nil
      ZStack(alignment: .topLeading) {
        if case .video(let url, _) = capture.media {
          CaptureReviewVideo(
            url: url, mediaFrame: frame,
            controlsFrame: CaptureReviewLayout.playbackFrame(in: size, isTrimming: review.playback.isTrimming),
            playback: review.playback, trim: review.trim,
            load: { await review.loadPlayback() },
            onTrimValidityChange: { trimFieldsValid = $0 }
          )
        } else if case .image(let url, _) = capture.media {
          ImageCaptureView(url: url, review: review) { nil }
            .id(capture.id)
            .frame(width: frame.width, height: frame.height)
            .clipped()
            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
            .position(x: frame.midX, y: frame.midY)
        }
        CaptureEditOverlay(
          review: review, imageFrame: frame, brush: brush,
          isEnabled: !review.playback.isTrimming && !isNaming && !review.isClosing && !review.isSaving,
          allowsFileDrag: !capture.media.isVideo || request.map { review.dragExport.isReady(for: $0) } == true
        )
        .id(capture.id)
        if !isNaming, let actions = CaptureMediaActions(review: review) {
          CaptureContextMenu(actions: actions)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
        }
      }
      // Keep the slider above the video's crop handles as the pointer moves up from the speaker.
      .overlayPreferenceValue(CapturePlaybackVolumeControl.ButtonBounds.self) { anchor in
        if let anchor {
          GeometryReader { geometry in
            let button = geometry[anchor]
            CapturePlaybackVolumeControl(playback: review.playback)
              .frame(height: button.maxY, alignment: .bottom)
              .position(x: button.midX, y: button.maxY / 2)
          }
        }
      }
      .task(id: request) { if request != nil { await review.prepareDrag() } }
    } else {
      VStack(spacing: 12) {
        switch review.operation.state {
        case .failed(let message):
          Image(systemName: "exclamationmark.triangle").font(.title2)
          Text(message).multilineTextAlignment(.center).textSelection(.enabled)
        case .cancelled:
          Text("Capture cancelled")
        default:
          Image("Aperture")
            .renderingMode(.template)
            .resizable()
            .foregroundStyle(.secondary)
            .frame(width: 64, height: 64)
            .infiniteRotate(animated: true)
            .accessibilityLabel(review.operation.kind == .recording ? "Preparing recording" : "Taking screenshot")
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var mediaName: String {
    review.operation.kind == .recording ? "Recording" : "Screenshot"
  }

  private func toolbar(compact: Bool) -> some View {
    let buttonSize: CGFloat = compact ? 28 : SnapOToolbarStyle.singleControlSize
    let spacing: CGFloat = compact ? 4 : 8
    func icon(_ symbol: String) -> some View {
      Image(systemName: symbol)
        .resizable()
        .scaledToFit()
        .frame(height: CaptureReviewLayout.toolbarIconHeight)
        .frame(width: buttonSize, height: buttonSize)
    }

    return HStack(spacing: isScreenshot ? 0 : spacing) {
      Button(action: returnToLive) {
        icon("xmark")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.primary)
      .glassEffect(.regular.interactive(), in: Circle())
      .help("Discard \(mediaName)")
      .accessibilityLabel("Discard \(mediaName)")

      Spacer(minLength: isScreenshot ? 4 : 0)

      if isScreenshot {
        CaptureDrawingControls(review: review, penInk: $penInk, highlighterInk: $highlighterInk)
          .frame(height: buttonSize)
        Spacer(minLength: 4)
      }

      VStack(spacing: 2) {
        if let warning = review.operation.warning {
          Image(systemName: "exclamationmark.triangle")
            .foregroundStyle(.orange)
            .help(warning)
            .accessibilityLabel(warning)
        }
        if review.isCopying || review.dragExport.isPreparing {
          let status = review.isCopying ? "Copying recording" : "Preparing recording for dragging"
          ProgressView().controlSize(.small)
            .help(status)
            .accessibilityLabel(status)
        } else if let error = review.dragExport.errorMessage {
          Image(systemName: "exclamationmark.triangle")
            .help(error)
            .accessibilityLabel(error)
        }
      }

      if review.currentCapture?.media.isVideo == true {
        Button {
          trimFieldsValid = true
          review.playback.beginTrimming()
        } label: {
          icon("scissors")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: Circle())
        .disabled(!review.playback.canTrim)
        .help("Trim Recording")
        .accessibilityLabel("Trim Recording")
      }

      if review.currentCapture != nil {
        let title = isScreenshot ? "Copy Image" : "Copy Recording"
        Button(action: review.copyToClipboard) {
          CaptureCopyConfirmation(
            copyID: review.copyID, style: .toolbarIcon,
            announcement: isScreenshot ? "Image copied" : "Recording copied"
          )
          .frame(height: CaptureReviewLayout.toolbarIconHeight)
          .frame(width: buttonSize, height: buttonSize)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: Circle())
        .disabled(!review.canCopy)
        .help("\(title) (⌘C)")
        .accessibilityLabel(title)
        .padding(.trailing, isScreenshot ? spacing : 0)
      }

      Button { isNaming = true } label: {
        icon("checkmark")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.white)
      .glassEffect(.regular.tint(.accentColor).interactive(), in: Circle())
      .disabled(review.operation.isComplete && review.currentCapture == nil)
      .help("Save \(mediaName) to History")
      .accessibilityLabel("Save \(mediaName) to History")
    }
    .disabled(review.isClosing || review.isSaving)
  }

  private func handleToolKey(_ key: String, shift: Bool) -> Bool {
    guard !isNaming, !isConfirmingDiscard, review.errorMessage == nil else { return false }
    return review.handleToolKey(key, shift: shift)
  }

  private func handleEscape() {
    guard !isConfirmingDiscard else { return }
    switch CaptureReviewEscapeAction(
      isNaming: isNaming, isSaving: review.isSaving, isClosing: review.isClosing,
      hasError: review.errorMessage != nil, isTrimming: review.playback.isTrimming, isDrawing: review.tool != .pointer
    ) {
    case .ignore:
      break
    case .cancelTrim:
      review.playback.cancelTrimming()
    case .stopDrawing:
      review.selectTool(.pointer)
    case .confirmDiscard:
      review.pendingDiscard = .returnToLive
    }
  }
}
