import Foundation
import Network
import os

/// 中继 WebSocket 上传递的消息帧。
public enum RelaySocketMessage: Hashable, Sendable {
  case text(String)
  case data(Data)
}

/// WebSocket 在建立后或建连过程中关闭；`code` 为对端给出的关闭码（若有）。
public struct RelaySocketClosed: Error, Hashable, Sendable {
  public var code: Int?

  public init(code: Int?) {
    self.code = code
  }
}

/// 设备侧连接中继所使用的 WebSocket 抽象协议。
public protocol RelaySocket: AnyObject, Sendable {
  /// 等待连接建立完成；建连失败时抛出异常。
  func open() async throws
  /// 入队发送消息，保证按调用顺序发出。
  func send(_ message: RelaySocketMessage)
  /// 读取下一条消息；连接关闭后抛出 `RelaySocketClosed`。同一时间只允许一个调用方。
  func receive() async throws -> RelaySocketMessage
  /// 等待待发缓冲区低于 `limit` 字节或连接已关闭。
  func drained(below limit: Int) async
  /// 以正常关闭码 1000 关闭连接。
  func close()
}

/// 基于 `URLSessionWebSocketTask`（普通域名节点）或 `NWRelaySocket`（带 SPKI 指纹的裸 IP 节点）的中继 WebSocket 实现。
///
/// 当提供 `pin` 时自动委托给 `NWRelaySocket`（`Network.framework`），以绕过 iOS CFNetwork ATS
/// 对公网 IP 自签证书的默认拦截，同时保留原有公开构造器签名不变。
public final class URLSessionRelaySocket: RelaySocket {
  private enum Backend: Sendable {
    case urlSession(events: SocketEvents, session: URLSession, task: URLSessionWebSocketTask)
    case network(NWRelaySocket)
  }

  private let backend: Backend

  public init(url: URL, pin: String? = nil) {
    if let pin {
      backend = .network(NWRelaySocket(url: url, pin: pin))
      return
    }
    let events = SocketEvents()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.waitsForConnectivity = false
    // 每个连接独立持有一个 URLSession，关闭时由 delegate 释放。
    let session = URLSession(
      configuration: configuration, delegate: SocketDelegate(events), delegateQueue: nil)
    let task = session.webSocketTask(with: url)
    // 中继单条消息上限为 64 KiB，额外预留协议帧开销。
    task.maximumMessageSize = Relay.maxMessage + 1024
    backend = .urlSession(events: events, session: session, task: task)
  }

  public func open() async throws {
    switch backend {
    case .network(let socket):
      try await socket.open()
    case .urlSession(let events, _, let task):
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
          if events.waitForOpen(continuation) { task.resume() }
        }
      } onCancel: {
        self.close()
      }
    }
  }

  public func send(_ message: RelaySocketMessage) {
    switch backend {
    case .network(let socket):
      socket.send(message)
    case .urlSession(let events, _, let task):
      let (count, outgoing): (Int, URLSessionWebSocketTask.Message) =
        switch message {
        case .text(let text): (text.utf8.count, .string(text))
        case .data(let data): (data.count, .data(data))
        }
      events.queued(count)
      task.send(outgoing) { [self] error in
        if error != nil { close() }
        events.sent(count)
      }
    }
  }

  public func receive() async throws -> RelaySocketMessage {
    switch backend {
    case .network(let socket):
      return try await socket.receive()
    case .urlSession(let events, _, let task):
      let message: URLSessionWebSocketTask.Message
      do {
        message = try await withTaskCancellationHandler {
          try await task.receive()
        } onCancel: {
          self.close()
        }
      } catch {
        // 读取失败前后由 delegate 捕获真实关闭码。
        throw RelaySocketClosed(code: await events.endCode())
      }
      switch message {
      case .string(let text): return .text(text)
      case .data(let data): return .data(data)
      @unknown default:
        close()
        throw RelaySocketClosed(code: nil)
      }
    }
  }

  public func drained(below limit: Int) async {
    switch backend {
    case .network(let socket):
      await socket.drained(below: limit)
    case .urlSession(let events, _, _):
      await events.drained(below: limit)
    }
  }

  public func close() {
    switch backend {
    case .network(let socket):
      socket.close()
    case .urlSession(let events, let session, let task):
      task.cancel(with: .normalClosure, reason: nil)
      events.ended(code: nil)
      session.finishTasksAndInvalidate()
    }
  }
}

