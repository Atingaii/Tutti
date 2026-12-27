import Foundation
import Synchronization

// Encrypted Data Lane stream multiplexer (`StreamMux`) matching Kettu's shared wire protocol:
// - Initiator allocates odd stream IDs (1, 3, 5...); responder allocates even IDs (2, 4, 6...).
// - Strict per-stream send-credit flow control so one slow stream never blocks sibling streams.
// - Batched receive-credit replenishment (`lane.credit`) at `creditThreshold` (default 25%).
// - TCP-style half-close (`stream.end`) and immediate bidirectional cancellation (`stream.cancel`).

/// Role of a `StreamMux` endpoint, determining stream ID parity.
public enum StreamMuxRole: Sendable, Hashable {
  /// Allocates odd stream IDs (1, 3, 5...) and accepts incoming even stream IDs.
  case initiator
  /// Allocates even stream IDs (2, 4, 6...) and accepts incoming odd stream IDs.
  case responder

  func isLocalStreamId(_ id: UInt32) -> Bool {
    switch self {
    case .initiator: DataLaneValidation.isInitiatorStreamId(id)
    case .responder: DataLaneValidation.isResponderStreamId(id)
    }
  }

  func isRemoteStreamId(_ id: UInt32) -> Bool {
    switch self {
    case .initiator: DataLaneValidation.isResponderStreamId(id)
    case .responder: DataLaneValidation.isInitiatorStreamId(id)
    }
  }
}

/// Underlying channel adapter for `StreamMux` (backed by encrypted `NoiseChannel` or in-memory test pipe).
public protocol StreamMuxTransport: Sendable {
  func sendJson(_ message: DataLaneControlMessage) throws
  func sendBytes(stream: UInt32, data: Data) throws
  /// Current unsent buffered bytes in the underlying transport (default `0`).
  func bufferedBytes() -> Int
  /// Waits until the underlying transport drains below `limit`.
  func drained(below limit: Int) async
}

extension StreamMuxTransport {
  public func bufferedBytes() -> Int { 0 }
  public func drained(below limit: Int) async {}
}

/// Ordered inbound events delivered by a `MuxStream`.
public enum MuxStreamEvent: Sendable {
  case data(Data)
  case end
  case closed(HostRequestError?)
}

/// Inbound `lane.open` request delivered to a `StreamMux`'s `onIncoming` handler.
public final class MuxIncomingRequest: Sendable {
  public let streamId: UInt32
  public let target: LaneTarget
  public let initWindow: Int
  public let meta: JSONObject?

  private let settled = Mutex(false)
  private let acceptHandler: @Sendable (_ initWindow: Int?) -> MuxStream
  private let rejectHandler: @Sendable (_ error: HostRequestError?) -> Void

  init(
    streamId: UInt32,
    target: LaneTarget,
    initWindow: Int,
    meta: JSONObject?,
    accept: @escaping @Sendable (_ initWindow: Int?) -> MuxStream,
    reject: @escaping @Sendable (_ error: HostRequestError?) -> Void
  ) {
    self.streamId = streamId
    self.target = target
    self.initWindow = initWindow
    self.meta = meta
    self.acceptHandler = accept
    self.rejectHandler = reject
  }

  /// Accepts the stream, registers it in `StreamMux`, replies `lane.ack { ok: true }`, and returns it.
  public func accept(initWindow: Int? = nil) -> MuxStream {
    let first = settled.withLock { flag -> Bool in
      guard !flag else { return false }
      flag = true
      return true
    }
    precondition(first, "MuxIncomingRequest already settled")
    return acceptHandler(initWindow)
  }

  /// Rejects the stream and replies `lane.ack { ok: false, error }`.
  public func reject(_ error: HostRequestError? = nil) {
    let first = settled.withLock { flag -> Bool in
      guard !flag else { return false }
      flag = true
      return true
    }
    guard first else { return }
    rejectHandler(error)
  }
}

/// A full-duplex, flow-controlled logical stream multiplexed over an encrypted Data Lane.
public final class MuxStream: Sendable {
  private struct CreditWaiter {
    let token: UInt64
    let continuation: CheckedContinuation<Void, any Error>
  }

