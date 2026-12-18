import Foundation

/// How asking a host's relays to join it ended.
public enum RelayDialResult: Sendable {
  case joined(any RelaySocket, relay: String)
  /// Every relay that answered said the host is not signed in to it.
  case offline
  /// An official Kettu relay refused this device's account (`4403`): it is not the host's, or the
  /// sign-in is not valid.
  case forbidden
  /// An official Kettu relay refused this device's token (`4401`), which should be refreshed once.
  case unauthorized
  /// A relay refused for another reason, such as too many connections, or an owner-run relay's refusal.
  case refused(RelayRefusal)
  /// No relay answered.
  case unreachable

  /// Whether an official Kettu relay rejected the caller's token (`4401` or `4403`).
  var isOfficialAuthRefusal: Bool {
    switch self {
    case .forbidden, .unauthorized: true
    default: false
    }
  }
}

/// How one relay's try ended, for the day's report.
public enum RelayAttempt: Sendable {
  case joined
  /// The relay could not be reached.
  case unreachable
  /// It answered without joining, as when the host is not signed in to it.
  case answered
}

extension Relay {
  /// Asks a host's relays to join this device to the host, keeping the first that joins and closing
  /// the rest. In `.auto` mode, dials sequentially with `stagger`; in `.priority` mode, dials
  /// tier-by-tier (healthy tiers first, cooling-down tiers last), launching all endpoints within a
  /// tier concurrently, advancing at 0 ms when every endpoint in the frontier tier fails/refuses,
  /// and staggering the next tier after `tierStagger` on silence. Throws only `CancellationError`.
  /// - Parameters:
  ///   - relays: the relays, in the order to try them.
  ///   - id: the host's relay id.
  ///   - token: this device's relay token, or its access token where the relays take no other;
  ///     nil for a relay the host's owner runs, which takes none.
  ///   - timeout: how long the whole try has.
  ///   - stagger: delay between sequential starts in `.auto` mode.
  ///   - mode: `.auto` (sequential stagger) or `.priority` (tiered staggered failover).
  ///   - tierStagger: delay before dialing the next tier on silence in `.priority` mode.
  ///   - attempted: a relay's try ended, unless the dial ended first.
  public static func dial(
    relays: [RelayEndpoint], id: String, token: String?, timeout: Duration, stagger: Duration = Relay.stagger,
    mode: RelayRoutingMode = .auto, tierStagger: Duration? = nil,
    open: @escaping @Sendable (URL, _ pin: String?) throws -> any RelaySocket,
    attempted: @escaping @Sendable (String, RelayAttempt) -> Void = { _, _ in }
  ) async throws -> RelayDialResult {
    struct SettledRefusal: Sendable {
      let refusal: RelayRefusal
      let sendsToken: Bool
    }

    enum Event: Sendable {
      case joined(any RelaySocket, String)
      /// A relay that did not join, with its refusal and tier index (for priority mode).
      case settled(SettledRefusal?, tierIndex: Int)
      /// The wait after the `started`th relay or tier ran out.
      case stagger(Int)
      case timeout
    }

    @Sendable func attempt(_ endpoint: RelayEndpoint, tierIndex: Int) async -> Event {
      let relay = endpoint.origin
      guard let url = socketURL(relay, path: connectPath(id)), let socket = try? open(url, endpoint.pin) else {
        attempted(relay, .unreachable)
        return .settled(nil, tierIndex: tierIndex)
      }
      do {
        try await socket.open()
      } catch {
        socket.close()
        if !Task.isCancelled { attempted(relay, .unreachable) }
        return .settled(nil, tierIndex: tierIndex)
      }
      socket.send(.text(connectMessage(token: endpoint.credential(token))))
      do {
        while true {
          if case .text(let text) = try await socket.receive(), isJoined(text) {
            attempted(relay, .joined)
            return .joined(socket, relay)
          }
        }
      } catch let closed as RelaySocketClosed {
        if !Task.isCancelled { attempted(relay, .answered) }
        // A relay that closed without a reason answered, but said nothing of the host.
        let refusal = closed.code.flatMap(RelayRefusal.init(closeCode:)) ?? .offline
        return .settled(SettledRefusal(refusal: refusal, sendsToken: endpoint.sendsToken), tierIndex: tierIndex)
      } catch {
        socket.close()
        return .settled(nil, tierIndex: tierIndex)
      }
    }

    guard !relays.isEmpty else { return .unreachable }

    // Build dial batches: one endpoint per batch in `.auto` mode, or grouped by (coolingDown, tier)
    // in `.priority` mode so healthy higher tiers are dialed concurrently before lower/cooling tiers.
    let batches: [[RelayEndpoint]]
    let effectiveStagger: Duration
    if mode == .priority {
      var healthyByTier: [Int: [RelayEndpoint]] = [:]
      var coolingByTier: [Int: [RelayEndpoint]] = [:]
      for (idx, endpoint) in relays.enumerated() {
        let key = endpoint.tier ?? idx
        if endpoint.coolingDown {
          coolingByTier[key, default: []].append(endpoint)
        } else {
          healthyByTier[key, default: []].append(endpoint)
        }
      }
      var grouped: [[RelayEndpoint]] = []
      for tier in healthyByTier.keys.sorted() {
        if let list = healthyByTier[tier], !list.isEmpty { grouped.append(list) }
      }
      for tier in coolingByTier.keys.sorted() {
        if let list = coolingByTier[tier], !list.isEmpty { grouped.append(list) }
      }
      batches = grouped
      effectiveStagger = tierStagger ?? (stagger == .zero ? .zero : Relay.priorityTierStagger)
    } else {
      batches = relays.map { [$0] }
      effectiveStagger = stagger
    }

    let result = await withTaskGroup(of: Event.self) { group -> RelayDialResult in
      var nextBatch = 0
      var remainingPerBatch = batches.map(\.count)
      var unsettled = relays.count
      var refusals: [SettledRefusal] = []

      func startNextBatch() {
        guard nextBatch < batches.count else { return }
        let batchIndex = nextBatch
        let batch = batches[batchIndex]
        nextBatch += 1
        let started = nextBatch
        for endpoint in batch {
          group.addTask { await attempt(endpoint, tierIndex: batchIndex) }
        }
        if nextBatch < batches.count {
          group.addTask {
            if effectiveStagger > .zero {
              try? await Task.sleep(for: effectiveStagger)
            }
            return .stagger(started)
          }
        }
      }
      func verdict() -> RelayDialResult {
        if refusals.isEmpty { return .unreachable }
        let official = refusals.filter(\.sendsToken).map(\.refusal)
        let own = refusals.filter { !$0.sendsToken }.map(\.refusal)
        // Official auth refusals (4403/4401) are strictly scoped to tokened official endpoints.
        if official.contains(.forbidden) { return .forbidden }
        if official.contains(.unauthorized) { return .unauthorized }
        if let other = official.first(where: { $0 != .offline }) { return .refused(other) }
        // Never let an owner-hosted refusal (such as 4401/4403) mask an official host-offline answer.
        if official.contains(.offline) { return .offline }
        if let other = own.first(where: { $0 != .offline }) { return .refused(other) }
        return .offline
      }
      /// Ends the try with `result`: the rest are given up, and a relay that joined meanwhile closed.
      func finish(_ result: RelayDialResult) async -> RelayDialResult {
        group.cancelAll()
        while let late = await group.next() {
          if case .joined(let socket, _) = late { socket.close() }
        }
        return result
      }

      group.addTask {
        try? await Task.sleep(for: timeout)
        return .timeout
      }
      startNextBatch()
      while let event = await group.next() {
        switch event {
        case .joined(let socket, let relay):
          return await finish(.joined(socket, relay: relay))
        case .settled(let refusal, let tierIndex):
          unsettled -= 1
          remainingPerBatch[tierIndex] -= 1
          if let refusal { refusals.append(refusal) }
          if unsettled == 0 { return await finish(verdict()) }
          // In `.auto` mode every batch has size 1; in `.priority` mode advance immediately (0 ms)
          // as soon as every endpoint in the current frontier tier has settled with a failure/refusal.
          if tierIndex == nextBatch - 1, remainingPerBatch[tierIndex] == 0 {
            startNextBatch()
          }
        case .stagger(let started):
          // Only the wait after the latest batch start counts.
          if started == nextBatch { startNextBatch() }
        case .timeout:
          return await finish(verdict())
        }
      }
      return verdict()
    }
    if Task.isCancelled {
      if case .joined(let socket, _) = result { socket.close() }
      throw CancellationError()
    }
    return result
  }
}

/// A transport over a socket the relay joined to the host: each binary message is one Noise
/// message, and the relay's own text, as its `pong`, is passed over but for `drain`, which says
/// the region is being emptied.
public final class RelayTransport: Transport {
  private let socket: any RelaySocket
  private let drained: @Sendable () -> Void

  public init(_ socket: any RelaySocket, drained: @escaping @Sendable () -> Void = {}) {
    self.socket = socket
    self.drained = drained
  }

  public func send(_ message: Data) throws {
    guard message.count <= maxNoiseMessage else { throw TransportError.tooLong }
    socket.send(.data(message))
  }

  public func receive() async throws -> Data {
    while true {
      let message: RelaySocketMessage
      do {
        message = try await socket.receive()
      } catch {
        throw TransportError.closed
      }
      guard case .data(let data) = message else {
        if case .text(let text) = message, Relay.isDrain(text) { drained() }
        continue
      }
      // The channel carries binary messages only, none longer than a Noise message.
      guard data.count <= maxNoiseMessage else {
        socket.close()
        throw TransportError.tooLong
      }
      return data
    }
  }

  public func close() {
    socket.close()
  }

  public func drained(below limit: Int) async {
    await socket.drained(below: limit)
  }
}
