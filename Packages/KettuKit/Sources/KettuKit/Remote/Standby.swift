import Foundation
import Synchronization
import os

/// A transport whose reader can let go of it without losing what is on its way, so a connection
/// passes from one reader to the next: from the session to the standby when a move keeps it, and
/// back when the standby takes the session over. It reads at most one message ahead.
final class HandoffTransport: Transport {
  /// The read a reader let go of.
  struct Released: Error {}

  private struct State {
    var ready: [Data] = []
    var ended: (any Error)?
    var reader: CheckedContinuation<Data, any Error>?
    var pumping = false
    /// The pump waits here while what it read waits for a reader.
    var pump: CheckedContinuation<Void, Never>?
  }

  let inner: any Transport
  private let state = Mutex(State())

  init(_ inner: any Transport) {
    self.inner = inner
  }

  func send(_ message: Data) throws { try inner.send(message) }

  func drained(below limit: Int) async { await inner.drained(below: limit) }

  func close() {
    inner.close()
  }

  func receive() async throws -> Data {
    startPump()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let (ready, pump) = state.withLock { state -> (Result<Data, any Error>?, CheckedContinuation<Void, Never>?) in
          if !state.ready.isEmpty {
            let message = state.ready.removeFirst()
            defer { if state.ready.isEmpty { state.pump = nil } }
            return (.success(message), state.ready.isEmpty ? state.pump : nil)
          }
          if let ended = state.ended { return (.failure(ended), nil) }
          state.reader = continuation
          return (nil, nil)
        }
        pump?.resume()
        if let ready { continuation.resume(with: ready) }
      }
    } onCancel: {
      close()
    }
  }

  /// Lets the waiting read go with `Released`; what comes next waits for the next reader.
  func release() {
    let reader = state.withLock { state in
      defer { state.reader = nil }
      return state.reader
    }
    reader?.resume(throwing: Released())
  }

  /// Puts a message read but not handled back, for the next reader to get first.
  func putBack(_ message: Data) {
    let reader = state.withLock { state -> CheckedContinuation<Data, any Error>? in
      if let reader = state.reader {
        state.reader = nil
        return reader
      }
      state.ready.insert(message, at: 0)
      return nil
    }
    reader?.resume(returning: message)
  }

  private func startPump() {
    let start = state.withLock { state in
      defer { state.pumping = true }
      return !state.pumping
    }
    guard start else { return }
    Task { [inner] in
      while true {
        let result: Result<Data, any Error>
        do {
          result = .success(try await inner.receive())
        } catch {
          result = .failure(error)
        }
        let reader = state.withLock { state -> CheckedContinuation<Data, any Error>? in
          switch result {
          case .success(let message):
            if let reader = state.reader {
              state.reader = nil
              return reader
            }
            state.ready.append(message)
          case .failure(let error):
            state.ended = error
            defer { state.reader = nil }
            return state.reader
          }
          return nil
        }
        if let reader {
          reader.resume(with: result)
        } else if case .success = result {
          // Waits until a reader takes it, so the host's sending still waits on this side's reading.
          await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let taken = state.withLock { state in
              if state.ready.isEmpty { return true }
              state.pump = continuation
              return false
            }
            if taken { continuation.resume() }
          }
        }
        if case .failure = result { return }
      }
    }
  }
}

/// A relay connection kept beside the session's: the one a move left, until the host says it is
/// the session's standby, and the standby itself. It carries no session messages, only pings,
/// whose round trips it times, and it can take the session over at once.
final class AsideConnection: Sendable {
  enum Event: Sendable {
    /// A ping's round trip on this connection.
    case rtt(Duration)
    /// The host said this connection is its session's standby.
    case standingBy
    /// It ended, or went silent and was ended, before it took the session over.
    case ended
  }

  private struct State {
    var channel: NoiseChannel
    var reach: HostReach
    var standing = false
    var done = false
    var heardAt = ContinuousClock.now
    var pingedAt: ContinuousClock.Instant?
    /// One-shot short-timeout verification window after a network change; cleared on any reply.
    var quickQuiet: Duration?
    var quickAnswer: Duration?
    var keepaliveTask: Task<Void, Never>?
  }

  let transport: HandoffTransport
  private let normalQuiet: Duration
  private let normalAnswer: Duration
  private let state: Mutex<State>
  private let events: @Sendable (AsideConnection, Event) -> Void

  /// - Parameters:
  ///   - quiet: how long it hears nothing before it pings, and `answer` how long it then waits.
  init(
    transport: HandoffTransport, channel: NoiseChannel, reach: HostReach, quiet: Duration, answer: Duration,
    events: @escaping @Sendable (AsideConnection, Event) -> Void
  ) {
    self.transport = transport
    self.normalQuiet = quiet
    self.normalAnswer = answer
    self.state = Mutex(State(channel: channel, reach: reach))
    self.events = events
    Task { await read() }
    scheduleKeepAlive(at: ContinuousClock.now + quiet)
  }

  /// Current route metadata for this connection, updated under lock when region lists refresh.
  var reach: HostReach { state.withLock { $0.reach } }

  /// Updates the route metadata for this connection atomically under the state lock.
  func updateReach(_ next: HostReach) {
    state.withLock { $0.reach = next }
  }

  /// Open, and the host's standby for the session.
  var isStanding: Bool { state.withLock { $0.standing && !$0.done } }

  var isOpen: Bool { state.withLock { !$0.done } }