/// 基于 `Network.framework`（`NWConnection` + `NWProtocolTLS` + `NWProtocolWebSocket`）的带证书指纹中继 WebSocket。
///
/// 通过 `sec_protocol_options_set_verify_block` 直接校验证书 SPKI 指纹，避免 iOS ATS 对公网 IP 自签证书的拦截。
public final class NWRelaySocket: RelaySocket {
  private struct State {
    var started = false
    var opened = false
    var closed = false
    /// 已收到的服务端关闭码（如 4403/4404/4409）。
    var closeCode: Int?
    var openWaiter: CheckedContinuation<Void, any Error>?
    var unsent = 0
    var drainWaiters: [(limit: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// 返回当前未发字节已低于阈值或连接已结束的背压等待者。
    mutating func drainsReleased() -> [CheckedContinuation<Void, Never>] {
      let (unsent, closed) = (unsent, closed)
      let done = drainWaiters.filter { closed || unsent < $0.limit }
      drainWaiters.removeAll { closed || unsent < $0.limit }
      return done.map(\.continuation)
    }
  }

  private let connection: NWConnection
  private let queue = DispatchQueue(label: "sh.kettu.nw-relay-socket")
  private let state = OSAllocatedUnfairLock(initialState: State())

  public init(url: URL, pin: String) {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 30
    let ws = NWProtocolWebSocket.Options()
    ws.autoReplyPing = true
    ws.maximumMessageSize = Relay.maxMessage + 1024
    let parameters = NWParameters(tls: RelayPin.tlsOptions(pin: pin, queue: queue), tcp: tcp)
    parameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
    connection = NWConnection(to: .url(url), using: parameters)
  }

  public func open() async throws {
    let connection = connection
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let shouldStart: Bool = state.withLock { state in
          if state.opened {
            continuation.resume()
            return false
          }
          if state.closed {
            continuation.resume(throwing: RelaySocketClosed(code: state.closeCode))
            return false
          }
          state.openWaiter = continuation
          if state.started { return false }
          state.started = true
          return true
        }
        guard shouldStart else { return }
        connection.stateUpdateHandler = { [weak self] nwState in
          self?.handleState(nwState)
        }
        connection.start(queue: queue)
      }
    } onCancel: {
      self.close()
    }
  }

  public func send(_ message: RelaySocketMessage) {
    let (opcode, payload): (NWProtocolWebSocket.Opcode, Data) =
      switch message {
      case .text(let text): (.text, Data(text.utf8))
      case .data(let data): (.binary, data)
      }
    let count = payload.count
    let accepted = state.withLock { state -> Bool in
      if state.closed { return false }
      state.unsent += count
      return true
    }
    guard accepted else { return }
    let metadata = NWProtocolWebSocket.Metadata(opcode: opcode)
    let context = NWConnection.ContentContext(identifier: "ws", metadata: [metadata])
    connection.send(
      content: payload, contentContext: context, isComplete: true,
      completion: .contentProcessed { [weak self] error in
        guard let self else { return }
        if error != nil { self.finish(code: nil) }
        let released = self.state.withLock { state -> [CheckedContinuation<Void, Never>] in
          state.unsent = max(0, state.unsent - count)
          return state.drainsReleased()
        }
        released.forEach { $0.resume() }
      })
  }

  public func receive() async throws -> RelaySocketMessage {
    while true {
      let status: (closed: Bool, code: Int?) = state.withLock { ($0.closed, $0.closeCode) }
      if status.closed {
        throw RelaySocketClosed(code: status.code)
      }
      if let message = try await receiveOnce() {
        return message
      }
    }
  }

