import Foundation

extension EmulatorSDK {
  func images(installedOnly: Bool) throws -> [EmulatorSystemImage] {
    let root = try root()
    let output = try packageCommand([installedOnly ? "installed" : "list"], root: root)
      .run(timeout: installedOnly ? 15 : 60, outputLimit: 4 * 1024 * 1024)
    guard let entries = try PackageMessage.read(Data(output.utf8)).images else { throw PackageMessage.invalid }
    return EmulatorSystemImage.catalog(entries) { $0.isNative && (!$0.isInstalled || Self.hasImage($0, in: root)) }
  }
}

private struct PackageMessage: Decodable {
  let images: [EmulatorSystemImage.CatalogEntry]?
  let error: String?

  static var invalid: AndroidHostServiceError {
    AndroidHostServiceError(message: "Could not read the SDK’s response. Update Android SDK Command-line Tools and try again.")
  }

  static func read(_ data: Data) throws -> Self {
    guard let message = try? JSONDecoder().decode(Self.self, from: data) else { throw invalid }
    if let error = message.error { throw AndroidHostServiceError(message: error) }
    return message
  }
}