  /// 网络变化时以短计时（例如 2 秒发 ping，再 3 秒无回即放下）快速验证待命连接是否仍存活。
  func verify(quiet: Duration, answer: Duration) {
    let now = ContinuousClock.now
    enum Action { case none, pingAndWait(ContinuousClock.Instant), wait(ContinuousClock.Instant) }
    let action = state.withLock { state -> Action in
      guard !state.done else { return .none }
      state.quickQuiet = quiet
      state.quickAnswer = answer
      if let pinged = state.pingedAt, state.heardAt < pinged {
        return .wait(min(now + answer, pinged + answer))
      }
      if now - state.heardAt >= quiet {
        state.pingedAt = now
        return .pingAndWait(now + answer)
      }
      return .wait(state.heardAt + quiet)
    }
    switch action {
    case .none: return
    case .pingAndWait(let due):
      send(["type": "ping"])
      scheduleKeepAlive(at: due)
    case .wait(let due):
      scheduleKeepAlive(at: due)
    }
  }

  /// Takes the session over on this connection: the host answers with a welcome naming what it
  /// read, as for a resuming hello. The transport and the channel are the caller's from here on;
  /// nil when the connection ended already.
  func promote(received: Int) -> (HandoffTransport, NoiseChannel)? {
    let (channel, task) = state.withLock { state -> (NoiseChannel?, Task<Void, Never>?) in
      guard !state.done else { return (nil, nil) }
      state.done = true
      let task = state.keepaliveTask
      state.keepaliveTask = nil
      do {
        for frame in try state.channel.seal(.json(["type": "standby.promote", "received": .int(received)])) {
          try transport.send(frame)
        }
      } catch {
        return (nil, task)
      }
      return (state.channel, task)
    }
    task?.cancel()
    guard let channel else {
      transport.close()
      return nil
    }
    transport.release()
    return (transport, channel)
  }

  func close() {
    let (wasOpen, task) = state.withLock { state -> (Bool, Task<Void, Never>?) in
      defer { state.done = true }
      let task = state.keepaliveTask
      state.keepaliveTask = nil
      return (!state.done, task)
    }
    task?.cancel()
    if wasOpen { transport.close() }
  }

  private func read() async {
    while true {
      let frame: Data
      do {
        frame = try await transport.receive()
      } catch is HandoffTransport.Released {
        return
      } catch {
        return end()
      }
      // Opened only while this side still reads the connection; otherwise the next reader does.
      let opened = state.withLock { state -> Result<NoiseChannel.Message?, any Error>? in
        guard !state.done else { return nil }
        state.heardAt = .now
        // 收到主机回应即确认连接存活，退出切网一次性短计时验证窗口
        state.quickQuiet = nil
        state.quickAnswer = nil
        return Result { try state.channel.open(frame) }
      }
      guard let opened else { return transport.putBack(frame) }
      guard case .success(let message) = opened else {
        transport.close()
        return end()
      }
      guard case .json(let value)? = message else { continue }
      switch value["type"]?.stringValue {
      case "ping":
        send(["type": "pong"])
      case "pong":
        let pinged = state.withLock { state in
          defer { state.pingedAt = nil }
          return state.pingedAt
        }
        if let pinged { events(self, .rtt(.now - pinged)) }
      case "standby":
        let first = state.withLock { state in
          defer { state.standing = true }
          return !state.standing && !state.done
        }
        if first { events(self, .standingBy) }
      case "closing":
        transport.close()
        return end()
      default:
        // What the session sent before the host made this the standby went again on the session's.
        continue
      }
    }
  }

  /// 调度待命连接的保活检查任务，可在切网短计时验证时重调度并取消旧定时。
  private func scheduleKeepAlive(at initialDue: ContinuousClock.Instant) {
    let nextTask = Task { [weak self] in
      var due = initialDue
      while true {
        guard (try? await Task.sleep(until: due)) != nil, let self else { return }
        guard let next = self.checkKeepAlive(at: ContinuousClock.now) else { return }
        due = next
      }
    }
    let oldTask = state.withLock { state -> Task<Void, Never>? in
      guard !state.done else { return nextTask }
      let old = state.keepaliveTask
      state.keepaliveTask = nextTask
      return old
    }
    oldTask?.cancel()
  }

  /// 执行一次待命连接保活判断，返回下次检查时刻；返回 `nil` 表示已结束。
  private func checkKeepAlive(at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
    enum Step { case stop, silent, ping(Duration), wait(ContinuousClock.Instant) }
    let step = state.withLock { state -> Step in
      if state.done { return .stop }
      let quiet = state.quickQuiet ?? normalQuiet
      let answer = state.quickAnswer ?? normalAnswer
      if let pinged = state.pingedAt, state.heardAt < pinged {
        return now - pinged >= answer ? .silent : .wait(pinged + answer)
      }
      if now - state.heardAt < quiet { return .wait(state.heardAt + quiet) }
      state.pingedAt = now
      return .ping(answer)
    }
    switch step {
    case .stop: return nil
    case .silent:
      Logger.remote.info("The standby did not answer a ping; ending it")
      transport.close()
      end()
      return nil
    case .ping(let answer):
      send(["type": "ping"])
      return now + answer
    case .wait(let next):
      return next
    }
  }

  private func send(_ value: JSONValue) {
    let failed = state.withLock { state -> Bool in
      guard !state.done else { return false }
      do {
        for frame in try state.channel.seal(.json(value)) { try transport.send(frame) }
        return false
      } catch {
        return true
      }
    }
    if failed { transport.close() }
  }

  private func end() {
    let (wasOpen, task) = state.withLock { state -> (Bool, Task<Void, Never>?) in
      defer { state.done = true }
      let task = state.keepaliveTask
      state.keepaliveTask = nil
      return (!state.done, task)
    }
    task?.cancel()
    if wasOpen { events(self, .ended) }
  }
}
