import CryptoKit
import Foundation
import Network
import Security
import os

/// 裸 IP 中继节点的证书公钥指纹（SPKI SHA-256 base64url）校验与直连测速工具。
///
/// 裸 IP 节点使用自签证书，客户端仅校验证书叶节点的 SubjectPublicKeyInfo SHA-256 指纹，
/// 不校验签发者、主机名或有效期。对带 `pin` 的连接统一通过 `Network.framework`（`NWConnection`）
/// 在 TLS 握手阶段校验指纹，绕过 iOS CFNetwork ATS 对公网 IP 自签证书的拦截，同时保持全应用 ATS 开启。
public enum RelayPin {
  /// 从 X.509 DER 证书计算 SPKI 的 base64url SHA-256 指纹；无法解析时返回 nil。
  public static func pin(certificate der: Data) -> String? {
    subjectPublicKeyInfo(der).map { Data(SHA256.hash(data: $0)).base64URL }
  }

  /// 校验 `SecTrust` 中的叶证书公钥是否与期望 `pin` 匹配。
  public static func matches(_ trust: SecTrust, pin: String) -> Bool {
    guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
      return false
    }
    return Self.pin(certificate: SecCertificateCopyData(leaf) as Data) == pin
  }

  /// 构造带 SPKI 指纹校验的 TLS 配置，供 `NWConnection`（HTTP 测速与 WebSocket）复用。
  static func tlsOptions(pin: String, queue: DispatchQueue) -> NWProtocolTLS.Options {
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
    sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
    sec_protocol_options_set_verify_block(
      tls.securityProtocolOptions,
      { _, trust, complete in
        let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
        complete(matches(secTrust, pin: pin))
      },
      queue)
    return tls
  }

  /// 解析形如 `https://<ip>:<port>` 的中继源地址，返回供 `NWConnection` 使用的主机、端口与 `Host` 请求头值。
  static func pinnedTarget(origin: String) -> (host: String, port: NWEndpoint.Port, hostHeader: String)? {
    guard let components = URLComponents(string: origin),
      components.scheme?.lowercased() == "https",
      let rawHost = components.host, !rawHost.isEmpty
    else { return nil }
    let portNumber = components.port ?? 443
    guard let rawPort = UInt16(exactly: portNumber), rawPort != 0,
      let port = NWEndpoint.Port(rawValue: rawPort)
    else { return nil }
    let trimmed = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    guard !trimmed.isEmpty else { return nil }
    let formattedHost = trimmed.contains(":") ? "[\(trimmed)]" : trimmed
    let hostHeader = portNumber == 443 ? formattedHost : "\(formattedHost):\(portNumber)"
    return (trimmed, port, hostHeader)
  }

  /// Full HTTP/1.1 response from an SPKI-pinned bare-IP relay endpoint.
  public struct PinnedHTTPResponse: Equatable, Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data) {
      self.statusCode = statusCode
      self.headers = headers
      self.body = body
    }
  }

  /// Performs a single HTTP/1.1 GET over `NWConnection` with SPKI certificate pinning so bare-IP
  /// self-signed regional nodes bypass iOS ATS while enforcing exact leaf SPKI pin verification.
  public static func get(
    origin: String,
    path: String,
    pin: String,
    headers: [String: String] = [:],
    timeout: Duration = .seconds(15)
  ) async throws -> PinnedHTTPResponse {
    guard let target = pinnedTarget(origin: origin),
      path.hasPrefix("/"),
      !path.contains(where: { $0 == "\r" || $0 == "\n" || $0 == " " })
    else {
      throw URLError(.badURL)
    }
    let queue = DispatchQueue(label: "sh.kettu.relay-pin-http")
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let parameters = NWParameters(tls: tlsOptions(pin: pin, queue: queue), tcp: tcp)
    let connection = NWConnection(host: NWEndpoint.Host(target.host), port: target.port, using: parameters)
    var lines = [
      "GET \(path) HTTP/1.1",
      "Host: \(target.hostHeader)",
      "Connection: close",
    ]
    for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
      guard !name.isEmpty,
        !name.contains(where: { $0 == "\r" || $0 == "\n" || $0 == ":" }),
        !value.contains(where: { $0 == "\r" || $0 == "\n" })
      else { continue }
      lines.append("\(name): \(value)")
    }
    let request = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    let deadline = Task {
      try? await Task.sleep(for: timeout)
      connection.cancel()
    }
    defer {
      deadline.cancel()
      connection.cancel()
    }
    try await startConnection(connection, queue: queue)
    var reader = PinnedHTTPReader(connection: connection)
    return try await reader.exchangeFull(request: request)
  }

  /// 对带 `pin` 的裸 IP 节点通过单条保活 `NWConnection` 连续执行两次 `GET /v1/ping`：
  /// 首次请求完成建连与 TLS 握手预热，第二次测量真实热连接往返耗时（毫秒）；失败或超时返回 nil。
  static func ping(origin: String, pin: String, timeout: Duration = .seconds(5)) async -> Int? {
    guard let target = pinnedTarget(origin: origin) else { return nil }
    let queue = DispatchQueue(label: "sh.kettu.relay-pin-ping")
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let parameters = NWParameters(tls: tlsOptions(pin: pin, queue: queue), tcp: tcp)
    let connection = NWConnection(host: NWEndpoint.Host(target.host), port: target.port, using: parameters)
    let request = Data(
      "GET \(Relay.pingPath) HTTP/1.1\r\nHost: \(target.hostHeader)\r\nConnection: keep-alive\r\n\r\n".utf8)
    let deadline = Task {
      try? await Task.sleep(for: timeout)
      connection.cancel()
    }
    defer {
      deadline.cancel()
      connection.cancel()
    }
    do {
      try await startConnection(connection, queue: queue)
      var reader = PinnedHTTPReader(connection: connection)
      guard (200..<300).contains(try await reader.exchange(request: request)) else { return nil }
      let clock = ContinuousClock()
      let start = clock.now
      guard (200..<300).contains(try await reader.exchange(request: request)) else { return nil }
      return Int(((clock.now - start) / .milliseconds(1)).rounded())
    } catch {
      return nil
    }
  }

  /// 启动 `NWConnection` 并等待进入 `.ready` 状态；遇到失败、无路由等待或取消时立刻抛错退出。
  private static func startConnection(_ connection: NWConnection, queue: DispatchQueue) async throws {
    try Task.checkCancellation()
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
          case .ready:
            finish(.success(()))
          case .waiting(let error), .failed(let error):
            finish(.failure(error))
            connection.cancel()
          case .cancelled:
            finish(.failure(CancellationError()))
          default:
            break
          }
        }
        connection.start(queue: queue)
      }
    } onCancel: {
      connection.cancel()
      finish(.failure(CancellationError()))
    }
    if Task.isCancelled {
      connection.cancel()
      throw CancellationError()
    }
  }

  /// 从 X.509 DER 证书中提取完整的 SubjectPublicKeyInfo TLV 切片（包含 tag 与 length）。
  /// Apple Security 框架无法直接导出带外层包装的 SPKI，因此在此直接解析 DER 结构。
  static func subjectPublicKeyInfo(_ der: Data) -> Data? {
    let bytes = [UInt8](der)
    // Certificate ::= SEQUENCE { tbsCertificate SEQUENCE { [0] version OPTIONAL, serialNumber,
    // signature, issuer, validity, subject, subjectPublicKeyInfo, ... }, ... }
    guard let certificate = element(bytes, at: 0), certificate.tag == 0x30,
      let tbs = element(bytes, at: certificate.content), tbs.tag == 0x30
    else { return nil }
    var offset = tbs.content
    if let first = element(bytes, at: offset), first.tag == 0xa0 { offset = first.end }
    for _ in 0..<5 {
      guard let skipped = element(bytes, at: offset), skipped.end <= tbs.end else { return nil }
      offset = skipped.end
    }
    guard let info = element(bytes, at: offset), info.tag == 0x30, info.end <= tbs.end else { return nil }
    return Data(bytes[offset..<info.end])
  }

  /// 读取位于 `offset` 的单个 DER 元素（返回 tag、内容起始偏移与元素结束偏移）。
  private static func element(_ bytes: [UInt8], at offset: Int) -> (tag: UInt8, content: Int, end: Int)? {
    guard offset + 2 <= bytes.count else { return nil }
    let tag = bytes[offset]
    var length = Int(bytes[offset + 1])
    var content = offset + 2
    if length & 0x80 != 0 {
      let count = length & 0x7f
      guard (1...4).contains(count), content + count <= bytes.count else { return nil }
      length = bytes[content..<(content + count)].reduce(0) { $0 << 8 | Int($1) }
      content += count
    }
    let end = content + length
    guard end <= bytes.count else { return nil }
    return (tag, content, end)
  }
}

