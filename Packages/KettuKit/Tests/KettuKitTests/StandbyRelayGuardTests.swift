import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// An async gate that pauses a relay operation until released (or cancelled) and notifies tests
/// once the operation has entered the gate.
private final class AsyncGate: Sendable {
  private struct State {
    var entered = false
    var released = false
    var waiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    var enterWaiters: [CheckedContinuation<Void, Never>] = []
  }

  private let state = Mutex(State())

  func waitUntilEntered() async {
    await withCheckedContinuation { continuation in
      let already: Bool = state.withLock { state in
        if state.entered { return true }
        state.enterWaiters.append(continuation)
        return false
      }
      if already { continuation.resume() }
    }
  }

  func wait() async throws {
    enum Entry { case waiting, open, cancelled }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let (entry, enterWaiters) = state.withLock { state -> (Entry, [CheckedContinuation<Void, Never>]) in
          state.entered = true
          let ew = state.enterWaiters
          state.enterWaiters.removeAll()
          if state.released { return (.open, ew) }
          // A cancel that came first found nothing to resume.
          if Task.isCancelled { return (.cancelled, ew) }
          state.waiters[id] = continuation
          return (.waiting, ew)
        }
        for waiter in enterWaiters { waiter.resume() }
        switch entry {
        case .waiting: break
        case .open: continuation.resume()
        case .cancelled: continuation.resume(throwing: CancellationError())
        }
      }
    } onCancel: {
      // Only this wait ends; another socket may be waiting at the same gate.
      let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
      waiter?.resume(throwing: CancellationError())
    }
  }

  func release() {
    let waiters = state.withLock { state -> [CheckedContinuation<Void, any Error>] in
      state.released = true
      defer { state.waiters.removeAll() }
      return Array(state.waiters.values)
    }
    for waiter in waiters { waiter.resume() }
  }
}

/// Wraps a `FakeRelaySocket` so it opens once `start` lets it, and the first `receive()` on matching
/// URLs pauses on `gate`.
private final class GatedRelaySocket: RelaySocket {
  private let inner: any RelaySocket
  private let start: AsyncGate
  private let gate: AsyncGate?
  private let gatedOnce = Mutex(false)

  init(inner: any RelaySocket, start: AsyncGate, gate: AsyncGate?) {
    self.inner = inner
    self.start = start
    self.gate = gate
  }

  func open() async throws {
    do {
      try await start.wait()
    } catch {
      inner.close()
      throw error
    }
    try await inner.open()
  }
  func send(_ message: RelaySocketMessage) { inner.send(message) }
  func drained(below limit: Int) async { await inner.drained(below: limit) }

  func receive() async throws -> RelaySocketMessage {
    let message = try await inner.receive()
    if let gate {
      let shouldWait = gatedOnce.withLock { done -> Bool in
        guard !done else { return false }
        done = true
        return true
      }
      if shouldWait {
        do {
          try await gate.wait()
        } catch {
          inner.close()
          throw error
        }
      }
    }
    return message
  }

  func close() { inner.close() }
}

private let standbyLoopback = DirectAddress(host: "127.0.0.1", port: 19987)

private final class StandbyGuardEnv: Sendable {
  final class Controls: Sendable {
    let relayOn = Mutex(true)
    let tokens = Mutex<[String?]>(["token-a"])
    let account = Mutex<String?>("acct-a")
    let directLatency = Mutex<Duration>(.zero)
  }

  let setup: Setup
  let relays = FakeRelays()
  let controls = Controls()
  let channel: RemoteChannel
  let recorder: Recorder
  /// Holds every relay socket until the channel is connected, so the direct path wins the first
  /// dial however slow the machine is.
  private let relaysStart: AsyncGate

  func connected() async throws {
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .direct(standbyLoopback))
    relaysStart.release()
  }

  func setRelayOn(_ on: Bool) { controls.relayOn.withLock { $0 = on } }
  func setAccount(_ account: String?, tokens: [String?]) {
    controls.account.withLock { $0 = account }
    controls.tokens.withLock { $0 = tokens }
  }

  init(relay: HostRelay, gateOfficial: AsyncGate? = nil, ownRelayOrigin: String? = nil) async {
    let base = await Setup(addresses: [standbyLoopback])
    self.setup = base
    let relays = self.relays
    let relaysStart = AsyncGate()
    self.relaysStart = relaysStart
    if let ownRelayOrigin { relays.own(ownRelayOrigin) }
    relays.online(relay.id, host: base.host)
    await base.host.useRelay(relay)
    await base.host.listen(at: [standbyLoopback])
    await base.host.speak(3)
    await base.host.offer(features: [standbyFeature])

    var known = base.known
    known.relay = relay
    let controls = self.controls
    var access = RemoteChannel.RelayAccess(
      main: mainRelay,
      token: { _ in controls.tokens.withLock { $0.first ?? nil } },
      allowed: { controls.relayOn.withLock { $0 } },
      open: { url, pin in
        let raw = try relays.open(url, pin)
        let isOfficial = url.host() == URL(string: mainRelay)?.host()
        return GatedRelaySocket(inner: raw, start: relaysStart, gate: isOfficial ? gateOfficial : nil)
      }
    )
    access.stagger = .milliseconds(50)

    var timing = fastTiming
    timing.attempt = .seconds(3)
    timing.compareAfter = .seconds(60)
    timing.rejoin = .seconds(60)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [device = base.device] in device },
      relay: access,
      account: { controls.account.withLock { $0 } },
      timing: timing,
      connect: { _ in
        let delay = controls.directLatency.withLock { $0 }
        if delay > .zero { try await Task.sleep(for: delay) }
        return await base.host.connect()
      }
    )
    self.channel = channel
    self.recorder = Recorder(channel.messages())
  }
}