  private struct WriteTurnWaiter {
    let token: UInt64
    let continuation: CheckedContinuation<Void, any Error>
  }

  private struct State {
    weak var mux: StreamMux?
    var sendCredit: Int
    var receiveWindow: Int
    var recvInFlight: Int = 0
    var unackedConsumed: Int = 0
    var localEnded = false
    var localEndSent = false
    var remoteEnded = false
    var closed = false
    var closeError: HostRequestError?
    var writing = false
    var nextWaiterToken: UInt64 = 1
    var writeQueue: [WriteTurnWaiter] = []
    var creditWaiters: [CreditWaiter] = []
  }

  public let id: UInt32
  public let target: LaneTarget
  public let meta: JSONObject?

  /// Ordered inbound stream of `.data`, `.end`, and `.closed` events.
  /// Buffers any frames arriving immediately after `lane.ack` before iteration starts.
  public let events: AsyncStream<MuxStreamEvent>

  private let continuation: AsyncStream<MuxStreamEvent>.Continuation
  private let creditThreshold: Double
  private let state: Mutex<State>

  init(
    id: UInt32,
    target: LaneTarget,
    meta: JSONObject?,
    sendCredit: Int,
    receiveWindow: Int,
    creditThreshold: Double,
    mux: StreamMux
  ) {
    self.id = id
    self.target = target
    self.meta = meta
    self.creditThreshold = creditThreshold
    self.state = Mutex(State(mux: mux, sendCredit: sendCredit, receiveWindow: receiveWindow))
    (self.events, self.continuation) = AsyncStream.makeStream(of: MuxStreamEvent.self)
  }

  private var muxRef: StreamMux? { state.withLock { $0.mux } }

  public var sendCredit: Int { state.withLock { $0.sendCredit } }
  public var receiveWindow: Int { state.withLock { $0.receiveWindow } }
  public var isLocalEnded: Bool { state.withLock { $0.localEnded } }
  public var isRemoteEnded: Bool { state.withLock { $0.remoteEnded } }
  public var isClosed: Bool { state.withLock { $0.closed } }

  /// Writes `data` in chunks bounded by frame limit and per-stream `sendCredit`.
  /// Waits for `lane.credit` when `sendCredit == 0` without blocking sibling streams.
  public func write(_ data: Data) async throws {
    guard !data.isEmpty else { return }
    try await acquireWriteTurn()
    defer { releaseWriteTurn() }

    guard let mux = muxRef else {
      throw HostRequestError(code: "unavailable", message: "Stream \(id) is closed")
    }

    var offset = 0
    while offset < data.count {
      try Task.checkCancellation()

      // Wait for transport send buffer to stay below high-water mark (O(1) fast-path when clear).
      await mux.transport.drained(below: DataLaneConstants.transportHighWater)
      try Task.checkCancellation()

      // Reserve send credit, waiting if currently exhausted.
      let reserved: Int = try await reserveSendCredit(
        maxDesired: min(DataLaneConstants.bytesPerFrame, data.count - offset))
      let slice = data.subdata(in: offset..<(offset + reserved))
      offset += reserved

      do {
        try mux.transport.sendBytes(stream: id, data: slice)
      } catch is CancellationError {
        finalize(HostRequestError(code: "unavailable", message: "Failed writing to stream \(id)"))
        throw CancellationError()
      } catch {
        let err = HostRequestError(code: "unavailable", message: "Failed writing to stream \(id)")
        finalize(err)
        throw err
      }
    }
  }

  /// Sends `stream.end` (half-close local send direction).
  public func end() async throws {
    try await acquireWriteTurn()
    defer { releaseWriteTurn() }

    let shouldSend = state.withLock { state -> Bool in
      guard !state.closed, !state.localEnded else { return false }
      state.localEnded = true
      return true
    }
    guard shouldSend else { return }
    guard let mux = muxRef else {
      let err = HostRequestError(code: "unavailable", message: "Stream \(id) is closed")
      finalize(err)
      throw err
    }
    do {
      try mux.transport.sendJson(.end(stream: id))
    } catch is CancellationError {
      finalize(HostRequestError(code: "unavailable", message: "Failed ending stream \(id)"))
      throw CancellationError()
    } catch {
      let err = HostRequestError(code: "unavailable", message: "Failed ending stream \(id)")
      finalize(err)
      throw err
    }
    let shouldFinalize = state.withLock { state -> Bool in
      state.localEndSent = true
      return !state.closed && state.remoteEnded
    }
    if shouldFinalize {
      finalize(nil)
    }
  }