/// 轻量级 HTTP/1.1 响应头解析结果（用于保活连接上复用测速请求）。
struct PinnedHTTPResponseHead: Equatable, Sendable {
  var statusCode: Int
  var contentLength: Int
  var bodyStartOffset: Int
}

/// 解析 HTTP/1.1 响应头，返回状态码、需消费的正文长度及正文起始偏移；头部尚不完整时返回 nil。
func parsePinnedHTTPResponseHead(_ buffer: Data) -> PinnedHTTPResponseHead? {
  let delimiter = Data([0x0d, 0x0a, 0x0d, 0x0a])
  guard let range = buffer.range(of: delimiter) else { return nil }
  guard let headerText = String(data: buffer[buffer.startIndex..<range.lowerBound], encoding: .utf8) else {
    return nil
  }
  let lines = headerText.components(separatedBy: "\r\n")
  guard let statusLine = lines.first else { return nil }
  let parts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
  guard parts.count >= 2, parts[0].hasPrefix("HTTP/1."), let statusCode = Int(parts[1]) else {
    return nil
  }
  var contentLength = 0
  // 204 与 304 响应按协议无消息体，忽略任何 Content-Length。
  if statusCode != 204 && statusCode != 304 && !(100..<200).contains(statusCode) {
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      if name == "content-length" {
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard let parsed = Int(value), parsed >= 0 else { return nil }
        contentLength = parsed
      }
    }
  }
  return PinnedHTTPResponseHead(
    statusCode: statusCode,
    contentLength: contentLength,
    bodyStartOffset: range.upperBound - buffer.startIndex)
}

