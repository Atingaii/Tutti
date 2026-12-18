import Foundation
import os

extension AsyncStream where Element: Sendable {
  /// The stream's elements in order, each step handing over everything that arrived since the
  /// step before. A consumer on the main actor that falls behind, as after the app was suspended,
  /// takes the backlog in one step, so its screens update once for it instead of once per element.
  /// The stream is read off the consumer's actor; cancelling the consumer ends the reading.
  public func batched() -> AsyncStream<[Element]> {
    let buffer = StreamBuffer<Element>()
    let reader = Task {
      for await element in self { buffer.append(element) }
      buffer.finish()
    }
    return AsyncStream<[Element]>(unfolding: { await buffer.next() }, onCancel: { reader.cancel() })
  }
}

/// What a stream delivered that its consumer has not taken yet.
final class StreamBuffer<Element: Sendable>: Sendable {
  private struct State {
    var pending: [Element] = []
    var finished = false
    /// The consumer's step, waiting while nothing is pending.
    var waiter: CheckedContinuation<[Element]?, Never>?
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  func append(_ element: Element) {
    let waiter = state.withLock { state -> CheckedContinuation<[Element]?, Never>? in
      guard let waiter = state.waiter else {
        state.pending.append(element)
        return nil
      }
      state.waiter = nil
      return waiter
    }
    waiter?.resume(returning: [element])
  }

  /// No more elements come; the consumer takes the pending ones, then hears the end.
  func finish() {
    let waiter = state.withLock { state -> CheckedContinuation<[Element]?, Never>? in
      state.finished = true
      defer { state.waiter = nil }
      return state.waiter
    }
    waiter?.resume(returning: nil)
  }

  /// Every pending element, waiting for the next one when there is none; nil once finished.
  func next() async -> [Element]? {
    await withCheckedContinuation { (continuation: CheckedContinuation<[Element]?, Never>) in
      let ready = state.withLock { state -> [Element]?? in
        if !state.pending.isEmpty {
          defer { state.pending = [] }
          return .some(state.pending)
        }
        if state.finished { return .some(nil) }
        state.waiter = continuation
        return .none
      }
      if let ready { continuation.resume(returning: ready) }
    }
  }

  /// A step is waiting for the next element.
  var isWaiting: Bool { state.withLock { $0.waiter != nil } }
}
