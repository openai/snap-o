import Foundation
import Synchronization

extension EmulatorSDK {
  func images(installedOnly: Bool) throws -> [EmulatorSystemImage] {
    let root = try root()
    let output = try packageCommand([installedOnly ? "installed" : "list"], root: root)
      .run(timeout: installedOnly ? 15 : 60, outputLimit: 4 * 1024 * 1024)
    guard let entries = try PackageMessage.read(Data(output.utf8)).images else { throw PackageMessage.invalid }
    return EmulatorSystemImage.catalog(entries) { $0.isNative && (!$0.isInstalled || Self.hasImage($0, in: root)) }
  }

  func install(_ id: String, observer: any SystemImageInstallObserver) throws -> EmulatorSystemImage {
    guard let image = EmulatorSystemImage(id: id, isInstalled: false), image.isNative else {
      throw AndroidHostServiceError(message: "Choose a system image compatible with this Mac.")
    }
    try checkCancellation()
    let root = try root()
    if let installed = Self.installedPackage(image, in: root) { return installed }

    let command = try packageCommand(["install", id], root: root)
    let answer = Mutex<Bool?>(nil)
    let reply: @Sendable (Bool) -> Void = { accepted in answer.withLock { $0 = accepted } }
    var pending = Data()
    let result = try command.run(timeout: 3600) { data, input in
      if let accepted = answer.withLock({ value in
        defer { value = nil }
        return value
      }) {
        try input.write(contentsOf: Data((accepted ? "y\n" : "n\n").utf8))
      }
      pending.append(data)
      guard pending.count <= 1024 * 1024 else { throw PackageMessage.invalid }
      while let end = pending.firstIndex(of: 10) {
        let message = try PackageMessage.read(pending[..<end])
        pending.removeSubrange(...end)
        if let packages = message.packages {
          guard packages.contains(where: { $0.id == id }) else { throw PackageMessage.invalid }
          try observer.reviewPackages(JSONEncoder().encode(packages), reply: reply)
        } else if let license = message.license {
          observer.reviewLicense(license, reply: reply)
        } else if let percent = message.progress {
          observer.progress(percent)
        }
      }
    }
    // The process can exit before the polling loop sees the terminal message.
    let terminal = result.utf8.split(separator: 10).last
    guard let terminal, try PackageMessage.read(Data(terminal)).installed == true,
          let installed = Self.installedPackage(image, in: root) else {
      throw AndroidHostServiceError(message: "The SDK could not install the system image. Check your connection and available disk space.")
    }
    return installed
  }
}

private struct PackageMessage: Decodable {
  let images: [EmulatorSystemImage.CatalogEntry]?
  let packages: [SDKPackageChange]?
  let license: String?
  let progress: Int?
  let installed: Bool?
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
