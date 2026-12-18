import AppKit
@testable import Snap_O
import SwiftUI
import Testing

@Suite("Device picker layout")
@MainActor
struct DevicePickerLayoutTests {
  @Test
  func namesGrowThePopoverUntilTheyTruncate() {
    let short = pickerSize(name: "Phone")
    let medium = pickerSize(name: "Foldable Emulator for UI Testing")
    let long = pickerSize(name: String(repeating: "Long device name ", count: 12))
    let longer = pickerSize(name: String(repeating: "Long device name ", count: 24))

    #expect(short.width < medium.width)
    #expect(medium.width < long.width)
    #expect(long.width == longer.width)
    #expect(short.height == long.height)
  }

  @Test
  func titleSwitchesBetweenEmptyPickerAndStaticLabel() {
    NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    let emptyPicker = LiveDevicePicker(
      previews: [], selectedDeviceID: nil, attachment: nil,
      loadSnapshot: { _ in throw CancellationError() }, serverName: { _ in nil }, selectDevice: { _ in }
    )
    func title(_ picker: LiveDevicePicker?) -> CapturePaneTitle {
      CapturePaneTitle(title: "Phone", serverName: "Server", devicePicker: picker) {}
    }

    let host = NSHostingView(rootView: title(emptyPicker))
    host.frame = CGRect(x: 0, y: 0, width: 300, height: WindowChromeMetrics.titlebarHeight)
    host.layoutSubtreeIfNeeded()
    #expect(hasRole(.button, in: host))

    host.rootView = title(nil)
    host.layoutSubtreeIfNeeded()
    #expect(hasRole(.staticText, in: host))
    #expect(!hasRole(.button, in: host))

    host.rootView = title(emptyPicker)
    host.layoutSubtreeIfNeeded()
    #expect(hasRole(.button, in: host))
  }

  private func hasRole(_ role: NSAccessibility.Role, in element: AnyObject) -> Bool {
    if element.accessibilityRole?() == role { return true }
    return (element.accessibilityChildren?() ?? []).contains { hasRole(role, in: $0 as AnyObject) }
  }

  private func pickerSize(name: String) -> CGSize {
    let device = Device(id: "test", model: name, androidVersion: "16", vendorModel: nil, manufacturer: nil, avdName: nil)
    let picker = LiveDevicePicker(
      previews: [LivePreviewDevice(id: UUID(), device: device, display: nil)], selectedDeviceID: device.id,
      attachment: nil, loadSnapshot: { _ in throw CancellationError() }, serverName: { _ in nil }, selectDevice: { _ in }
    )
    return NSHostingController(rootView: picker).sizeThatFits(in: CGSize(width: 1000, height: 600))
  }
}
