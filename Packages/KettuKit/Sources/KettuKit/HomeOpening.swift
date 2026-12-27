import Foundation

/// Whether a host whose lists this device never had is still on its way for the user: on its first
/// try, or on the one Retry asked for. Once a round missed it, the rounds the channel goes on making
/// by itself change nothing, so what shows does not flicker with them.
public struct HostArrival: Equatable, Sendable {
  private var connected = false
  private var missed = false
  private var asked = false

  public init() {}

  public var isAwaited: Bool { connected || asked || !missed }

  /// The channel said how it stands with the host.
  public mutating func stateChanged(_ state: ConnectionState) {
    connected = state == .connected
    switch state {
    case .connecting, .reconnecting: break
    case .connected: asked = false
    case .hostOffline, .unreachable:
      missed = true
      asked = false
    }
  }

  /// The user asked to try again, on a channel that will.
  public mutating func retried() {
    if !connected { asked = true }
  }

  /// A round ended without the host. A channel that misses it again stays in the state it is in, so
  /// that alone does not say so.
  public mutating func roundMissed() { asked = false }
}

/// What Home shows in place of its lists until it has some.
public enum HomeOpening: Equatable, Sendable {
  /// A computer has its list, or could not send it: the lists show, whatever the others do.
  case lists
  /// The rows' shapes: at least one computer is on its way.
  case loading
  /// Every computer was missed: each says so and offers Retry.
  case missed
  /// This device has no network, which the notice over the list says for all of them.
  case deviceOffline

  /// `hasList` counts a list that could not be read, which a notice of its own names.
  public static func of(_ hosts: [(hasList: Bool, arrival: HostArrival)], deviceOnline: Bool) -> HomeOpening {
    if hosts.contains(where: \.hasList) { return .lists }
    guard deviceOnline else { return .deviceOffline }
    return hosts.contains(where: \.arrival.isAwaited) ? .loading : .missed
  }
}
