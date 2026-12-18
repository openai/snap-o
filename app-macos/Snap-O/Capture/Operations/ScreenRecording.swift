import Foundation

protocol ScreenRecording: AnyObject, Sendable {
  /// A recording written directly to a managed draft on the Mac.
  var localDraft: URL? { get }
  @MainActor var captureWarning: String? { get }
  func stop() async throws
  func waitUntilStopped() async throws
  func prepareForReview(at destination: URL) async throws
  func remove() async
  func close() async
}

extension ScreenRecording {
  var localDraft: URL? {
    nil
  }

  @MainActor var captureWarning: String? {
    nil
  }
}
