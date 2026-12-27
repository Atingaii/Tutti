import Foundation
import KettuKit
import os

/// What went wrong, as a screen says it where it happened. The failures this device meets on its
/// own (the computer not connected, the connection dropped, no answer in time, a request the
/// computer's Kettu is too old for, an answer it can't read, an error with no words of its own) say
/// what happened and what to do next; a computer's own refusal, such as something no longer there
/// or busy, keeps its words, which name what it was.
enum FailureWords {
  /// The words for `error`, naming `computer` where it is known; nil for a request given up
  /// because what asked for it went away, which needs no word.
  static func of(_ error: any Error, computer: String? = nil) -> String? {
    switch error {
    case is CancellationError:
      return nil
    case let error as HostRequestError:
      return host(error, computer: computer)
    case let error as URLError:
      return network(error)
    case is DecodingError:
      return computer.map {
        String(localized: "\($0) sent an answer this iPhone can't read. Updating Tutti on both may fix it.")
      }
        ?? String(localized: "The computer sent an answer this iPhone can't read. Updating Tutti on both may fix it.")
    default:
      let bridged = error as NSError
      if error is LocalizedError || bridged.userInfo[NSLocalizedDescriptionKey] != nil
        || [NSCocoaErrorDomain, NSPOSIXErrorDomain].contains(bridged.domain)
      {
        return error.localizedDescription
      }
      // A type of the app's own with no words, which iOS would show as "The operation couldn't be
      // completed"; the log keeps which it was.
      Logger.failures.error("A failure with no words of its own: \(String(reflecting: error), privacy: .public)")
      return String(localized: "Something went wrong on this iPhone. Try again.")
    }
  }

  private static func host(_ error: HostRequestError, computer: String?) -> String {
    switch error.failureDisplay {
    case .offline:
      computer.map { String(localized: "\($0) isn't connected. Try again once it's back.") }
        ?? String(localized: "The computer isn't connected. Try again once it's back.")
    case .hostRestarted:
      computer.map { String(localized: "The connection to \($0) dropped. Try again once it's back.") }
        ?? String(localized: "The connection to the computer dropped. Try again once it's back.")
    case .timeout:
      computer.map { String(localized: "\($0) didn't answer in time. Try again in a moment.") }
        ?? String(localized: "The computer didn't answer in time. Try again in a moment.")
    case .officialRelayRestricted:
      String(
        localized:
          "Remote Desktop is not available over the Community Sponsored Pool or main relay. Connect on the same network, via VPN, peer-to-peer, Official Relay, or a self-hosted relay."
      )
    case .unknownMethod:
      computer.map { String(localized: "\($0) can't do this yet. Update Tutti on it, then try again.") }
        ?? String(localized: "The computer can't do this yet. Update Tutti on it, then try again.")
    case .busyEmpty:
      computer.map { String(localized: "\($0) is busy with this right now. Try again in a moment.") }
        ?? String(localized: "The computer is busy with this right now. Try again in a moment.")
    case .notFoundEmpty:
      computer.map { String(localized: "This is no longer on \($0). It may have changed on another device.") }
        ?? String(localized: "This is no longer on the computer. It may have changed on another device.")
    case .hostMessage(let message):
      message
    }
  }

  private static func network(_ error: URLError) -> String {
    switch error.code {
    case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
      String(localized: "This iPhone isn't online. Try again once it's connected.")
    case .timedOut:
      String(localized: "No answer came in time. Check the connection, then try again.")
    case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
      String(localized: "The server can't be reached. Check the connection, then try again.")
    default:
      error.localizedDescription
    }
  }
}

extension HostModel {
  /// What went wrong on this computer, in `FailureWords`.
  func words(for error: any Error) -> String? {
    FailureWords.of(error, computer: displayName)
  }

  /// What to say of a message that went out and got no answer: neither done nor failed.
  var unsureWords: String {
    String(localized: "\(displayName) didn't answer, so this message may have arrived. It stays here for now.")
  }

  /// The same for a send that keeps no draft.
  var unsureSentWords: String { String(localized: "\(displayName) didn't answer, so the message may have arrived.") }

  /// `words(for:)` for a send that keeps no draft.
  func words(forSend error: any Error) -> String? {
    PendingSend.mayHaveArrived(error) ? unsureSentWords : words(for: error)
  }
}

extension Logger {
  static let failures = Logger(subsystem: "cn.sparkon.tutti.ios", category: "failures")
}
