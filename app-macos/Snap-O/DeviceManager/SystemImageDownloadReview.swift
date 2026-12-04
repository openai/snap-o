import SwiftUI

struct SystemImageDownloadReview: View {
  let image: EmulatorSystemImage
  let packages: [SDKPackageChange]
  let respond: (Bool) -> Void

  private var dependencies: [SDKPackageChange] {
    packages.filter { $0.id != image.id }
  }

  private var emulatorUpdate: Bool {
    dependencies.count == 1 && dependencies.first?.id == "emulator" && dependencies.first?.installedVersion != nil
  }

  private var standardSource: Bool {
    packages.allSatisfy { $0.source == "dl.google.com" && $0.archive == nil }
  }

  private var title: String {
    if emulatorUpdate { return "Update Android Emulator?" }
    return dependencies.isEmpty ? "Download System Image?" : "Review SDK Changes"
  }

  private var message: String {
    let name = image.label(separator: " ")
    if emulatorUpdate {
      return "The \(name) image needs a newer version of Android Emulator. The update applies to every virtual device in this SDK."
    }
    if dependencies.isEmpty { return "The \(name) image uses a custom download source." }
    return "Downloading the \(name) image also changes other packages in this SDK."
  }

  private var action: String {
    if dependencies.isEmpty { return "Download" }
    if dependencies.allSatisfy({ $0.installedVersion != nil }) { return "Update and Download" }
    if dependencies.allSatisfy({ $0.installedVersion == nil }) { return "Install and Download" }
    return "Apply and Download"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.title3.weight(.semibold))
      Text(verbatim: message)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
      ViewThatFits(in: .vertical) {
        details.fixedSize(horizontal: false, vertical: true)
        ScrollView { details }
      }
      .frame(maxHeight: 220)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 16)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { respond(false) }.keyboardShortcut(.cancelAction)
        Button(action) { respond(true) }.buttonStyle(.borderedProminent)
      }
      .padding(.top, 20)
    }
    .frame(width: standardSource ? 310 : 390)
    .padding(22)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: standardSource ? 6 : 14) {
      ForEach(standardSource ? dependencies : packages) { package in
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline) {
            Text(verbatim: name(of: package)).help(package.id)
            Spacer()
            Text(verbatim: version(of: package)).monospacedDigit().fixedSize()
          }
          if !standardSource {
            Text(verbatim: package.source).textSelection(.enabled).font(.callout).foregroundStyle(.secondary)
            if let archive = package.archive {
              Text(verbatim: "Download from \(archive)").textSelection(.enabled).font(.callout)
            }
          }
        }
      }
      if standardSource {
        HStack {
          Text("Download source")
          Spacer()
          Text(verbatim: "dl.google.com")
        }
      }
    }
  }

  private func name(of package: SDKPackageChange) -> String {
    switch package.id {
    case image.id: "System image"
    case "emulator": "Android Emulator"
    case "platform-tools": "SDK Platform-Tools"
    case "cmdline-tools;latest": "SDK Command-line Tools"
    default: package.id
    }
  }

  private func version(of package: SDKPackageChange) -> String {
    if let installed = package.installedVersion { return "\(installed) → \(package.version)" }
    return "Install \(package.version)"
  }
}
