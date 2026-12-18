import Foundation
import Synchronization

@testable import KettuKit

/// Both ends of an in-process connection, as the in-process host and the channel use it.
final class MemoryTransport: Transport {
  private struct State {
    var messages: [Data] = []
    var waiting: CheckedContinuation<Data, any Error>?
    var closed = false
  }

  private let state = Mutex(State())
  private let peer = Mutex<MemoryTransport?>(nil)
  /// While paused, a stream waiting for the transport to drain waits until `resume()`.
  private let draining = Mutex<(paused: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

  func pause() { draining.withLock { $0.paused = true } }

  func resume() {
    let waiting = draining.withLock { state in
      state.paused = false
      defer { state.waiting = [] }
      return state.waiting
    }
    waiting.forEach { $0.resume() }
  }

  func drained(below limit: Int) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let waits = draining.withLock { state in
        guard state.paused else { return false }
        state.waiting.append(continuation)
        return true
      }
      if !waits { continuation.resume() }
    }
  }

  static func pair() -> (MemoryTransport, MemoryTransport) {
    let (a, b) = (MemoryTransport(), MemoryTransport())
    a.peer.withLock { $0 = b }
    b.peer.withLock { $0 = a }
    return (a, b)
  }

  var isClosed: Bool { state.withLock { $0.closed } }

  func send(_ message: Data) throws {
    guard !isClosed else { throw TransportError.closed }
    peer.withLock { $0 }?.deliver(message)
  }

  func receive() async throws -> Data {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let ready: Result<Data, any Error>? = state.withLock { state in
          if !state.messages.isEmpty { return .success(state.messages.removeFirst()) }
          if state.closed { return .failure(TransportError.closed) }
          state.waiting = continuation
          return nil
        }
        if let ready { continuation.resume(with: ready) }
      }
    } onCancel: {
      close()
    }
  }

  func close() {
    end()
    peer.withLock { $0 }?.end()
    resume()
  }

  private func deliver(_ message: Data) {
    let waiting = state.withLock { state -> CheckedContinuation<Data, any Error>? in
      guard !state.closed else { return nil }
      if let waiting = state.waiting {
        state.waiting = nil
        return waiting
      }
      state.messages.append(message)
      return nil
    }
    waiting?.resume(returning: message)
  }

  /// What arrived before the end can still be read.
  private func end() {
    let waiting = state.withLock { state -> CheckedContinuation<Data, any Error>? in
      state.closed = true
      defer { state.waiting = nil }
      return state.waiting
    }
    waiting?.resume(throwing: TransportError.closed)
  }
}