/// Parsed HTTP/1.1 response head including normalized headers and transfer framing.
struct PinnedHTTPFullHead: Equatable, Sendable {
  var statusCode: Int
  var contentLength: Int?
  var isChunked: Bool
  var headers: [String: String]
  var bodyStartOffset: Int
}

/// Parses an HTTP/1.1 response head for pinned GET requests; returns nil while incomplete.
func parsePinnedHTTPFullHead(_ buffer: Data) -> PinnedHTTPFullHead? {
  let delimiter = Data([0x0d, 0x0a, 0x0d, 0x0a])
  guard let range = buffer.range(of: delimiter) else { return nil }
  guard let headerText = String(data: buffer[buffer.startIndex..<range.lowerBound], encoding: .utf8) else {
    return nil
  }
  let lines = headerText.components(separatedBy: "\r\n")
  guard let statusLine = lines.first else { return nil }
  let parts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
  guard parts.count >= 2, parts[0].hasPrefix("HTTP/1."), let statusCode = Int(parts[1]) else {
    return nil
  }
  var headers: [String: String] = [:]
  var contentLength: Int?
  var isChunked = false
  let bodyless = statusCode == 204 || statusCode == 304 || (100..<200).contains(statusCode)
  for line in lines.dropFirst() {
    guard let colon = line.firstIndex(of: ":") else { continue }
    let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty else { continue }
    headers[name] = value
    if !bodyless {
      if name == "transfer-encoding" {
        let tokens = value.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if tokens.contains("chunked") { isChunked = true }
      } else if name == "content-length" {
        guard let parsed = Int(value), parsed >= 0 else { return nil }
        contentLength = parsed
      }
    }
  }
  if bodyless {
    contentLength = 0
    isChunked = false
  } else if isChunked {
    contentLength = nil
  }
  return PinnedHTTPFullHead(
    statusCode: statusCode,
    contentLength: contentLength,
    isChunked: isChunked,
    headers: headers,
    bodyStartOffset: range.upperBound - buffer.startIndex)
}