  /// Immediately cancels the stream bidirectionally and notifies the peer with `stream.cancel`.
  public func cancel(_ error: HostRequestError? = nil) {
    let didFinalize = finalize(error)
    guard didFinalize else { return }
    try? muxRef?.transport.sendJson(.cancel(stream: id, error: error))
  }

  /// Reports `bytes` consumed by the local reader; automatically batches `lane.credit` once
  /// consumed bytes reach `creditThreshold` (default 25%) of `receiveWindow`.
  public func consume(_ bytes: Int) {
    guard bytes > 0 else { return }
    let grant = state.withLock { state -> Int? in
      guard !state.closed, !state.remoteEnded else { return nil }
      let remainingUnclaimed = max(0, state.recvInFlight - state.unackedConsumed)
      let accepted = min(bytes, remainingUnclaimed)
      guard accepted > 0 else { return nil }
      state.unackedConsumed += accepted
      let threshold = max(1, Int(Double(state.receiveWindow) * creditThreshold))
      guard state.unackedConsumed >= threshold else { return nil }
      let addBytes = state.unackedConsumed
      state.unackedConsumed = 0
      state.recvInFlight = max(0, state.recvInFlight - addBytes)
      return addBytes
    }
    if let grant, grant > 0 {
      sendCreditUpdate(grant)
    }
  }

  /// Explicitly grants `bytes` of receive credit immediately (reclaiming in-flight bytes and
  /// expanding `receiveWindow` up to `maxStreamWindowBytes` if needed).
  public func grantCredit(_ bytes: Int) {
    guard bytes > 0 else { return }
    let grant = state.withLock { state -> Int? in
      guard !state.closed, !state.remoteEnded else { return nil }
      let reclaimed = min(bytes, state.recvInFlight)
      let extra = bytes - reclaimed
      let allowedExtra = min(extra, max(0, DataLaneConstants.maxStreamWindowBytes - state.receiveWindow))
      let total = reclaimed + allowedExtra
      guard total > 0 else { return nil }
      state.recvInFlight -= reclaimed
      state.unackedConsumed = max(0, state.unackedConsumed - reclaimed)
      state.receiveWindow += allowedExtra
      return total
    }
    if let grant, grant > 0 {
      sendCreditUpdate(grant)
    }
  }

  // MARK: - Internal delivery hooks called by StreamMux

  func applyRemoteCredit(_ addBytes: Int) {
    enum Action {
      case wake([CreditWaiter])
      case overflow
      case ignore
    }
    let action = state.withLock { state -> Action in
      guard !state.closed else { return .ignore }
      if state.sendCredit + addBytes > DataLaneConstants.maxStreamWindowBytes {
        return .overflow
      }
      state.sendCredit += addBytes
      let waiters = state.creditWaiters
      state.creditWaiters.removeAll()
      return .wake(waiters)
    }
    switch action {
    case .wake(let waiters):
      for waiter in waiters { waiter.continuation.resume() }
    case .overflow:
      cancel(
        HostRequestError(
          code: "invalid_params",
          message: "Peer granted credit exceeding maximum window on stream \(id)"
        ))
    case .ignore:
      break
    }
  }

  func deliverBytes(_ data: Data) {
    enum Action {
      case deliver
      case error(String)
      case ignore
    }
    let action = state.withLock { state -> Action in
      guard !state.closed else { return .ignore }
      if state.remoteEnded {
        return .error("Received bytes after stream.end on stream \(id)")
      }
      if state.recvInFlight + data.count > state.receiveWindow {
        return .error("Peer exceeded receive window on stream \(id)")
      }
      state.recvInFlight += data.count
      return .deliver
    }
    switch action {
    case .deliver:
      continuation.yield(.data(data))
    case .error(let msg):
      cancel(HostRequestError(code: "invalid_params", message: msg))
    case .ignore:
      break
    }
  }

