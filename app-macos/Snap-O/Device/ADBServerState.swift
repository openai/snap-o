enum ADBServerState: Equatable {
  case connecting
  case starting
  case online
  case duplicateSerials(Set<String>)
  case unavailable(String)

  var isConnected: Bool {
    switch self {
    case .online, .duplicateSerials: true
    case .connecting, .starting, .unavailable: false
    }
  }

  static func duplicateSerialMessage(_ serials: Set<String>) -> String {
    "Duplicate device serials (\(serials.sorted().joined(separator: ", "))). Keep one device per serial connected."
  }
}