/// Decodes a complete HTTP/1.1 chunked transfer-encoded body up to `maxBytes`.
/// Returns `.complete(data)` when the terminating zero-length chunk and CRLF trailer end are present,
/// `.incomplete` while more bytes are required, or `.invalid` on malformed input or size overflow.
enum PinnedChunkedParseResult: Equatable, Sendable {
  case complete(Data)
  case incomplete
  case invalid
}

func decodePinnedChunkedBody(_ raw: Data, maxBytes: Int) -> PinnedChunkedParseResult {
  let crlf = Data([0x0d, 0x0a])
  var offset = raw.startIndex
  var output = Data()

  while true {
    guard let lineEnd = raw.range(of: crlf, in: offset..<raw.endIndex) else {
      return .incomplete
    }
    guard let sizeLine = String(data: raw[offset..<lineEnd.lowerBound], encoding: .ascii) else {
      return .invalid
    }
    let sizeToken =
      sizeLine.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
      .first?
      .trimmingCharacters(in: .whitespaces) ?? ""
    guard !sizeToken.isEmpty, let chunkSize = Int(sizeToken, radix: 16), chunkSize >= 0 else {
      return .invalid
    }
    offset = lineEnd.upperBound
    if chunkSize == 0 {
      // Consume optional trailer lines terminated by an empty CRLF line.
      while true {
        guard let trailerEnd = raw.range(of: crlf, in: offset..<raw.endIndex) else {
          return .incomplete
        }
        if trailerEnd.lowerBound == offset {
          return .complete(output)
        }
        offset = trailerEnd.upperBound
      }
    }
    guard chunkSize <= maxBytes - output.count else {
      return .invalid
    }
    guard chunkSize <= raw.endIndex - offset - 2 else {
      return .incomplete
    }
    let chunkEnd = offset + chunkSize
    guard raw[chunkEnd] == 0x0d, raw[chunkEnd + 1] == 0x0a else {
      return .invalid
    }
    output.append(raw[offset..<chunkEnd])
    offset = chunkEnd + 2
  }
}

/// Minimal HTTP/1.1 reader over a single `NWConnection` supporting pinned ping and pinned GET.
private struct PinnedHTTPReader {
  private static let maxHeaderBytes = 16 * 1024
  private static let maxPingBodyBytes = 64 * 1024
  private static let maxGetBodyBytes = 256 * 1024

  let connection: NWConnection
  private var buffer = Data()
  private var reachedEOF = false

  init(connection: NWConnection) {
    self.connection = connection
  }

  mutating func exchange(request: Data) async throws -> Int {
    try await send(request)
    let head = try await readHead()
    guard head.contentLength <= Self.maxPingBodyBytes else { throw URLError(.badServerResponse) }
    let totalNeeded = head.bodyStartOffset + head.contentLength
    while buffer.count < totalNeeded {
      buffer.append(try await receiveChunk())
    }
    buffer.removeFirst(totalNeeded)
    return head.statusCode
  }