@Suite struct StandbyRelayGuardTests {
  /// Turning off the Kettu relay while an official standby join is in flight cancels the join and
  /// never installs the standby or leaves a relay socket open.
  @Test func cancelsInFlightOfficialStandbyWhenRelayTurnedOff() async throws {
    let gate = AsyncGate()
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 21, count: 32)), urls: [mainRelay])
    let env = await StandbyGuardEnv(relay: hostRelay, gateOfficial: gate)

    try await env.connected()

    // Wait until joinStandby has dialed the official relay and paused mid-join.
    await gate.waitUntilEntered()
    #expect(await !env.channel.hasStandby)

    // Turn off the official relay while the join is in flight.
    env.setRelayOn(false)
    await env.channel.relayChanged()
    gate.release()

    try await waitFor { env.relays.sockets.allSatisfy { $0.isClosed } }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(await !env.channel.hasStandby)
    #expect(await !env.setup.host.hasStandby)
    #expect(try await env.channel.request("echo", "direct-ok") == "direct-ok")
    await env.channel.stop()
  }

  /// Even if the Kettu relay flag flips right before the handshake finishes (before relayChanged
  /// arrives), joinStandby re-checks after the handshake and closes the transport instead of
  /// storing it as standby.
  @Test func dropsOfficialStandbyAfterHandshakeWhenRelayFlagFlippedMidJoin() async throws {
    let gate = AsyncGate()
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 22, count: 32)), urls: [mainRelay])
    let env = await StandbyGuardEnv(relay: hostRelay, gateOfficial: gate)

    try await env.connected()
    await gate.waitUntilEntered()

    // Flip allowed() to false without calling relayChanged() yet, then let the handshake finish.
    env.setRelayOn(false)
    gate.release()

    try await waitFor { env.relays.sockets.allSatisfy { $0.isClosed } }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(await !env.channel.hasStandby)
    #expect(await !env.setup.host.hasStandby)
    await env.channel.stop()
  }

  /// Signing out or switching accounts while an official standby join is in flight cancels the
  /// join and does not keep an official standby.
  @Test func cancelsInFlightOfficialStandbyOnSignOutAndAccountSwitch() async throws {
    for nextAccount in [nil, "acct-b"] as [String?] {
      let gate = AsyncGate()
      let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 23, count: 32)), urls: [mainRelay])
      let env = await StandbyGuardEnv(relay: hostRelay, gateOfficial: gate)

      try await env.connected()
      await gate.waitUntilEntered()

      env.setAccount(nextAccount, tokens: nextAccount == nil ? [nil] : ["token-b"])
      await env.channel.accountChanged()
      gate.release()

      try await waitFor { env.relays.sockets.allSatisfy { $0.isClosed } }
      try? await Task.sleep(for: .milliseconds(50))
      #expect(await !env.channel.hasStandby)
      #expect(await !env.setup.host.hasStandby)
      #expect(try await env.channel.request("echo", "still-direct") == "still-direct")
      await env.channel.stop()
    }
  }

  /// When a host has both official and own relays, turning off the official relay mid-join cancels
  /// the official join and still allows an owner-hosted standby to join; signing out leaves the
  /// own-relay standby undisturbed.
  @Test func replacesCancelledOfficialJoinWithOwnRelayStandbyWhenRelayTurnedOff() async throws {
    let gate = AsyncGate()
    let hostRelay = HostRelay(
      id: Relay.hostId(publicKey: Data(repeating: 24, count: 32)),
      urls: [mainRelay],
      own: OwnRelayEndpoint(url: ownRelay, pin: ownPin)
    )
    let env = await StandbyGuardEnv(relay: hostRelay, gateOfficial: gate, ownRelayOrigin: ownRelay)

    // Prefer official first so the initial standby attempt dials mainRelay and hits the gate.
    await env.channel.setRelayRoutePreference(.official)
    try await env.connected()
    await gate.waitUntilEntered()

    // Turn off official relay: official join is cancelled and own-relay standby joins instead.
    env.setRelayOn(false)
    await env.channel.relayChanged()
    gate.release()

    try await waitFor { await env.channel.hasStandby }
    let officialSockets = env.relays.sockets.filter { $0.url.host() == URL(string: mainRelay)?.host() }
    let ownSockets = env.relays.sockets.filter { $0.url.host() == URL(string: ownRelay)?.host() }
    try await waitFor { officialSockets.allSatisfy { $0.isClosed } }
    #expect(ownSockets.contains { !$0.isClosed })

    // Signing out leaves the own-relay standby undisturbed.
    env.setAccount(nil, tokens: [nil])
    await env.channel.accountChanged()
    try? await Task.sleep(for: .milliseconds(50))
    #expect(await env.channel.hasStandby)
    #expect(ownSockets.contains { !$0.isClosed })
    await env.channel.stop()
  }

  /// Even if an official standby is already standing by when relay access flips off, comparePaths
  /// and takeOver refuse to promote the session onto the disallowed relay and close it instead.
  @Test func compareNowAndTakeOverRefuseDisallowedOfficialStandby() async throws {
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 25, count: 32)), urls: [mainRelay])
    let env = await StandbyGuardEnv(relay: hostRelay)

    try await env.connected()
    try await waitFor { await env.channel.hasStandby }

    // Flip allowed() off without calling relayChanged(), then compare paths.
    env.setRelayOn(false)
    await env.channel.comparePaths()

    try await waitFor { env.relays.sockets.allSatisfy { $0.isClosed } }
    #expect(await !env.channel.hasStandby)
    #expect(env.recorder.reaches.last == .direct(standbyLoopback))
    #expect(try await env.channel.request("echo", "stayed-direct") == "stayed-direct")
    await env.channel.stop()
  }
}