  func deliverRemoteEnd() {
    let (shouldEmitEnd, shouldFinalize) = state.withLock { state -> (Bool, Bool) in
      guard !state.closed, !state.remoteEnded else { return (false, false) }
      state.remoteEnded = true
      return (true, state.localEndSent)
    }
    guard shouldEmitEnd else { return }
    continuation.yield(.end)
    if shouldFinalize {
      finalize(nil)
    }
  }

  @discardableResult
  func finalize(_ error: HostRequestError?) -> Bool {
    let teardown = state.withLock {
      state -> (writeWaiters: [WriteTurnWaiter], creditWaiters: [CreditWaiter], closeError: HostRequestError)? in
      guard !state.closed else { return nil }
      state.closed = true
      state.closeError = error
      let err = error ?? HostRequestError(code: "unavailable", message: "Stream \(id) is closed")
      let ww = state.writeQueue
      state.writeQueue.removeAll()
      let cw = state.creditWaiters
      state.creditWaiters.removeAll()
      return (ww, cw, err)
    }
    guard let teardown else { return false }
    for waiter in teardown.writeWaiters {
      waiter.continuation.resume(throwing: teardown.closeError)
    }
    for waiter in teardown.creditWaiters {
      waiter.continuation.resume(throwing: teardown.closeError)
    }
    continuation.yield(.closed(error))
    continuation.finish()
    muxRef?.removeStream(id: id)
    return true
  }

  // MARK: - Helpers

  private func sendCreditUpdate(_ addBytes: Int) {
    var remaining = addBytes
    while remaining > 0 {
      let chunk = min(remaining, DataLaneConstants.maxStreamWindowBytes)
      remaining -= chunk
      try? muxRef?.transport.sendJson(.credit(stream: id, addBytes: chunk))
    }
  }

  private func acquireWriteTurn() async throws {
    enum Immediate {
      case acquired
      case failed(HostRequestError)
      case wait
    }
    let check = state.withLock { state -> Immediate in
      if state.closed {
        return .failed(state.closeError ?? HostRequestError(code: "unavailable", message: "Stream \(id) is closed"))
      }
      if state.localEnded {
        return .failed(HostRequestError(code: "invalid_params", message: "Stream \(id) is already ended"))
      }
      if !state.writing {
        state.writing = true
        return .acquired
      }
      return .wait
    }
    switch check {
    case .acquired:
      return
    case .failed(let err):
      throw err
    case .wait:
      break
    }

    let tokenBox = Mutex<UInt64?>(nil)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let immediate = state.withLock { state -> Result<Void, any Error>? in
          if state.closed {
            return .failure(
              state.closeError ?? HostRequestError(code: "unavailable", message: "Stream \(id) is closed"))
          }
          if state.localEnded {
            return .failure(HostRequestError(code: "invalid_params", message: "Stream \(id) is already ended"))
          }
          if !state.writing {
            state.writing = true
            return .success(())
          }
          let token = state.nextWaiterToken
          state.nextWaiterToken += 1
          tokenBox.withLock { $0 = token }
          state.writeQueue.append(WriteTurnWaiter(token: token, continuation: continuation))
          return nil
        }
        if let immediate { continuation.resume(with: immediate) }
      }
    } onCancel: {
      guard let token = tokenBox.withLock({ $0 }) else { return }
      let cancelled = state.withLock { state -> CheckedContinuation<Void, any Error>? in
        guard let idx = state.writeQueue.firstIndex(where: { $0.token == token }) else { return nil }
        return state.writeQueue.remove(at: idx).continuation
      }
      cancelled?.resume(throwing: CancellationError())
    }
  }

  private func releaseWriteTurn() {
    let next = state.withLock { state -> CheckedContinuation<Void, any Error>? in
      guard !state.writeQueue.isEmpty else {
        state.writing = false
        return nil
      }
      return state.writeQueue.removeFirst().continuation
    }
    next?.resume()
  }

  private func reserveSendCredit(maxDesired: Int) async throws -> Int {
    while true {
      try Task.checkCancellation()
      enum Step {
        case reserved(Int)
        case failed(HostRequestError)
        case wait
      }
      let step = state.withLock { state -> Step in
        if state.closed {
          return .failed(state.closeError ?? HostRequestError(code: "unavailable", message: "Stream \(id) is closed"))
        }
        if state.sendCredit > 0 {
          let take = min(maxDesired, state.sendCredit)
          state.sendCredit -= take
          return .reserved(take)
        }
        return .wait
      }
      switch step {
      case .reserved(let count):
        return count
      case .failed(let error):
        throw error
      case .wait:
        let tokenBox = Mutex<UInt64?>(nil)
        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            let immediate = state.withLock { state -> Result<Void, any Error>? in
              if state.closed {
                return .failure(
                  state.closeError ?? HostRequestError(code: "unavailable", message: "Stream \(id) is closed"))
              }
              if state.sendCredit > 0 { return .success(()) }
              let token = state.nextWaiterToken
              state.nextWaiterToken += 1
              tokenBox.withLock { $0 = token }
              state.creditWaiters.append(CreditWaiter(token: token, continuation: continuation))
              return nil
            }
            if let immediate { continuation.resume(with: immediate) }
          }
        } onCancel: {
          guard let token = tokenBox.withLock({ $0 }) else { return }
          let cancelled = state.withLock { state -> CheckedContinuation<Void, any Error>? in
            guard let idx = state.creditWaiters.firstIndex(where: { $0.token == token }) else { return nil }
            return state.creditWaiters.remove(at: idx).continuation
          }
          cancelled?.resume(throwing: CancellationError())
        }
      }
    }
  }
}