  mutating func exchangeFull(request: Data) async throws -> RelayPin.PinnedHTTPResponse {
    try await send(request)
    let head = try await readFullHead()
    buffer.removeFirst(head.bodyStartOffset)

    if head.isChunked {
      while true {
        switch decodePinnedChunkedBody(buffer, maxBytes: Self.maxGetBodyBytes) {
        case .complete(let body):
          return RelayPin.PinnedHTTPResponse(statusCode: head.statusCode, headers: head.headers, body: body)
        case .invalid:
          throw URLError(.badServerResponse)
        case .incomplete:
          if buffer.count > Self.maxGetBodyBytes + Self.maxHeaderBytes {
            throw URLError(.badServerResponse)
          }
          guard let chunk = try await receiveChunkOrEOF() else {
            throw URLError(.networkConnectionLost)
          }
          buffer.append(chunk)
        }
      }
    }

    if let contentLength = head.contentLength {
      guard contentLength <= Self.maxGetBodyBytes else { throw URLError(.badServerResponse) }
      while buffer.count < contentLength {
        guard let chunk = try await receiveChunkOrEOF() else {
          throw URLError(.networkConnectionLost)
        }
        buffer.append(chunk)
      }
      let body = Data(buffer.prefix(contentLength))
      return RelayPin.PinnedHTTPResponse(statusCode: head.statusCode, headers: head.headers, body: body)
    }

    // Read until EOF when server uses Connection: close without Content-Length or chunked framing.
    while !reachedEOF {
      guard let chunk = try await receiveChunkOrEOF() else { break }
      guard buffer.count + chunk.count <= Self.maxGetBodyBytes else { throw URLError(.badServerResponse) }
      buffer.append(chunk)
    }
    return RelayPin.PinnedHTTPResponse(statusCode: head.statusCode, headers: head.headers, body: buffer)
  }

  private mutating func readHead() async throws -> PinnedHTTPResponseHead {
    while true {
      if let head = parsePinnedHTTPResponseHead(buffer) {
        return head
      }
      if buffer.count > Self.maxHeaderBytes {
        throw URLError(.badServerResponse)
      }
      buffer.append(try await receiveChunk())
    }
  }

  private mutating func readFullHead() async throws -> PinnedHTTPFullHead {
    while true {
      if let head = parsePinnedHTTPFullHead(buffer) {
        return head
      }
      if buffer.count > Self.maxHeaderBytes {
        throw URLError(.badServerResponse)
      }
      guard let chunk = try await receiveChunkOrEOF() else {
        throw URLError(.badServerResponse)
      }
      buffer.append(chunk)
    }
  }

  private func send(_ data: Data) async throws {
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
        connection.send(
          content: data,
          completion: .contentProcessed { error in
            if let error {
              finish(.failure(error))
            } else {
              finish(.success(()))
            }
          })
      }
    } onCancel: {
      connection.cancel()
      finish(.failure(CancellationError()))
    }
  }

  private mutating func receiveChunk() async throws -> Data {
    guard let data = try await receiveChunkOrEOF() else {
      throw URLError(.networkConnectionLost)
    }
    return data
  }

  private mutating func receiveChunkOrEOF() async throws -> Data? {
    if reachedEOF { return nil }
    let (data, isComplete) = try await receivePacket()
    if isComplete { reachedEOF = true }
    if let data, !data.isEmpty { return data }
    if isComplete { return nil }
    throw URLError(.cannotDecodeRawData)
  }

  private func receivePacket() async throws -> (Data?, Bool) {
    let connection = connection
    let waiting = OSAllocatedUnfairLock<CheckedContinuation<(Data?, Bool), any Error>?>(initialState: nil)
    let finish: @Sendable (Result<(Data?, Bool), any Error>) -> Void = { result in
      waiting.withLock { pending in
        let continuation = pending
        pending = nil
        return continuation
      }?.resume(with: result)
    }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data?, Bool), any Error>) in
        waiting.withLock { $0 = continuation }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
          if let data, !data.isEmpty {
            finish(.success((data, isComplete)))
          } else if let error {
            finish(.failure(error))
          } else if isComplete {
            finish(.success((nil, true)))
          } else {
            finish(.failure(URLError(.cannotDecodeRawData)))
          }
        }
      }
    } onCancel: {
      connection.cancel()
      finish(.failure(CancellationError()))
    }
  }
}
