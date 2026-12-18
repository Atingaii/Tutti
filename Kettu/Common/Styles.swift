import KettuKit
import SwiftUI

extension ConnectionState {
  var isConnected: Bool { self == .connected }

  /// "Online", or "Offline, last connected at 10:42".
  var label: String {
    switch self {
    case .connected: String(localized: "Online")
    case .connecting: String(localized: "Connecting…")
    case .reconnecting: String(localized: "Reconnecting…")
    case .hostOffline(let since?):
      String(localized: "Offline, last connected at \(since.formatted(date: .omitted, time: .shortened))")
    case .hostOffline(nil): String(localized: "Offline")
    case .unreachable: String(localized: "Can't reach the relay")
    }
  }
}