/// Multiplexes full-duplex logical streams over a single encrypted Data Lane transport.
public final class StreamMux: Sendable {
  private struct PendingOpen {
    let id: UInt32
    let target: LaneTarget
    let meta: JSONObject?
    let receiveWindow: Int
    let continuation: CheckedContinuation<MuxStream, any Error>
    let timer: Task<Void, Never>
  }

  private struct State {
    var nextLocalId: UInt32
    var streams: [UInt32: MuxStream] = [:]
    var pendingOpens: [UInt32: PendingOpen] = [:]
    var closed = false
    var closeError: HostRequestError?
    var notifyingActiveCount = false
    var activeCountDirty = false
  }

  public let role: StreamMuxRole
  let transport: any StreamMuxTransport
  private let defaultWindowBytes: Int
  private let creditThreshold: Double
  private let onIncoming: (@Sendable (MuxIncomingRequest) -> Void)?
  private let onActiveCountChange: (@Sendable (Int) -> Void)?
  private let state: Mutex<State>

  public init(
    role: StreamMuxRole,
    transport: any StreamMuxTransport,
    defaultWindowBytes: Int = DataLaneConstants.defaultStreamWindowBytes,
    creditThreshold: Double = DataLaneConstants.creditThreshold,
    onIncoming: (@Sendable (MuxIncomingRequest) -> Void)? = nil,
    onActiveCountChange: (@Sendable (Int) -> Void)? = nil
  ) {
    self.role = role
    self.transport = transport
    self.defaultWindowBytes = min(max(1, defaultWindowBytes), DataLaneConstants.maxStreamWindowBytes)
    self.creditThreshold = max(0.05, min(creditThreshold, 0.95))
    self.onIncoming = onIncoming
    self.onActiveCountChange = onActiveCountChange
    self.state = Mutex(State(nextLocalId: role == .initiator ? 1 : 2))
  }

  /// Total active + opening streams on this multiplexer.
  public var activeCount: Int {
    state.withLock { $0.streams.count + $0.pendingOpens.count }
  }

  public var isClosed: Bool {
    state.withLock { $0.closed }
  }

