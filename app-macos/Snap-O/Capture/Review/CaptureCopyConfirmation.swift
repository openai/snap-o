import SwiftUI

extension EnvironmentValues {
  @Entry var captureImageCopied: @MainActor () -> Void = {}
}

struct CaptureCopyConfirmation: View {
  enum Style { case overlay, toolbarIcon }

  let copyID: UUID?
  var style: Style = .overlay

  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion
  @State private var pendingCopyID: UUID?

  var body: some View {
    confirmation
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: pendingCopyID)
      .onChange(of: copyID) { _, newValue in
        pendingCopyID = newValue
      }
      .task(id: pendingCopyID) {
        guard pendingCopyID != nil else { return }
        AccessibilityNotification.Announcement("Image copied").post()
        do {
          try await Task.sleep(for: .milliseconds(1200))
        } catch {
          return
        }
        pendingCopyID = nil
      }
      .onDisappear { pendingCopyID = nil }
  }

  @ViewBuilder private var confirmation: some View {
    switch style {
    case .toolbarIcon:
      ZStack {
        if let pendingCopyID {
          Image(systemName: "checkmark")
            .resizable()
            .scaledToFit()
            .id(pendingCopyID)
            .transition(AsymmetricTransition(
              insertion: .symbolEffect(.drawOn, options: .speed(2)),
              removal: .identity
            ))
        } else {
          Image(systemName: "doc.on.doc")
            .imageScale(.large)
            .transition(.identity)
        }
      }
    case .overlay:
      Text("Copied")
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .opacity(pendingCopyID == nil ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}