  public func drained(below limit: Int) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let immediate = state.withLock { state in
        if state.closed || state.unsent < limit { return true }
        state.drainWaiters.append((limit, continuation))
        return false
      }
      if immediate { continuation.resume() }
    }
  }

  public func close() {
    let shouldSendClose = state.withLock { state in
      state.opened && !state.closed
    }
    if shouldSendClose {
      let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
      metadata.closeCode = .protocolCode(.normalClosure)
      let context = NWConnection.ContentContext(identifier: "ws-close", metadata: [metadata])
      connection.send(content: nil, contentContext: context, isComplete: true, completion: .idempotent)
    }
    finish(code: nil)
  }

  /// 读取单条 WebSocket 帧；遇到控制帧（如 ping/pong）返回 nil 交由外层循环继续读取。
  private func receiveOnce() async throws -> RelaySocketMessage? {
    let connection = connection
    let waiting = OSAllocatedUnfairLock<CheckedContinuation<RelaySocketMessage?, any Error>?>(initialState: nil)
    let settle: @Sendable (Result<RelaySocketMessage?, any Error>) -> Void = { result in
      waiting.withLock { pending in
        let continuation = pending
        pending = nil
        return continuation
      }?.resume(with: result)
    }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RelaySocketMessage?, any Error>) in
        let alreadyClosed: (Bool, Int?) = state.withLock { ($0.closed, $0.closeCode) }
        if alreadyClosed.0 {
          continuation.resume(throwing: RelaySocketClosed(code: alreadyClosed.1))
          return
        }
        waiting.withLock { $0 = continuation }
        connection.receiveMessage { [weak self] data, context, isComplete, error in
          guard let self else {
            settle(.failure(RelaySocketClosed(code: nil)))
            return
          }
          let wsMeta =
            context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
          if let wsMeta, wsMeta.opcode == .close {
            let code = Self.rawCloseCode(wsMeta.closeCode)
            self.finish(code: code)
            settle(.failure(RelaySocketClosed(code: self.recordedCloseCode(fallback: code))))
            return
          }
          if let error {
            _ = error
            self.finish(code: nil)
            settle(.failure(RelaySocketClosed(code: self.recordedCloseCode(fallback: nil))))
            return
          }
          if let wsMeta {
            switch wsMeta.opcode {
            case .text:
              let raw = data ?? Data()
              guard let text = String(data: raw, encoding: .utf8) else {
                self.finish(code: nil)
                settle(.failure(RelaySocketClosed(code: nil)))
                return
              }
              settle(.success(.text(text)))
              return
            case .binary:
              settle(.success(.data(data ?? Data())))
              return
            case .ping, .pong, .cont:
              settle(.success(nil))
              return
            case .close:
              let code = Self.rawCloseCode(wsMeta.closeCode)
              self.finish(code: code)
              settle(.failure(RelaySocketClosed(code: self.recordedCloseCode(fallback: code))))
              return
            @unknown default:
              self.finish(code: nil)
              settle(.failure(RelaySocketClosed(code: nil)))
              return
            }
          }
          // 无 WebSocket 元数据且流已结束（对端直接断开 TCP）。
          if isComplete || data == nil {
            self.finish(code: nil)
            settle(.failure(RelaySocketClosed(code: self.recordedCloseCode(fallback: nil))))
            return
          }
          settle(.success(nil))
        }
      }
    } onCancel: {
      self.close()
      settle(.failure(RelaySocketClosed(code: self.recordedCloseCode(fallback: nil))))
    }
  }

  private func handleState(_ nwState: NWConnection.State) {
    switch nwState {
    case .ready:
      let waiter = state.withLock { state -> CheckedContinuation<Void, any Error>? in
        if state.closed { return nil }
        state.opened = true
        defer { state.openWaiter = nil }
        return state.openWaiter
      }
      waiter?.resume()
    case .waiting, .failed, .cancelled:
      finish(code: nil)
    default:
      break
    }
  }

  private func finish(code: Int?) {
    let (openWaiter, drains, finalCode) = state.withLock { state in
      if state.closeCode == nil, let code { state.closeCode = code }
      state.closed = true
      defer { state.openWaiter = nil }
      return (state.openWaiter, state.drainsReleased(), state.closeCode)
    }
    connection.cancel()
    openWaiter?.resume(throwing: RelaySocketClosed(code: finalCode))
    drains.forEach { $0.resume() }
  }

  private func recordedCloseCode(fallback: Int?) -> Int? {
    state.withLock { $0.closeCode ?? fallback }
  }

  /// 将 `NWProtocolWebSocket.CloseCode` 转换为标准 RFC 6455 整数关闭码。
  static func rawCloseCode(_ closeCode: NWProtocolWebSocket.CloseCode) -> Int? {
    switch closeCode {
    case .protocolCode(let defined):
      return Int(defined.rawValue)
    case .applicationCode(let code):
      return Int(code)
    case .privateCode(let code):
      return Int(code)
    @unknown default:
      return nil
    }
  }
}