  /// Opens a new logical stream targeting `target` and waits for `lane.ack`.
  public func openStream(
    target: LaneTarget,
    initWindow: Int? = nil,
    meta: JSONObject? = nil,
    timeout: Duration = DataLaneConstants.defaultOpenTimeout
  ) async throws -> MuxStream {
    try Task.checkCancellation()
    let window = initWindow ?? defaultWindowBytes
    guard DataLaneValidation.isValidWindow(window) else {
      throw HostRequestError(code: "invalid_params", message: "Invalid initWindow: \(window)")
    }
    guard DataLaneValidation.isValidMeta(meta) else {
      throw HostRequestError(
        code: "invalid_params", message: "lane.open meta exceeds \(DataLaneConstants.maxMetaBytes) bytes")
    }

    let openBox = Mutex<(id: UInt32?, cancelled: Bool, sendError: HostRequestError?)>((nil, false, nil))

    let stream: MuxStream = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MuxStream, any Error>) in
        if openBox.withLock({ $0.cancelled }) {
          continuation.resume(throwing: CancellationError())
          return
        }
        let allocated: Result<UInt32, HostRequestError> = state.withLock { state in
          if state.closed {
            return .failure(
              state.closeError ?? HostRequestError(code: "unavailable", message: "Data lane is closed"))
          }
          if state.streams.count + state.pendingOpens.count >= DataLaneConstants.maxStreams {
            return .failure(
              HostRequestError(code: "busy", message: "Maximum concurrent data lane streams reached"))
          }
          let id = state.nextLocalId
          guard id >= 1, id <= UInt32.max - 2 else {
            return .failure(HostRequestError(code: "unavailable", message: "Stream ID space exhausted"))
          }
          state.nextLocalId = id + 2

          let timer = Task { [weak self] in
            guard (try? await Task.sleep(for: timeout)) != nil else { return }
            self?.timeoutPendingOpen(id: id)
          }
          state.pendingOpens[id] = PendingOpen(
            id: id,
            target: target,
            meta: meta,
            receiveWindow: window,
            continuation: continuation,
            timer: timer
          )
          return .success(id)
        }

