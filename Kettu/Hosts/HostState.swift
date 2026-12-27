import KettuKit
import SwiftUI

// A computer's connection, system and waiting update in words, as its pages and rows say them.

extension HostModel {
  /// Still trying to reach the host, which is not drawn as offline yet.
  var isConnecting: Bool {
    switch state {
    case .connecting, .reconnecting: true
    default: false
    }
  }

  /// Kettu's own update waits on the computer, as its owner's Updates page shows it.
  var updateReady: Bool {
    guard let updates = adminIfCreated?.updates else { return false }
    switch updates.state {
    case .ready(let version, _): return updates.dismissed != version
    default: return false
    }
  }

  /// What Kettu's own update is doing or waits for, as a row's badge.
  var updateBadge: (title: LocalizedStringKey, tone: Tone)? {
    guard let admin = adminIfCreated else { return nil }
    if admin.isRestartingForUpdate {
      return ("Restarting…", .blue)
    }
    guard let updates = admin.updates else { return nil }
    switch updates.effectivePhase {
    case .awaitingHostConfirmation:
      return ("Confirm on computer", .fox)
    case .awaitingConfirmation:
      return ("Confirm update", .fox)
    case .waitingForIdle:
      return ("Waiting to restart", .blue)
    case .downloading:
      return ("Downloading", .blue)
    case .accepted, .moving:
      return ("Updating…", .blue)
    case .ready:
      return updateReady ? ("Update ready", .blue) : nil
    default:
      return updateReady ? ("Update ready", .blue) : nil
    }
  }

  /// "6:12 PM" today, "yesterday, 6:12 PM", else the date.
  static func seen(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return time }
    if Calendar.current.isDateInYesterday(date) { return String(localized: "yesterday, \(time)") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

extension HostModel {
  /// Kettu's own update and the harnesses' updates on offer.
  var pendingUpdates: Int {
    let kettu: Int =
      if let updates = adminIfCreated?.updates {
        switch updates.effectivePhase {
        case .awaitingConfirmation, .awaitingHostConfirmation, .waitingForIdle: 1
        default:
          switch updates.state {
          case .ready(let version, _) where updates.dismissed != version: 1
          case .available(let version, _, _) where updates.dismissed != version: 1
          default: 0
          }
        }
      } else {
        0
      }
    return kettu + harnessStatuses.count { HarnessOffer($0) != nil }
  }
}
