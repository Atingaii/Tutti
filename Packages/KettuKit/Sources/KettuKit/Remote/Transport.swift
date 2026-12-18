import Foundation
import Network
import os

/// How a device's connection reaches the host, whatever carries it: direct TCP now, the relay
/// later. Each message is one Noise message, handshake or transport, whole and in order.
public protocol Transport: Sendable {
  /// Queues one message; messages leave in the order they are sent.
  func send(_ message: Data) throws
  /// The next message. It throws once the connection has ended; one caller at a time.
  func receive() async throws -> Data
  func close()
  /// Returns once the connection holds fewer than `limit` bytes it has not sent yet, or has ended,
  /// so a long stream waits between its messages and the others get through.
  func drained(below limit: Int) async
}

extension Transport {
  public func drained(below limit: Int) async {}
}

public enum TransportError: Error, Hashable, Sendable {
  case closed
  case tooLong
  case invalidAddress
}

/// A direct connection over TCP: each Noise message is a 2-byte big-endian length and the
/// message, as the hosts' direct listener frames them. No TLS: the channel inside is the
/// encryption.
public final class TCPTransport: Transport {
  private struct Unsent {
    var bytes = 0
    var closed = false
    var waiting: [(limit: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// The waits the bytes still unsent let go.
    mutating func released() -> [CheckedContinuation<Void, Never>] {
      let (bytes, closed) = (bytes, closed)
      let done = waiting.filter { closed || bytes < $0.limit }
      waiting.removeAll { closed || bytes < $0.limit }
      return done.map(\.continuation)
    }
  }

  private let connection: NWConnection
  private let queue = DispatchQueue(label: "sh.kettu.tcp-transport")
  private let unsent = OSAllocatedUnfairLock(initialState: Unsent())

  private init(_ connection: NWConnection) {
    self.connection = connection
  }

  /// Connects to `address`. It throws as soon as the connection fails or has to wait, as with
  /// no route to the host, since the other addresses are tried at the same time.
  public static func connect(to address: DirectAddress) async throws -> TCPTransport {
    guard let port = UInt16(exactly: address.port).flatMap(NWEndpoint.Port.init(rawValue:)), port != 0 else {
      throw TransportError.invalidAddress
    }
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    // Keepalive ends a connection whose host left the network without a word.
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 30
    let connection = NWConnection(
      host: NWEndpoint.Host(address.host), port: port, using: NWParameters(tls: nil, tcp: tcp))
    let transport = TCPTransport(connection)
    try await transport.start()
    return transport
  }

  private func start() async throws {
    try Task.checkCancellation()
    let connection = connection
    let waiting = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)
    let finish: @Sendable (Result<Void, any Error>) -> Void = { result in
      waiting.withLock { pending in
        let continuation = pending
        pending = nil
        return continuation
      }?.resume(with: result)
    }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        waiting.withLock { $0 = continuation }
        connection.stateUpdateHandler = { state in
          switch state {
          case .ready: finish(.success(()))
          case .waiting(let error), .failed(let error):
            finish(.failure(error))
            connection.cancel()
          case .cancelled: finish(.failure(TransportError.closed))
          default: break
          }
        }
        connection.start(queue: queue)
      }
    } onCancel: {
      connection.cancel()
    }
    if Task.isCancelled {
      connection.cancel()
      throw CancellationError()
    }
  }

  public func send(_ message: Data) throws {
    guard message.count <= maxNoiseMessage else { throw TransportError.tooLong }
    let header = Data([UInt8(message.count >> 8), UInt8(message.count & 0xff)])
    let connection = connection
    let unsent = unsent
    let count = header.count + message.count
    unsent.withLock { $0.bytes += count }
    connection.send(
      content: header + message,
      completion: .contentProcessed { error in
        if error != nil { connection.cancel() }
        let released = unsent.withLock { state in
          state.bytes -= count
          return state.released()
        }
        released.forEach { $0.resume() }
      })
  }

  public func drained(below limit: Int) async {
    let unsent = unsent
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = unsent.withLock { state in
        if state.closed || state.bytes < limit { return true }
        state.waiting.append((limit, continuation))
        return false
      }
      if now { continuation.resume() }
    }
  }

  public func receive() async throws -> Data {
    let header = try await read(2)
    let length = Int(header[header.startIndex]) << 8 | Int(header[header.startIndex + 1])
    return length == 0 ? Data() : try await read(length)
  }

  public func close() {
    connection.cancel()
    let released = unsent.withLock { state in
      state.closed = true
      return state.released()
    }
    released.forEach { $0.resume() }
  }

  /// Exactly `count` bytes, however the network splits them.
  private func read(_ count: Int) async throws -> Data {
    let connection = connection
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
          if let data, data.count == count {
            continuation.resume(returning: Data(data))
          } else {
            continuation.resume(throwing: error ?? TransportError.closed)
          }
        }
      }
    } onCancel: {
      connection.cancel()
    }
  }
}
