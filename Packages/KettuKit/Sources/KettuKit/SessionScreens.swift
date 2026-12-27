import Foundation

/// A request that keeps the host's watches in step with the screens.
public enum ScreenRequest: Equatable, Sendable {
  case watch(String)
  case unwatch(String)
  /// The sessions in front, sorted.
  case show([String])
}

/// Which session each screen shows. Each screen holds a claim of its own, so a screen that goes
/// away gives up only its claim: the host keeps sending a session's patches while any screen shows
/// it, and hears which sessions are in front after each change.
///
/// Screens come and go in either order, so a session opened again, or shown on two screens,
/// would otherwise lose its updates to the other screen's unwatch.
///
/// A session no screen shows any more stays watched for a while among the last few left, as the
/// desktop keeps its recent sessions live, so going back to one shows it without reading it again.
public struct ScreenClaims: Sendable {
  /// How many sessions left stay watched.
  public static let keptCount = 3
  /// How long a session left stays watched.
  public static let keptFor: TimeInterval = 300

  private let keptCount: Int
  private let keptFor: TimeInterval
  private var claims: [UUID: String] = [:]
  /// Sessions the host currently sends patches for, distinct from on-screen `claims`.
  private var watched: Set<String> = []
  /// The sessions left that stay watched until a time, the latest left last.
  private var kept: [(sessionId: String, until: Date)] = []

  public init(keptCount: Int = Self.keptCount, keptFor: TimeInterval = Self.keptFor) {
    self.keptCount = keptCount
    self.keptFor = keptFor
  }

  public var sessionIds: Set<String> { Set(claims.values) }

  /// Sessions the host currently sends patches for.
  public var watchedSessionIds: Set<String> { watched }

  public func isOnScreen(_ sessionId: String) -> Bool { claims.values.contains(sessionId) }

  /// Whether the host currently sends the session's patches.
  public func isWatched(_ sessionId: String) -> Bool { watched.contains(sessionId) }

  /// When the next session left stops being watched.
  public var nextExpiry: Date? { kept.map(\.until).min() }

  /// `screen` shows `sessionId` in front; the session's load watches it when it is not watched yet.
  public mutating func appear(_ screen: UUID, sessionId: String) -> [ScreenRequest] {
    claims[screen] = sessionId
    kept.removeAll { $0.sessionId == sessionId }
    return [.show(sessionIds.sorted())]
  }

  /// Records that the host is now watching `sessionId`. If no screen shows it any more, keeps it
  /// among the recent few and unwatches any oldest one beyond `keptCount`.
  public mutating func didWatch(_ sessionId: String, at now: Date = .now) -> [ScreenRequest] {
    watched.insert(sessionId)
    guard !isOnScreen(sessionId) else {
      kept.removeAll { $0.sessionId == sessionId }
      return []
    }
    return keep(sessionId, at: now)
  }

  /// `screen` is gone. Its session, once no screen shows it, is kept watched when the host is
  /// watching it, and the oldest kept beyond the few is unwatched.
  public mutating func disappear(_ screen: UUID, at now: Date) -> [ScreenRequest] {
    guard let sessionId = claims.removeValue(forKey: screen) else { return [] }
    var requests: [ScreenRequest] = []
    if !isOnScreen(sessionId), watched.contains(sessionId) {
      requests = keep(sessionId, at: now)
    }
    return requests + [.show(sessionIds.sorted())]
  }

  /// Unwatches the sessions left whose time is up.
  public mutating func expire(at now: Date) -> [ScreenRequest] {
    let over = kept.filter { $0.until <= now }
    kept.removeAll { $0.until <= now }
    for entry in over { watched.remove(entry.sessionId) }
    return over.map { .unwatch($0.sessionId) }
  }

  /// Lets the sessions left go at once, as when the host dropped patches they missed.
  public mutating func releaseKept() -> [ScreenRequest] {
    let released = kept
    kept = []
    for entry in released { watched.remove(entry.sessionId) }
    return released.map { .unwatch($0.sessionId) }
  }

  /// The connection was made again, and the host forgot this device's watches: every prior watch
  /// is cleared, each session on screen is watched again, and the host hears which are in front
  /// (including an empty list so stale background focus from a prior session is cleared).
  public mutating func reconnected() -> [ScreenRequest] {
    kept = []
    watched = []
    let sessionIds = sessionIds.sorted()
    guard !sessionIds.isEmpty else { return [.show([])] }
    return sessionIds.map(ScreenRequest.watch) + [.show(sessionIds)]
  }

