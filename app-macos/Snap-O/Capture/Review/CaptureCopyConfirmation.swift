import SwiftUI

extension EnvironmentValues {
  @Entry var captureImageCopied: @MainActor () -> Void = {}
}

struct CaptureCopyConfirmation: View {
  enum Style { case overlay, toolbarIcon }

  let copyID: UUID?
  var style: Style = .overlay
  var announcement = "Image copied"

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
        AccessibilityNotification.Announcement(announcement).post()
        do {
          try await Task.sleep(for: .milliseconds(1200))
        } catch {
          return
        }
        pendingCopyID = nil
      }
      .onDisappear { pendingCopyID = nil }
  }

  private var pageTransition: ContentTransition {
    guard !reduceMotion, pendingCopyID != nil else { return .identity }
    return .symbolEffect(.replace.magic(fallback: .offUp), options: .speed(2))
  }

  @ViewBuilder private var confirmation: some View {
    switch style {
    case .toolbarIcon:
      Image(systemName: pendingCopyID == nil ? "doc.on.doc" : "doc")
        .imageScale(.large)
        .contentTransition(pageTransition)
        .overlay {
          if let pendingCopyID {
            Image(systemName: "checkmark")
              .font(.system(size: 7, weight: .bold))
              .offset(y: 3)
              .id(pendingCopyID)
              .transition(.asymmetric(
                insertion: reduceMotion ? .identity : AnyTransition(.symbolEffect(.drawOn, options: .speed(2))),
                removal: .identity
              ))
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
