import Foundation

/// One computer signed in to the account, as a list of the account's computers shows it, with
/// where it stands for this device and so what to do next.
public struct AccountComputer: Hashable, Sendable, Identifiable {
  public enum State: Hashable, Sendable {
    /// The relay lists it and this device has not added it: Connect.
    case connect(AccountHost)
    /// This device already has it, by the known host's id.
    case added(hostId: String)
    /// Used the account within the last five minutes, but the relay does not list it: remote
    /// access is off there, or it is hidden from the account's devices.
    case remoteOff
    /// Quiet for longer; nil when the account never said when it was last used.
    case offline(lastSeen: Date?)
  }

  /// The relay's id for a listed computer, else the account's id of its client.
  public var id: String
  public var name: String
  /// As Node.js names it, for a listed computer; nil for one only the account knows.
  public var platform: String?
  /// The account's client of it, nil for one only the relay lists.
  public var client: AccountClient?
  public var state: State

  public init(id: String, name: String, platform: String?, client: AccountClient?, state: State) {
    self.id = id
    self.name = name
    self.platform = platform
    self.client = client
    self.state = state
  }

  /// Whether Connect pairs with it now.
  public var host: AccountHost? {
    if case .connect(let host) = state { host } else { nil }
  }
}

extension AccountComputer {
  /// How long a computer that last used the account counts as on, as the account service counts it.
  public static let activeWindow: TimeInterval = 5 * 60

  /// Every computer of the account once: those the relay lists, then those only the account
  /// knows, matched to the relay's by verified client id first and falling back to
  /// case-insensitive name when no client id matched. A computer this device knows is added
  /// whatever else is said of it. Connect comes first, then what is added, then what is on but not
  /// listed, then what is away.
  /// - Parameters:
  ///   - listed: what the relay lists, the known ones included; nil when it could not be asked.
  ///   - clients: the account's signed-in clients; those not computers and this one are left out.
  ///   - known: the hosts this device has, of which a listed one matches by its key and a client by
  ///     its name; one whose welcome named `account` is added even when neither lists it.
  ///   - account: the account this device is signed in to.
  public static func merge(
    listed: [AccountHost]?, clients: [AccountClient], known: [KnownHost], account: String? = nil, now: Date = .now
  ) -> [AccountComputer] {
    func same(_ a: String, _ b: String) -> Bool { a.localizedCaseInsensitiveCompare(b) == .orderedSame }
    let computers = clients.filter { $0.isComputer && !$0.current }
    var computersById: [String: AccountClient] = [:]
    for client in computers where computersById[client.id] == nil {
      computersById[client.id] = client
    }
    let listedHosts = listed ?? []
    let claimedClientIds = Set(listedHosts.compactMap(\.clientId))
    var matchedClients = [AccountClient?](repeating: nil, count: listedHosts.count)
    var matched = Set<String>()

    // Pass 1: bind relay-listed hosts by their verified client id before any name matching so a
    // renamed host claims its account client and another listed host sharing a name cannot steal it.
    for (index, host) in listedHosts.enumerated() {
      guard let clientId = host.clientId, !matched.contains(clientId), let client = computersById[clientId] else {
        continue
      }
      matchedClients[index] = client
      matched.insert(client.id)
    }

    // Pass 2: fall back to case-insensitive name matching for remaining listed hosts without an id
    // match, skipping clients already bound or claimed by another listed host's client id.
    for (index, host) in listedHosts.enumerated() where matchedClients[index] == nil {
      let client = computers.first { candidate in
        guard !matched.contains(candidate.id) else { return false }
        if let hostClientId = host.clientId, !candidate.id.isEmpty, candidate.id != hostClientId {
          return false
        }
        if host.clientId == nil, claimedClientIds.contains(candidate.id) {
          return false
        }
        return same(candidate.name, host.name)
      }
      if let client {
        matchedClients[index] = client
        matched.insert(client.id)
      }
    }

    var rows: [AccountComputer] = []
    for (index, host) in listedHosts.enumerated() {
      let knownHost = known.first { $0.publicKey == host.publicKey }
      rows.append(
        AccountComputer(
          id: host.relayId, name: host.name, platform: host.platform, client: matchedClients[index],
          state: knownHost.map { .added(hostId: $0.id) } ?? .connect(host)))
    }
    var addedHosts = Set(rows.compactMap { if case .added(let id) = $0.state { id } else { nil } })
    for client in computers where !matched.contains(client.id) {
      // One row a name, as two sign-ins of one computer share it.
      if rows.contains(where: { same($0.name, client.name) }) { continue }
      let state: State
      if let knownHost = known.first(where: { same($0.name, client.name) }) {
        state = .added(hostId: knownHost.id)
        addedHosts.insert(knownHost.id)
      } else if let used = client.lastUsedAt, now.timeIntervalSince(used) <= activeWindow, listed != nil {
        state = .remoteOff
      } else {
        state = .offline(lastSeen: client.lastUsedAt)
      }
      rows.append(AccountComputer(id: client.id, name: client.name, platform: nil, client: client, state: state))
    }
    if let account {
      for host in known where host.account == account && !addedHosts.contains(host.id) {
        if rows.contains(where: { same($0.name, host.name) }) { continue }
        rows.append(
          AccountComputer(
            id: host.id, name: host.name, platform: host.platform, client: nil, state: .added(hostId: host.id)))
      }
    }
    return rows.enumerated().sorted { a, b in
      a.element.rank == b.element.rank ? a.offset < b.offset : a.element.rank < b.element.rank
    }.map(\.element)
  }

  /// Connect first, then what is added, then what the user can fix on the computer, then what is away.
  private var rank: Int {
    switch state {
    case .connect: 0
    case .added: 1
    case .remoteOff: 2
    case .offline: 3
    }
  }
}