  private mutating func keep(_ sessionId: String, at now: Date) -> [ScreenRequest] {
    kept.removeAll { $0.sessionId == sessionId }
    kept.append((sessionId, now.addingTimeInterval(keptFor)))
    var requests: [ScreenRequest] = []
    while kept.count > keptCount {
      let evicted = kept.removeFirst().sessionId
      watched.remove(evicted)
      requests.append(.unwatch(evicted))
    }
    return requests
  }
}

/// The sessions this device's screens show. A session's watches go out one after another, in the
/// order its screens come and go, apart from other sessions', so opening one never waits for
/// another; which sessions are in front goes beside them, only when it changes.
@MainActor
public final class SessionScreens {
  private let client: HostClient
  private var claims: ScreenClaims
  /// Each session's latest request, which its next one waits for.
  private var tails: [String: Task<Void, any Error>] = [:]
  private var showTail: Task<Void, Never>?
  /// What the host last heard is in front, so a claim that changes nothing sends nothing.
  private var shown: [String]?
  private var expiry: Task<Void, Never>?
  /// Increments on each non-resumed reconnect so in-flight watches from the prior connection are ignored.
  private var connectionEpoch = 0
  /// Increments on each resync so an in-flight watch for an off-screen session is unwatched instead of kept.
  private var resyncEpoch = 0
  /// Called synchronously whenever a previously watched session is no longer watched by the host.
  public var onUnwatch: (@MainActor (String) -> Void)?

  public init(
    client: HostClient,
    keptCount: Int = ScreenClaims.keptCount,
    keptFor: TimeInterval = ScreenClaims.keptFor,
    onUnwatch: (@MainActor (String) -> Void)? = nil
  ) {
    self.client = client
    self.claims = ScreenClaims(keptCount: keptCount, keptFor: keptFor)
    self.onUnwatch = onUnwatch
  }

  /// The sessions on screen, which a reconnect loads and watches again.
  public var sessionIds: Set<String> { claims.sessionIds }

  public func isOnScreen(_ sessionId: String) -> Bool { claims.isOnScreen(sessionId) }

  /// Whether the host still sends the session's patches, so a live copy of it is current.
  public func isWatched(_ sessionId: String) -> Bool { claims.isWatched(sessionId) }

  public func appear(_ screen: UUID, sessionId: String) {
    send(claims.appear(screen, sessionId: sessionId))
    scheduleExpiry()
  }

  public func disappear(_ screen: UUID) {
    send(claims.disappear(screen, at: .now))
    scheduleExpiry()
  }

  /// The host dropped patches for this device: the sessions left are unwatched, so going back to
  /// one reads it again.
  public func releaseKept() {
    resyncEpoch += 1
    send(claims.releaseKept())
    scheduleExpiry()
  }

  /// Watches and opens a session a screen shows, after its watches before it, in one round trip;
  /// nil when no screen shows it any more by then.
  public func watchAndOpen(_ sessionId: String) async throws -> SessionSnapshot? {
    let previous = tails[sessionId]
    let client = client
    let opening = Task<SessionSnapshot?, any Error> { @MainActor [weak self] in
      _ = await previous?.result
      guard let self, self.isOnScreen(sessionId) else { return nil }
      let connEpoch = self.connectionEpoch
      let syncEpoch = self.resyncEpoch
      let snapshot = try await client.watchAndOpen(sessionId)
      return self.finishWatchAndOpen(sessionId, snapshot: snapshot, connEpoch: connEpoch, syncEpoch: syncEpoch)
    }
    chain(sessionId, Task { _ = try await opening.value })
    return try await opening.value
  }

  /// After a reconnect: watches and opens each session on screen again, all in one round trip,
  /// says which are in front, and returns once the host has answered, with the snapshot of each
  /// session watched again. A session whose watch failed, or that no screen shows any more, has
  /// none.
  @discardableResult
  public func reconnected() async -> [String: Result<SessionSnapshot, any Error>] {
    connectionEpoch += 1
    let epoch = connectionEpoch
    let syncEpoch = resyncEpoch
    let previouslyWatched = claims.watchedSessionIds
    let requests = claims.reconnected()
    shown = nil
    scheduleExpiry()
    for sessionId in previouslyWatched where !claims.isOnScreen(sessionId) {
      onUnwatch?(sessionId)
    }
    let watchIds = requests.compactMap { request -> String? in
      guard case .watch(let sessionId) = request else { return nil }
      return sessionId
    }
    // Each open right behind its watch, so the host sends every batch after the snapshot.
    let calls = watchIds.flatMap { id -> [(method: String, params: JSONValue)] in
      let params = JSONValue.object(["sessionId": .string(id)])
      return [("sessions.watch", params), ("sessions.open", params)]
    }
    let previous = watchIds.compactMap { tails[$0] }
    let channel = client.channel
    let reopening = Task<[String: Result<SessionSnapshot, any Error>], Never> { @MainActor [weak self] in
      for request in previous { _ = await request.result }
      guard let self, self.connectionEpoch == epoch else { return [:] }
      let results = calls.isEmpty ? [] : await channel.requests(calls)
      return self.finishReconnected(
        watchIds: watchIds, results: results, previouslyWatched: previouslyWatched,
        epoch: epoch, syncEpoch: syncEpoch)
    }
    for sessionId in watchIds { chain(sessionId, Task<Void, any Error> { _ = await reopening.value }) }
    for case .show(let sessionIds) in requests { show(sessionIds) }
    return await reopening.value
  }

