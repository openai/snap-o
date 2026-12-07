struct CaptureDeviceSelection {
  let capturedDevice: Device?
  let previewID: String?

  var selectedID: String? {
    capturedDevice?.id ?? previewID
  }

  func hasAlternative(in devices: [Device]) -> Bool {
    devices.contains { $0.id != selectedID }
  }

  func next(in devices: [Device]) -> Device? {
    guard let index = devices.firstIndex(where: { $0.id == selectedID }) else { return devices.first }
    return devices[(index + 1) % devices.count]
  }

  func previous(in devices: [Device]) -> Device? {
    guard let index = devices.firstIndex(where: { $0.id == selectedID }), index > 0 else { return devices.last }
    return devices[index - 1]
  }
}