        switch allocated {
        case .failure(let error):
          continuation.resume(throwing: error)

        case .success(let id):
          let cancelledBeforeSend = openBox.withLock { box -> Bool in
            box.id = id
            return box.cancelled
          }
          if cancelledBeforeSend {
            cancelPendingOpen(id: id, sendCancel: false)
            return
          }
          notifyActiveCount()
          do {
            try transport.sendJson(.open(stream: id, target: target, initWindow: window, meta: meta))
          } catch is CancellationError {
            cancelPendingOpen(id: id, sendCancel: false)
          } catch {
            let err = HostRequestError(code: "unavailable", message: "Failed sending lane.open")
            if !failPendingOpen(id: id, error: err, sendCancel: false) {
              openBox.withLock { $0.sendError = err }
              if let opened = state.withLock({ $0.streams[id] }) {
                opened.cancel(err)
              }
            }
          }
        }
      }
    } onCancel: {
      let id = openBox.withLock { box -> UInt32? in
        box.cancelled = true
        return box.id
      }
      if let id {
        self.cancelPendingOpen(id: id)
      }
    }

    if let sendError = openBox.withLock({ $0.sendError }) {
      stream.cancel(sendError)
      throw sendError
    }
    if Task.isCancelled {
      stream.cancel()
      throw CancellationError()
    }
    return stream
  }

  /// Processes one decoded JSON control message arriving from the underlying encrypted channel.
  public func handleJson(_ value: JSONValue) {
    guard !isClosed else { return }
    guard let message = DataLaneControlMessage(json: value) else {
      // Reply `lane.ack { ok: false, error: unsupported }` if peer sent an unsupported `lane.open`.
      if let badId = DataLaneControlMessage.invalidLaneOpenStreamId(value), role.isRemoteStreamId(badId) {
        try? transport.sendJson(
          .ackReject(
            stream: badId,
            error: HostRequestError(code: "unsupported", message: "Unsupported lane.open target or parameters")
          ))
      }
      return
    }

    switch message {
    case .open(let streamId, let target, let peerWindow, let meta):
      handleIncomingOpen(streamId: streamId, target: target, peerWindow: peerWindow, meta: meta)

    case .ackOk(let streamId, let peerWindow):
      handleAckOk(streamId: streamId, peerWindow: peerWindow)

    case .ackReject(let streamId, let error):
      handleAckReject(streamId: streamId, error: error)

    case .credit(let streamId, let addBytes):
      if let stream = state.withLock({ $0.streams[streamId] }) {
        stream.applyRemoteCredit(addBytes)
      }

    case .end(let streamId):
      if let stream = state.withLock({ $0.streams[streamId] }) {
        stream.deliverRemoteEnd()
      }

    case .cancel(let streamId, let error):
      let (pending, stream) = state.withLock { state -> (PendingOpen?, MuxStream?) in
        (state.pendingOpens.removeValue(forKey: streamId), state.streams[streamId])
      }
      if let pending {
        pending.timer.cancel()
        notifyActiveCount()
        pending.continuation.resume(
          throwing: error ?? HostRequestError(code: "unavailable", message: "Stream \(streamId) cancelled by peer"))
        return
      }
      stream?.finalize(error)
    }
  }

  /// Processes one binary `bytes` frame arriving from the underlying encrypted channel.
  public func handleBytes(stream streamId: UInt32, data: Data) {
    guard let stream = state.withLock({ $0.streams[streamId] }) else { return }
    stream.deliverBytes(data)
  }

  /// Closes the multiplexer and tears down all active and opening streams.
  public func close(_ error: HostRequestError? = nil) {
    let teardown = state.withLock {
      state -> (streams: [MuxStream], pending: [PendingOpen], err: HostRequestError)? in
      guard !state.closed else { return nil }
      state.closed = true
      state.closeError = error
      let err = error ?? HostRequestError(code: "unavailable", message: "Data lane closed")
      let s = Array(state.streams.values)
      let p = Array(state.pendingOpens.values)
      state.streams.removeAll()
      state.pendingOpens.removeAll()
      return (s, p, err)
    }
    guard let teardown else { return }
    for open in teardown.pending {
      open.timer.cancel()
      open.continuation.resume(throwing: teardown.err)
    }
    for stream in teardown.streams {
      stream.finalize(error)
    }
    if !teardown.streams.isEmpty || !teardown.pending.isEmpty {
      notifyActiveCount()
    }
  }

  // MARK: - Internal helpers

  func removeStream(id: UInt32) {
    let removed = state.withLock { $0.streams.removeValue(forKey: id) != nil }
    if removed {
      notifyActiveCount()
    }
  }

  private func handleIncomingOpen(streamId: UInt32, target: LaneTarget, peerWindow: Int, meta: JSONObject?) {
    guard role.isRemoteStreamId(streamId) else {
      try? transport.sendJson(
        .ackReject(
          stream: streamId,
          error: HostRequestError(code: "invalid_params", message: "Invalid stream ID parity for peer")
        ))
      return
    }
    let conflictOrFull = state.withLock { state -> HostRequestError? in
      if state.closed { return HostRequestError(code: "unavailable", message: "Data lane closed") }
      if state.streams[streamId] != nil || state.pendingOpens[streamId] != nil {
        return HostRequestError(code: "conflict", message: "Stream \(streamId) already exists")
      }
      if state.streams.count + state.pendingOpens.count >= DataLaneConstants.maxStreams {
        return HostRequestError(code: "busy", message: "Too many concurrent streams")
      }
      return nil
    }
    if let error = conflictOrFull {
      try? transport.sendJson(.ackReject(stream: streamId, error: error))
      return
    }
    guard let onIncoming else {
      try? transport.sendJson(
        .ackReject(
          stream: streamId,
          error: HostRequestError(code: "unsupported", message: "Incoming data lane streams are not accepted")
        ))
      return
    }

    let request = MuxIncomingRequest(
      streamId: streamId,
      target: target,
      initWindow: peerWindow,
      meta: meta,
      accept: { [weak self] localWindow in
        guard let self else {
          preconditionFailure("StreamMux deallocated before MuxIncomingRequest.accept")
        }
        let recvWindow = min(
          max(1, localWindow ?? self.defaultWindowBytes),
          DataLaneConstants.maxStreamWindowBytes
        )
        let stream = MuxStream(
          id: streamId,
          target: target,
          meta: meta,
          sendCredit: peerWindow,
          receiveWindow: recvWindow,
          creditThreshold: self.creditThreshold,
          mux: self
        )
        let accepted = self.state.withLock { state -> Bool in
          guard !state.closed else { return false }
          state.streams[streamId] = stream
          return true
        }
        guard accepted else {
          stream.finalize(HostRequestError(code: "unavailable", message: "Data lane closed"))
          return stream
        }
        do {
          try self.transport.sendJson(.ackOk(stream: streamId, initWindow: recvWindow))
          self.notifyActiveCount()
        } catch {
          stream.finalize(
            HostRequestError(code: "unavailable", message: "Failed sending lane.ack for stream \(streamId)"))
        }
        return stream
      },
      reject: { [weak self] error in
        try? self?.transport.sendJson(.ackReject(stream: streamId, error: error))
      }
    )
    onIncoming(request)
  }

  private func handleAckOk(streamId: UInt32, peerWindow: Int) {
    let (resolved, sendStaleCancel) = state.withLock { state -> ((PendingOpen, MuxStream)?, Bool) in
      guard !state.closed else { return (nil, false) }
      guard let pending = state.pendingOpens.removeValue(forKey: streamId) else {
        return (nil, role.isLocalStreamId(streamId) && state.streams[streamId] == nil)
      }
      let stream = MuxStream(
        id: streamId,
        target: pending.target,
        meta: pending.meta,
        sendCredit: peerWindow,
        receiveWindow: pending.receiveWindow,
        creditThreshold: creditThreshold,
        mux: self
      )
      state.streams[streamId] = stream
      return ((pending, stream), false)
    }
    guard let (pending, stream) = resolved else {
      if sendStaleCancel {
        try? transport.sendJson(.cancel(stream: streamId, error: nil))
      }
      return
    }
    pending.timer.cancel()
    pending.continuation.resume(returning: stream)
  }

  private func handleAckReject(streamId: UInt32, error: HostRequestError?) {
    guard let pending = removePendingOpen(id: streamId) else { return }
    pending.timer.cancel()
    notifyActiveCount()
    pending.continuation.resume(
      throwing: error ?? HostRequestError(code: "unavailable", message: "Stream \(streamId) rejected by host"))
  }

  private func timeoutPendingOpen(id: UInt32) {
    _ = failPendingOpen(
      id: id,
      error: HostRequestError(code: "timeout", message: "Timed out waiting for lane.ack on stream \(id)"),
      sendCancel: true
    )
  }

  private func cancelPendingOpen(id: UInt32, sendCancel: Bool = true) {
    let (pending, opened) = state.withLock { state -> (PendingOpen?, MuxStream?) in
      (state.pendingOpens.removeValue(forKey: id), state.streams[id])
    }
    if let pending {
      pending.timer.cancel()
      notifyActiveCount()
      if sendCancel {
        try? transport.sendJson(.cancel(stream: id, error: nil))
      }
      pending.continuation.resume(throwing: CancellationError())
    } else {
      opened?.cancel()
    }
  }

  @discardableResult
  private func failPendingOpen(id: UInt32, error: HostRequestError, sendCancel: Bool) -> Bool {
    guard let pending = removePendingOpen(id: id) else { return false }
    pending.timer.cancel()
    notifyActiveCount()
    if sendCancel {
      try? transport.sendJson(.cancel(stream: id, error: error))
    }
    pending.continuation.resume(throwing: error)
    return true
  }

  private func removePendingOpen(id: UInt32) -> PendingOpen? {
    state.withLock { $0.pendingOpens.removeValue(forKey: id) }
  }

  /// Serializes `onActiveCountChange` outside `state`'s lock while draining the live count.
  /// Any change signaled while a callback is in flight sets `activeCountDirty` so the loop
  /// delivers another notification with the live count even if the count returned to its
  /// previous value (e.g. `0 -> 1 -> 0` while a listener already observed `1`).
  private func notifyActiveCount() {
    guard let listener = onActiveCountChange else { return }
    let initial: Int? = state.withLock { state in
      if state.notifyingActiveCount {
        state.activeCountDirty = true
        return nil
      }
      state.notifyingActiveCount = true
      state.activeCountDirty = false
      return state.streams.count + state.pendingOpens.count
    }
    guard var nextCount = initial else { return }
    while true {
      listener(nextCount)
      let more: Int? = state.withLock { state in
        if state.activeCountDirty {
          state.activeCountDirty = false
          return state.streams.count + state.pendingOpens.count
        }
        state.notifyingActiveCount = false
        return nil
      }
      guard let more else { return }
      nextCount = more
    }
  }
}