  private func finishWatchAndOpen(
    _ sessionId: String, snapshot: SessionSnapshot, connEpoch: Int, syncEpoch: Int
  ) -> SessionSnapshot? {
    // A non-resumed reconnect happened while this request was in flight: the host forgot all prior
    // watches, so this snapshot belongs to the old connection and is no longer watched.
    guard connectionEpoch == connEpoch else { return nil }
    // The host dropped patches (resync) while this request was in flight and no screen shows the
    // session any more: drop the host watch so reopening reads a fresh snapshot.
    if resyncEpoch != syncEpoch, !claims.isOnScreen(sessionId) {
      send([.unwatch(sessionId)])
      return nil
    }
    send(claims.didWatch(sessionId, at: .now))
    scheduleExpiry()
    return snapshot
  }

  private func finishReconnected(
    watchIds: [String], results: [Result<JSONValue, any Error>], previouslyWatched: Set<String>,
    epoch: Int, syncEpoch: Int
  ) -> [String: Result<SessionSnapshot, any Error>] {
    guard connectionEpoch == epoch else { return [:] }
    var snapshots: [String: Result<SessionSnapshot, any Error>] = [:]
    for (index, sessionId) in watchIds.enumerated() {
      let watch = results.indices.contains(2 * index) ? results[2 * index] : .failure(CancellationError())
      if case .success = watch {
        if resyncEpoch != syncEpoch, !claims.isOnScreen(sessionId) {
          send([.unwatch(sessionId)])
        } else {
          send(claims.didWatch(sessionId, at: .now))
          let open = results.indices.contains(2 * index + 1) ? results[2 * index + 1] : .failure(CancellationError())
          let snapshot = open.flatMap { value in Result<SessionSnapshot, any Error> { try value.decode() } }
          client.clock.read(hostNow: (try? snapshot.get())?.hostNow, at: .now)
          snapshots[sessionId] = snapshot
        }
      } else if previouslyWatched.contains(sessionId) {
        onUnwatch?(sessionId)
      }
    }
    scheduleExpiry()
    return snapshots
  }

  private func send(_ requests: [ScreenRequest]) {
    for request in requests {
      switch request {
      case .watch(let sessionId): enqueue(sessionId) { try await $0.watch(sessionId) }
      case .unwatch(let sessionId):
        onUnwatch?(sessionId)
        enqueue(sessionId) { try await $0.unwatch(sessionId) }
      case .show(let sessionIds): show(sessionIds)
      }
    }
  }

  private func show(_ sessionIds: [String]) {
    guard sessionIds != shown else { return }
    shown = sessionIds
    let previous = showTail
    let client = client
    showTail = Task {
      _ = await previous?.value
      try? await client.show(sessionIds)
    }
  }

  /// Unwatches the sessions left once their time is up.
  private func scheduleExpiry() {
    expiry?.cancel()
    expiry = nil
    guard let next = claims.nextExpiry else { return }
    expiry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
      guard !Task.isCancelled, let self else { return }
      self.send(self.claims.expire(at: .now))
      self.scheduleExpiry()
    }
  }

  private func enqueue(_ sessionId: String, _ request: @escaping @Sendable (HostClient) async throws -> Void) {
    let previous = tails[sessionId]
    let client = client
    chain(
      sessionId,
      Task {
        _ = await previous?.result
        try await request(client)
      })
  }

  /// Makes `request` the session's latest, and lets it go once it ended while still the latest.
  private func chain(_ sessionId: String, _ request: Task<Void, any Error>) {
    tails[sessionId] = request
    Task { [weak self] in
      _ = await request.result
      if self?.tails[sessionId] == request { self?.tails[sessionId] = nil }
    }
  }
}