/// 记录 `URLSessionWebSocketTask` 回调事件与等待者的线程安全容器。
private final class SocketEvents: Sendable {
  private struct State {
    var opened = false
    /// 连接结束后对端给出的关闭码（若有）。
    var ended: Int?? = nil
    var openWaiter: CheckedContinuation<Void, any Error>?
    var endWaiters: [CheckedContinuation<Void, Never>] = []
    var unsent = 0
    var drainWaiters: [(limit: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// 返回当前未发字节低于阈值或连接已结束的等待者。
    mutating func drainsReleased() -> [CheckedContinuation<Void, Never>] {
      let (unsent, ended) = (unsent, ended != nil)
      let done = drainWaiters.filter { ended || unsent < $0.limit }
      drainWaiters.removeAll { ended || unsent < $0.limit }
      return done.map(\.continuation)
    }
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  /// 挂起等待连接建立；若已打开或已结束则立即恢复并返回 false。
  func waitForOpen(_ continuation: CheckedContinuation<Void, any Error>) -> Bool {
    let now: Result<Void, any Error>? = state.withLock { state in
      if state.opened { return .success(()) }
      if let ended = state.ended { return .failure(RelaySocketClosed(code: ended)) }
      state.openWaiter = continuation
      return nil
    }
    guard let now else { return true }
    continuation.resume(with: now)
    return false
  }

  func opened() {
    let waiter = state.withLock { state in
      state.opened = true
      defer { state.openWaiter = nil }
      return state.openWaiter
    }
    waiter?.resume()
  }

  func ended(code: Int?) {
    let (openWaiter, endWaiters, drains) = state.withLock { state in
      if state.ended == nil { state.ended = .some(code) }
      defer {
        state.openWaiter = nil
        state.endWaiters = []
      }
      return (state.openWaiter, state.endWaiters, state.drainsReleased())
    }
    openWaiter?.resume(throwing: RelaySocketClosed(code: code))
    endWaiters.forEach { $0.resume() }
    drains.forEach { $0.resume() }
  }

  /// 等待连接结束并返回其关闭码。
  func endCode() async -> Int? {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let ended = state.withLock { state in
        if state.ended != nil { return true }
        state.endWaiters.append(continuation)
        return false
      }
      if ended { continuation.resume() }
    }
    return state.withLock { $0.ended ?? nil }
  }

  func queued(_ count: Int) {
    state.withLock { $0.unsent += count }
  }

  func sent(_ count: Int) {
    let released = state.withLock { state in
      state.unsent -= count
      return state.drainsReleased()
    }
    released.forEach { $0.resume() }
  }

  func drained(below limit: Int) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = state.withLock { state in
        if state.ended != nil || state.unsent < limit { return true }
        state.drainWaiters.append((limit, continuation))
        return false
      }
      if now { continuation.resume() }
    }
  }
}

private final class SocketDelegate: NSObject, URLSessionWebSocketDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  private let events: SocketEvents

  init(_ events: SocketEvents) {
    self.events = events
  }

  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?)
  {
    events.opened()
  }

  func urlSession(
    _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
  ) {
    events.ended(code: closeCode == .invalid ? nil : closeCode.rawValue)
    session.finishTasksAndInvalidate()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
    let code = (task as? URLSessionWebSocketTask)?.closeCode ?? .invalid
    events.ended(code: code == .invalid ? nil : code.rawValue)
    session.finishTasksAndInvalidate()
  }
}
