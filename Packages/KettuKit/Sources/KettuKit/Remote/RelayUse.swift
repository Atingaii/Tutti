import Foundation

/// Read-only host snapshot used to summarize device relay usage.
public struct RelayHostSnapshot: Hashable, Sendable {
  /// Current host connection state.
  public var state: ConnectionState
  /// Current host route or the reason the latest attempt missed.
  public var reach: HostReach?
  /// Owner-run relay origin when the host advertises one; nil otherwise.
  public var ownRelay: String?
  /// Whether the host can also use official Kettu relays (`nil` preserves legacy own-only inference).
  public var usesKettuRelay: Bool?

  public init(state: ConnectionState, reach: HostReach?, ownRelay: String? = nil, usesKettuRelay: Bool? = nil) {
    self.state = state
    self.reach = reach
    self.ownRelay = ownRelay
    self.usesKettuRelay = usesKettuRelay
  }
}

/// Live status of a single owner-hosted relay on the Connection screen.
public struct OwnRelayStatus: Hashable, Sendable, Identifiable {
  /// Current state of an owner-hosted relay.
  public enum State: Hashable, Sendable {
    /// At least one host is currently connected through this owner-hosted relay.
    case inUse
    /// No host is connected through this relay, and the latest attempt was unreachable.
    case unreachable
    /// No host is currently connected through this relay (for example, direct LAN or offline).
    case standby
  }

  /// Normalized origin of the owner-hosted relay.
  public var origin: String
  /// Current live state of the owner-hosted relay.
  public var state: State

  public var id: String { origin }

  /// Display name on screen (hostname, including any non-default port).
  public var name: String { OwnRelay.name(origin) }

  public init(origin: String, state: State) {
    self.origin = origin
    self.state = state
  }
}

/// Summary of the device's current relay usage, tracking official Kettu relays separately from
/// owner-hosted relays so official region lists never mix in owner-hosted relays and active
/// owner-hosted relays still show accurately while signed out or with the official relay off.
public struct RelayUse: Hashable, Sendable {
  /// Summary state for the Connection row in Settings.
  public enum Summary: Hashable, Sendable {
    /// Only official Kettu relays are in use (sorted by origin).
    case kettu([String])
    /// Only owner-hosted relays are in use (sorted by origin).
    case own([String])
    /// Both official Kettu relays and owner-hosted relays are in use (each sorted by origin).
    case both(kettu: [String], own: [String])
    /// No relay is in use and at least one official or owner-hosted relay is unreachable.
    case unreachable
    /// No owner-hosted relay is active or configured and the device is signed out of Kettu.
    case signedOut
    /// No owner-hosted relay is active or configured and the official Kettu relay toggle is off.
    case off
    /// No host is currently connected through a relay (all direct, offline, or no hosts).
    case standby
  }

  /// Whether the device is currently signed in to a Kettu account.
  public var isSignedIn: Bool
  /// Whether the official Kettu relay toggle is turned on on this device.
  public var kettuRelayOn: Bool
  /// Official Kettu relay origins currently in use.
  public var kettuOrigins: Set<String>
  /// Owner-hosted relay origins currently in use.
  public var ownOrigins: Set<String>
  /// Whether any host using official Kettu relays is currently unreachable.
  public var kettuUnreachable: Bool
  /// Whether any host using an owner-hosted relay is currently unreachable.
  public var ownUnreachable: Bool
  /// Configured or active owner-hosted relays ordered by inUse > unreachable > standby, then origin.
  public var ownRelays: [OwnRelayStatus]

  /// Whether at least one host has configured or is currently using an owner-hosted relay.
  public var hasOwnRelay: Bool { !ownRelays.isEmpty }

  /// Whether any host is currently connected through an official or owner-hosted relay.
  public var isConnected: Bool { !kettuOrigins.isEmpty || !ownOrigins.isEmpty }

  /// Summary state for the Connection row in Settings.
  public var summary: Summary {
    let kettu = kettuOrigins.sorted()
    let own = ownOrigins.sorted()
    if !kettu.isEmpty && !own.isEmpty { return .both(kettu: kettu, own: own) }
    if !kettu.isEmpty { return .kettu(kettu) }
    if !own.isEmpty { return .own(own) }
    if ownUnreachable || (isSignedIn && kettuRelayOn && kettuUnreachable) { return .unreachable }
    if !hasOwnRelay {
      if !isSignedIn { return .signedOut }
      if !kettuRelayOn { return .off }
    }
    return .standby
  }

  /// Whether a `HostReach` represents an owner-hosted relay connection, using its explicit `own` flag.
  public static func isOwnReach(_ reach: HostReach) -> Bool {
    if case .relay(_, _, _, let own) = reach { return own }
    return false
  }

  /// Legacy compatibility helper inferring own-relay status from origin and region alone.
  /// Prefer `isOwnReach(_:)` or matching the explicit `own` flag on `HostReach.relay`.
  public static func isOwnReach(origin: String, region: String?, main: String = Relay.main) -> Bool {
    if let region, !region.isEmpty { return false }
    return Relay.isOwn(origin, main: main)
  }

  public init(
    isSignedIn: Bool,
    kettuRelayOn: Bool,
    hosts: [RelayHostSnapshot],
    main: String = Relay.main
  ) {
    self.isSignedIn = isSignedIn
    self.kettuRelayOn = kettuRelayOn

    var kettuOrigins = Set<String>()
    var ownOrigins = Set<String>()
    var configuredOwn = Set<String>()
    var unreachableOwn = Set<String>()
    var kettuUnreachable = false
    var ownUnreachable = false

    for host in hosts {
      let hostOwn = host.ownRelay.map { Relay.origin(of: $0) ?? $0 }
      if let hostOwn { configuredOwn.insert(hostOwn) }

      switch host.reach {
      case .relay(let rawOrigin, _, _, let own)? where host.state == .connected:
        let origin = Relay.origin(of: rawOrigin) ?? rawOrigin
        if own {
          ownOrigins.insert(origin)
          configuredOwn.insert(origin)
        } else {
          kettuOrigins.insert(origin)
        }
      case .missed(.unreachable)? where host.state != .connected:
        let usesKettu = host.usesKettuRelay ?? (hostOwn == nil)
        if let hostOwn {
          ownUnreachable = true
          unreachableOwn.insert(hostOwn)
        }
        if usesKettu {
          kettuUnreachable = true
        }
      default:
        break
      }
    }

    self.kettuOrigins = kettuOrigins
    self.ownOrigins = ownOrigins
    self.kettuUnreachable = kettuUnreachable
    self.ownUnreachable = ownUnreachable
    self.ownRelays = configuredOwn.map { origin in
      let state: OwnRelayStatus.State =
        ownOrigins.contains(origin)
        ? .inUse : unreachableOwn.contains(origin) ? .unreachable : .standby
      return OwnRelayStatus(origin: origin, state: state)
    }.sorted { lhs, rhs in
      let rank: (OwnRelayStatus.State) -> Int = { state in
        switch state {
        case .inUse: 0
        case .unreachable: 1
        case .standby: 2
        }
      }
      let leftRank = rank(lhs.state)
      let rightRank = rank(rhs.state)
      if leftRank != rightRank { return leftRank < rightRank }
      return lhs.origin < rhs.origin
    }
  }
}
