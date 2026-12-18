import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite struct ScreenClaimsTests {
  let start = Date(timeIntervalSince1970: 1_000)

  @Test func appearDoesNotMarkAnUnwatchedSessionAsWatched() {
    var claims = ScreenClaims()
    let screen = UUID()
    #expect(claims.appear(screen, sessionId: "s-1") == [.show(["s-1"])])
    #expect(claims.isOnScreen("s-1"))
    #expect(!claims.isWatched("s-1"))
    #expect(claims.didWatch("s-1", at: start) == [])
    #expect(claims.isWatched("s-1"))
  }

  @Test func keepsASessionLeftWatchedUntilItsTimeIsUp() {
    var claims = ScreenClaims()
    let screen = UUID()
    _ = claims.appear(screen, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    #expect(claims.disappear(screen, at: start) == [.show([])])
    #expect(claims.isWatched("s-1"))
    #expect(!claims.isOnScreen("s-1"))
    #expect(claims.expire(at: start.addingTimeInterval(ScreenClaims.keptFor - 1)) == [])
    #expect(claims.isWatched("s-1"))
    #expect(claims.expire(at: start.addingTimeInterval(ScreenClaims.keptFor)) == [.unwatch("s-1")])
    #expect(!claims.isWatched("s-1"))
    // Reopening after expiry must stay unwatched until watchAndOpen completes.
    #expect(claims.appear(UUID(), sessionId: "s-1") == [.show(["s-1"])])
    #expect(claims.isOnScreen("s-1"))
    #expect(!claims.isWatched("s-1"))
  }

  @Test func unwatchesTheOldestSessionLeftBeyondTheFew() {
    var claims = ScreenClaims()
    var requests: [ScreenRequest] = []
    for index in 1...(ScreenClaims.keptCount + 1) {
      let screen = UUID()
      let at = start.addingTimeInterval(Double(index))
      _ = claims.appear(screen, sessionId: "s-\(index)")
      _ = claims.didWatch("s-\(index)", at: at)
      requests = claims.disappear(screen, at: at)
    }
    #expect(requests == [.unwatch("s-1"), .show([])])
    #expect(!claims.isWatched("s-1"))
    #expect(claims.isWatched("s-\(ScreenClaims.keptCount + 1)"))
    // Reopening the evicted session must not treat it as watched before watchAndOpen runs.
    #expect(claims.appear(UUID(), sessionId: "s-1") == [.show(["s-1"])])
    #expect(claims.isOnScreen("s-1"))
    #expect(!claims.isWatched("s-1"))
  }

  @Test func takesASessionLeftBackOnScreenWithoutLettingItGo() {
    var claims = ScreenClaims()
    let first = UUID()
    _ = claims.appear(first, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    _ = claims.disappear(first, at: start)
    #expect(claims.appear(UUID(), sessionId: "s-1") == [.show(["s-1"])])
    #expect(claims.isOnScreen("s-1"))
    #expect(claims.isWatched("s-1"))
    #expect(claims.expire(at: start.addingTimeInterval(ScreenClaims.keptFor)) == [])
    #expect(claims.isWatched("s-1"))
  }

  @Test func keepsASessionAnotherScreenStillShows() {
    var claims = ScreenClaims()
    let first = UUID()
    _ = claims.appear(first, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    _ = claims.appear(UUID(), sessionId: "s-1")
    #expect(claims.disappear(first, at: start) == [.show(["s-1"])])
    #expect(claims.nextExpiry == nil)
    #expect(claims.isWatched("s-1"))
  }

  @Test func watchesOnlyTheSessionsOnScreenAfterAReconnect() {
    var claims = ScreenClaims()
    let left = UUID()
    _ = claims.appear(left, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    _ = claims.disappear(left, at: start)
    _ = claims.appear(UUID(), sessionId: "s-2")
    _ = claims.didWatch("s-2", at: start)
    #expect(claims.reconnected() == [.watch("s-2"), .show(["s-2"])])
    #expect(!claims.isWatched("s-1"))
    #expect(!claims.isWatched("s-2"))
    // Reopening the previously kept session after reconnect stays unwatched until watched again.
    _ = claims.appear(UUID(), sessionId: "s-1")
    #expect(!claims.isWatched("s-1"))
    // Once the reconnect watch for s-2 succeeds, it is watched again.
    #expect(claims.didWatch("s-2", at: start) == [])
    #expect(claims.isWatched("s-2"))
  }

  @Test func reconnectedWithNoSessionsOnScreenClearsHostShownList() {
    var claims = ScreenClaims()
    let left = UUID()
    _ = claims.appear(left, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    _ = claims.disappear(left, at: start)
    #expect(claims.reconnected() == [.show([])])
  }

  @Test func letsTheSessionsLeftGoAtOnce() {
    var claims = ScreenClaims()
    let left = UUID()
    _ = claims.appear(left, sessionId: "s-1")
    _ = claims.didWatch("s-1", at: start)
    _ = claims.disappear(left, at: start)
    _ = claims.appear(UUID(), sessionId: "s-2")
    _ = claims.didWatch("s-2", at: start)
    #expect(claims.releaseKept() == [.unwatch("s-1")])
    #expect(!claims.isWatched("s-1"))
    #expect(claims.isWatched("s-2"))
    #expect(claims.releaseKept() == [])
    // Reopening the released session stays unwatched even after appear.
    _ = claims.appear(UUID(), sessionId: "s-1")
    #expect(!claims.isWatched("s-1"))
  }

  @Test func doesNotKeepAnUnwatchedSessionOnDisappear() {
    var claims = ScreenClaims()
    for index in 1...ScreenClaims.keptCount {
      let screen = UUID()
      let at = start.addingTimeInterval(Double(index))
      _ = claims.appear(screen, sessionId: "s-\(index)")
      _ = claims.didWatch("s-\(index)", at: at)
      _ = claims.disappear(screen, at: at)
    }
    let failedScreen = UUID()
    _ = claims.appear(failedScreen, sessionId: "s-failed")
    #expect(claims.disappear(failedScreen, at: start.addingTimeInterval(10)) == [.show([])])
    #expect(claims.isWatched("s-1"))
    #expect(!claims.isWatched("s-failed"))
  }

  @Test func didWatchAfterDisappearKeepsSessionAndEvictsOldest() {
    var claims = ScreenClaims()
    for index in 1...ScreenClaims.keptCount {
      let screen = UUID()
      let at = start.addingTimeInterval(Double(index))
      _ = claims.appear(screen, sessionId: "s-\(index)")
      _ = claims.didWatch("s-\(index)", at: at)
      _ = claims.disappear(screen, at: at)
    }
    let screen = UUID()
    _ = claims.appear(screen, sessionId: "s-4")
    #expect(claims.disappear(screen, at: start.addingTimeInterval(10)) == [.show([])])
    #expect(claims.didWatch("s-4", at: start.addingTimeInterval(11)) == [.unwatch("s-1")])
    #expect(!claims.isWatched("s-1"))
    #expect(claims.isWatched("s-4"))
  }
}

/// A mock channel for `SessionScreens` tests with programmable errors and optional open gate.
private final class ScreenTestChannel: HostChannel, Sendable {
  struct State {
    var requests: [(method: String, params: JSONValue)] = []
    var errors: [String: HostRequestError] = [:]
    var holdNextOpen = false
    var openEntered: CheckedContinuation<Void, Never>?
    var openGate: CheckedContinuation<Void, Never>?
  }

  private let state = Mutex(State())

  var requests: [(method: String, params: JSONValue)] { state.withLock { $0.requests } }

  func setError(_ error: HostRequestError?, for method: String) {
    state.withLock { $0.errors[method] = error }
  }

  func holdNextOpen() {
    state.withLock { $0.holdNextOpen = true }
  }

  func waitUntilOpenEntered() async {
    await withCheckedContinuation { continuation in
      let alreadyHeld = state.withLock { state -> Bool in
        if state.openGate != nil { return true }
        state.openEntered = continuation
        return false
      }
      if alreadyHeld { continuation.resume() }
    }
  }

  func releaseHeldOpen() {
    let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
      defer { state.openGate = nil }
      return state.openGate
    }
    gate?.resume()
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    let (error, shouldHold) = state.withLock { state -> (HostRequestError?, Bool) in
      state.requests.append((method, params))
      let hold = method == "sessions.open" && state.holdNextOpen
      if hold { state.holdNextOpen = false }
      return (state.errors[method], hold)
    }
    if shouldHold {
      await withCheckedContinuation { continuation in
        let entered = state.withLock { state -> CheckedContinuation<Void, Never>? in
          state.openGate = continuation
          defer { state.openEntered = nil }
          return state.openEntered
        }
        entered?.resume()
      }
    }
    if let error { throw error }
    if method == "sessions.open" {
      return ["session": [:], "entries": [], "seq": 1]
    }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@MainActor
@Suite struct SessionScreensTests {
  @Test func evictionBeyondKeptCountClearsWatchedAndReopensOnReturn() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    for index in 1...(ScreenClaims.keptCount + 1) {
      let id = "s-\(index)"
      let screen = UUID()
      screens.appear(screen, sessionId: id)
      #expect(!screens.isWatched(id))
      let snapshot = try await screens.watchAndOpen(id)
      #expect(snapshot != nil)
      #expect(screens.isWatched(id))
      screens.disappear(screen)
    }

    #expect(unwatched == ["s-1"])
    #expect(!screens.isWatched("s-1"))
    #expect(screens.isWatched("s-\(ScreenClaims.keptCount + 1)"))

    // Returning to the evicted session: appear() must NOT make isWatched() true.
    let returnEvicted = UUID()
    screens.appear(returnEvicted, sessionId: "s-1")
    #expect(screens.isOnScreen("s-1"))
    #expect(!screens.isWatched("s-1"))

    // Calling watchAndOpen() re-watches it and marks it watched again.
    let refreshed = try await screens.watchAndOpen("s-1")
    #expect(refreshed != nil)
    #expect(screens.isWatched("s-1"))
    let s1Opens = channel.requests.filter { $0.method == "sessions.open" && $0.params["sessionId"] == .string("s-1") }
    #expect(s1Opens.count == 2)
  }

  @Test func returningToKeptSessionPreservesFastPath() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    for index in 1...ScreenClaims.keptCount {
      let id = "s-\(index)"
      let screen = UUID()
      screens.appear(screen, sessionId: id)
      _ = try await screens.watchAndOpen(id)
      screens.disappear(screen)
    }

    #expect(unwatched.isEmpty)
    // Returning to s-1 while still within keptCount and keptFor keeps isWatched true.
    screens.appear(UUID(), sessionId: "s-1")
    #expect(screens.isOnScreen("s-1"))
    #expect(screens.isWatched("s-1"))
  }

  @Test func keptForExpiryUnwatchesAndStaysUnwatchedAfterAppear() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(
      client: HostClient(channel: channel), keptFor: 0.05, onUnwatch: { unwatched.append($0) })

    let screen = UUID()
    screens.appear(screen, sessionId: "s-1")
    _ = try await screens.watchAndOpen("s-1")
    screens.disappear(screen)
    #expect(screens.isWatched("s-1"))

    let deadline = ContinuousClock.now + .seconds(2)
    while screens.isWatched("s-1"), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }

    #expect(!screens.isWatched("s-1"))
    #expect(unwatched == ["s-1"])
    screens.appear(UUID(), sessionId: "s-1")
    #expect(screens.isOnScreen("s-1"))
    #expect(!screens.isWatched("s-1"))
  }

  @Test func releaseKeptUnwatchesKeptButKeepsOnScreenWatched() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    let keptScreen = UUID()
    screens.appear(keptScreen, sessionId: "s-1")
    _ = try await screens.watchAndOpen("s-1")
    screens.disappear(keptScreen)

    let visibleScreen = UUID()
    screens.appear(visibleScreen, sessionId: "s-2")
    _ = try await screens.watchAndOpen("s-2")

    screens.releaseKept()
    #expect(unwatched == ["s-1"])
    #expect(!screens.isWatched("s-1"))
    #expect(screens.isWatched("s-2"))

    screens.appear(UUID(), sessionId: "s-1")
    #expect(!screens.isWatched("s-1"))
  }

  @Test func reconnectedDropsKeptAndRewatchesOnScreen() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    let keptScreen = UUID()
    screens.appear(keptScreen, sessionId: "s-1")
    _ = try await screens.watchAndOpen("s-1")
    screens.disappear(keptScreen)

    let visibleScreen = UUID()
    screens.appear(visibleScreen, sessionId: "s-2")
    _ = try await screens.watchAndOpen("s-2")

    await screens.reconnected()
    #expect(unwatched == ["s-1"])
    #expect(!screens.isWatched("s-1"))
    #expect(screens.isWatched("s-2"))

    screens.appear(UUID(), sessionId: "s-1")
    #expect(!screens.isWatched("s-1"))
  }

  @Test func reconnectedWatchesAndOpensEachSessionOnScreenInOneGo() async throws {
    let channel = ScreenTestChannel()
    let screens = SessionScreens(client: HostClient(channel: channel))
    for id in ["s-1", "s-2"] {
      screens.appear(UUID(), sessionId: id)
      _ = try await screens.watchAndOpen(id)
    }
    let before = channel.requests.count

    let snapshots = await screens.reconnected()
    let sent = channel.requests.dropFirst(before).filter { $0.method != "sessions.show" }
    #expect(sent.map(\.method) == ["sessions.watch", "sessions.open", "sessions.watch", "sessions.open"])
    #expect(sent.map { $0.params["sessionId"] } == [.string("s-1"), .string("s-1"), .string("s-2"), .string("s-2")])
    #expect(Set(snapshots.keys) == ["s-1", "s-2"])
    #expect(snapshots.values.allSatisfy { (try? $0.get()) != nil })
    #expect(screens.isWatched("s-1") && screens.isWatched("s-2"))
  }

  @Test func watchAndOpenDoesNotWaitForAnotherSession() async throws {
    let channel = ScreenTestChannel()
    channel.holdNextOpen()
    let screens = SessionScreens(client: HostClient(channel: channel))
    screens.appear(UUID(), sessionId: "s-1")
    let first = Task { try await screens.watchAndOpen("s-1") }
    await channel.waitUntilOpenEntered()

    screens.appear(UUID(), sessionId: "s-2")
    let second = try await screens.watchAndOpen("s-2")
    #expect(second != nil)
    #expect(screens.isWatched("s-2"))
    #expect(!screens.isWatched("s-1"))

    channel.releaseHeldOpen()
    #expect(try await first.value != nil)
    #expect(screens.isWatched("s-1"))
  }

  @Test func failedWatchAndOpenDoesNotMarkSessionWatched() async throws {
    let channel = ScreenTestChannel()
    channel.setError(HostRequestError(code: "failed", message: "boom"), for: "sessions.open")
    let screens = SessionScreens(client: HostClient(channel: channel))

    let screen = UUID()
    screens.appear(screen, sessionId: "s-1")
    await #expect(throws: HostRequestError.self) {
      _ = try await screens.watchAndOpen("s-1")
    }
    #expect(screens.isOnScreen("s-1"))
    #expect(!screens.isWatched("s-1"))

    // Once the error clears, retrying watchAndOpen succeeds and marks watched.
    channel.setError(nil, for: "sessions.open")
    let snapshot = try await screens.watchAndOpen("s-1")
    #expect(snapshot != nil)
    #expect(screens.isWatched("s-1"))
  }

  @Test func failedReconnectedWatchDoesNotMarkSessionWatched() async throws {
    let channel = ScreenTestChannel()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    screens.appear(UUID(), sessionId: "s-2")
    _ = try await screens.watchAndOpen("s-2")
    #expect(screens.isWatched("s-2"))

    channel.setError(HostRequestError(code: "failed", message: "offline"), for: "sessions.watch")
    let snapshots = await screens.reconnected()
    #expect(snapshots.isEmpty)
    #expect(!screens.isWatched("s-2"))
    #expect(unwatched == ["s-2"])
  }

  @Test func inFlightWatchAndOpenDuringReconnectIsDiscarded() async throws {
    let channel = ScreenTestChannel()
    channel.holdNextOpen()
    let screens = SessionScreens(client: HostClient(channel: channel))

    let screen = UUID()
    screens.appear(screen, sessionId: "s-1")
    let opening = Task { try await screens.watchAndOpen("s-1") }
    await channel.waitUntilOpenEntered()

    // Leave the screen and trigger a non-resumed reconnect while watchAndOpen is in flight.
    screens.disappear(screen)
    let reconnecting = Task { await screens.reconnected() }
    await Task.yield()

    channel.releaseHeldOpen()
    let snapshot = try await opening.value
    _ = await reconnecting.value

    #expect(snapshot == nil)
    #expect(!screens.isWatched("s-1"))
  }

  @Test func inFlightWatchAndOpenDuringResyncWhileOffScreenIsUnwatched() async throws {
    let channel = ScreenTestChannel()
    channel.holdNextOpen()
    var unwatched: [String] = []
    let screens = SessionScreens(client: HostClient(channel: channel), onUnwatch: { unwatched.append($0) })

    let screen = UUID()
    screens.appear(screen, sessionId: "s-1")
    let opening = Task { try await screens.watchAndOpen("s-1") }
    await channel.waitUntilOpenEntered()

    // Leave the screen and receive a resync while watchAndOpen is in flight.
    screens.disappear(screen)
    screens.releaseKept()
    channel.releaseHeldOpen()

    let snapshot = try await opening.value
    #expect(snapshot == nil)
    #expect(!screens.isWatched("s-1"))
    #expect(unwatched == ["s-1"])
  }

  @Test func supersededReconnectSkipsRedundantBatchRequests() async throws {
    let channel = ScreenTestChannel()
    channel.holdNextOpen()
    let screens = SessionScreens(client: HostClient(channel: channel))

    let screen = UUID()
    screens.appear(screen, sessionId: "s-1")
    let opening = Task { try await screens.watchAndOpen("s-1") }
    await channel.waitUntilOpenEntered()

    // Trigger two rapid reconnects while the prior watchAndOpen is still queued ahead of them.
    let staleReconnect = Task { await screens.reconnected() }
    let latestReconnect = Task { await screens.reconnected() }
    await Task.yield()

    channel.releaseHeldOpen()
    let initialSnapshot = try await opening.value
    let staleSnapshots = await staleReconnect.value
    let latestSnapshots = await latestReconnect.value

    #expect(initialSnapshot == nil)
    #expect(staleSnapshots.isEmpty)
    #expect(latestSnapshots["s-1"] != nil)
    #expect(screens.isWatched("s-1"))
    // Only the initial open and the latest reconnect should have sent sessions.open; the superseded
    // reconnect must skip its redundant batch.
    let openRequests = channel.requests.filter {
      $0.method == "sessions.open" && $0.params["sessionId"] == .string("s-1")
    }
    #expect(openRequests.count == 2)
  }
}
