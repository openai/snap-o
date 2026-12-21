@preconcurrency import AVFoundation
import CoreData
import Dependencies
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CaptureCropExporter {
  static func save(_ request: CaptureExportRequest, to destination: URL) async throws {
    let fileExport = try StagedFileExport(to: destination)
    defer { fileExport.cleanup() }
    _ = try await export(request, to: fileExport.url)
    try fileExport.commit()
  }

  static func saveImage(at source: URL, edits: MediaEdits, to destination: URL) throws {
    let fileExport = try StagedFileExport(to: destination)
    defer { fileExport.cleanup() }
    _ = try exportImage(at: source, edits: edits, to: fileExport.url)
    try fileExport.commit()
  }

  static func pixelRect(_ crop: CGRect, size: CGSize, alignment: CGFloat = 1) -> CGRect {
    VideoExportSettings.pixelRect(crop, size: size, alignment: alignment)
  }

  static func image(at url: URL, edits: MediaEdits = MediaEdits()) throws -> CGImage {
    try croppedImage(edits.annotatedImage ?? loadImage(at: url), to: edits.crop)
  }

  static func croppedImage(_ image: CGImage, to crop: CGRect) throws -> CGImage {
    guard crop != CaptureCropGeometry.fullImage else { return image }
    let size = CGSize(width: image.width, height: image.height)
    let rect = pixelRect(crop, size: size)
    guard let cropped = image.cropping(to: rect) else { throw CocoaError(.fileReadCorruptFile) }
    return cropped
  }

  private static func loadImage(at url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return image
  }

  static func exportImage(at source: URL, edits: MediaEdits, to destination: URL) throws -> CGSize {
    let image = try image(at: source, edits: edits)
    guard let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
      throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    return CGSize(width: image.width, height: image.height)
  }

  static func export(
    _ request: CaptureExportRequest,
    to destination: URL
  ) async throws -> CaptureMedia {
    let capture = request.capture
    let crop = request.crop
    let trim = request.trim
    guard let source = capture.media.url else { throw CocoaError(.fileReadUnsupportedScheme) }
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      throw CocoaError(.fileWriteFileExists)
    }
    let size: CGSize
    do {
      if request.edits == MediaEdits() {
        try FileManager.default.copyItem(at: source, to: destination)
        size = capture.media.size
      } else if capture.media.isImage {
        size = try exportImage(at: source, edits: request.edits, to: destination)
      } else {
        size = try await exportVideo(at: source, crop: crop, trim: trim, to: destination)
      }
    } catch {
      try? FileManager.default.removeItem(at: destination)
      throw error
    }
    let data = MediaCommon(
      capturedAt: capture.media.capturedAt,
      display: DisplayInfo(size: size, densityScale: capture.media.densityScale)
    )
    return CaptureMedia(
      id: capture.id,
      device: capture.device,
      media: capture.media.isImage ? .image(url: destination, data: data) : .video(url: destination, data: data)
    )
  }

  private static func exportVideo(at source: URL, crop: CGRect, trim: CaptureTrimRange? = nil, to destination: URL) async throws -> CGSize {
    @Dependency(\.videoFiles)
    var videoFiles
    let info = try await videoFiles.inspect(source)
    let timeRange: CMTimeRange?
    if let trim {
      guard trim.isValid(for: info.duration) else { throw CocoaError(.validationMissingMandatoryProperty) }
      timeRange = CMTimeRange(
        start: CMTime(seconds: trim.start, preferredTimescale: 60000),
        end: CMTime(seconds: trim.end, preferredTimescale: 60000)
      )
    } else {
      timeRange = nil
    }
    let settings = VideoExportSettings(info: info, crop: crop, timeRange: timeRange)
    try await videoFiles.export(source, settings, destination)
    return settings.size
  }
}
