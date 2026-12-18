import Foundation
import Synchronization

// Peer-to-peer WebRTC DataChannel signaling, anti-abuse guards, multi-STUN NAT diagnostics,
// single-RTCPeerConnection dual-channel lifecycle (`kettu` + `kettu-data`), and exponential backoff.
// Zero TURN servers; strictly STUN-only NAT traversal.

/// Shared constants for Kettu's encrypted Control Lane `p2p.*` signaling and DataChannel transport.
public enum P2PConstants {
  /// Welcome feature advertised by a host that answers P2P control-channel offers.
  public static let feature = "p2p"
  /// Welcome feature advertised by a host that accepts `kettu-data` DataChannels for Data Lanes.
  public static let dataFeature = "p2p-data"
  /// Ordered DataChannel label for Control Lane traffic.
  public static let controlLabel = "kettu"
  /// Ordered DataChannel label for independent Data Lane (`role: "data"`) traffic.
  public static let dataLabel = "kettu-data"

  /// Maximum SDP UTF-8 byte length accepted on signaling messages (16 KiB).
  public static let maxSdpBytes = 16 * 1024
  /// Maximum ICE candidates accepted per peer attempt.
  public static let maxCandidates = 32
  /// Maximum UTF-8 byte length of a single ICE candidate string.
  public static let maxCandidateBytes = 512
  /// Timeout waiting for a DataChannel to open during a P2P punch (15 s).
  public static let openTimeout: Duration = .seconds(15)
  /// Host per-device signaling rate limit: maximum offers accepted per rolling window.
  public static let rateLimitMax = 6
  /// Host per-device signaling rate-limit window (60 s).
  public static let rateLimitWindowMs = 60_000
  /// Client automatic retry backoff base (15s -> 30s -> 60s -> 120s).
  public static let backoffBaseMs = 15_000
  /// Client automatic retry backoff ceiling (120 s).
  public static let backoffMaxMs = 120_000
  /// Maximum STUN servers selected for ICE gathering (top 2-3 distinct endpoints; ZERO TURN).
  public static let maxStunServers = 3

  /// Default SCTP drain low-water threshold (64 KiB).
  public static let drainLowWaterBytes = 64 * 1024
  static let maxIdLength = 64
  static let maxMidLength = 64
}

/// Ordered DataChannel labels permitted on a Kettu P2P peer connection.
public enum P2pChannelLabel: String, Hashable, Sendable {
  case control = "kettu"
  case data = "kettu-data"
}

/// Structured failure reason surfaced when a P2P punch fails or is rejected.
public enum P2pFailureReason: String, Codable, Hashable, Sendable, CaseIterable {
  case symmetricNat = "symmetric_nat"
  case udpBlocked = "udp_blocked"
  case timeout = "timeout"
  case iceFailed = "ice_failed"
  case rateLimited = "rate_limited"
  case unsupported = "unsupported"
  case closed = "closed"
}

/// Error thrown when a P2P punch fails, carrying its NAT diagnosis reason and optional cooldown.
public struct P2pPunchError: Error, Hashable, Sendable, LocalizedError {
  public var reason: P2pFailureReason
  public var message: String
  public var retryAfterMs: Int?

  public init(reason: P2pFailureReason, message: String? = nil, retryAfterMs: Int? = nil) {
    self.reason = reason
    self.message = message ?? "Peer-to-peer connection failed (\(reason.rawValue))"
    self.retryAfterMs = retryAfterMs
  }

  public var errorDescription: String? { message }
}

/// Encrypted `p2p.*` signaling messages exchanged on the Control Lane.
public enum P2pMessage: Hashable, Sendable {
  case offer(id: String, sdp: String)
  case answer(id: String, sdp: String)
  case candidate(id: String, candidate: String, mid: String)
  case close(id: String, reason: P2pFailureReason?)

  public var id: String {
    switch self {
    case .offer(let id, _), .answer(let id, _), .candidate(let id, _, _), .close(let id, _):
      id
    }
  }

  public var json: JSONValue {
    switch self {
    case .offer(let id, let sdp):
      return ["type": "p2p.offer", "id": .string(id), "sdp": .string(sdp)]
    case .answer(let id, let sdp):
      return ["type": "p2p.answer", "id": .string(id), "sdp": .string(sdp)]
    case .candidate(let id, let candidate, let mid):
      return ["type": "p2p.candidate", "id": .string(id), "candidate": .string(candidate), "mid": .string(mid)]
    case .close(let id, let reason):
      var obj: JSONObject = ["type": "p2p.close", "id": .string(id)]
      if let reason { obj["reason"] = .string(reason.rawValue) }
      return .object(obj)
    }
  }

  /// True when `value` carries a `p2p.*` signaling type (valid or malformed).
  public static func isP2pMessage(_ value: JSONValue) -> Bool {
    guard case .object(let obj) = value, let type = obj["type"]?.stringValue else { return false }
    return type.hasPrefix("p2p.")
  }

  /// Parses and validates a `p2p.*` signaling message; returns `nil` for non-P2P or malformed input.
  public init?(json value: JSONValue) {
    guard case .object(let obj) = value,
      let type = obj["type"]?.stringValue, type.hasPrefix("p2p."),
      let id = obj["id"]?.stringValue, P2PValidation.isSafeId(id)
    else { return nil }

    switch type {
    case "p2p.offer":
      guard let sdp = obj["sdp"]?.stringValue, P2PValidation.onlyDataSection(sdp) else { return nil }
      self = .offer(id: id, sdp: sdp)

    case "p2p.answer":
      guard let sdp = obj["sdp"]?.stringValue, P2PValidation.onlyDataSection(sdp) else { return nil }
      self = .answer(id: id, sdp: sdp)

    case "p2p.candidate":
      guard let candidate = obj["candidate"]?.stringValue,
        candidate.utf8.count <= P2PConstants.maxCandidateBytes,
        let mid = obj["mid"]?.stringValue,
        mid.utf8.count <= P2PConstants.maxMidLength
      else { return nil }
      self = .candidate(id: id, candidate: candidate, mid: mid)

    case "p2p.close":
      let reason = obj["reason"]?.stringValue.flatMap(P2pFailureReason.init(rawValue:))
      self = .close(id: id, reason: reason)

    default:
      return nil
    }
  }
}

/// Pure validation, STUN selection, and multi-STUN NAT classification utilities.
public enum P2PValidation {
  static func isSafeId(_ id: String) -> Bool {
    let count = id.utf8.count
    guard (1...P2PConstants.maxIdLength).contains(count) else { return false }
    return id.utf8.allSatisfy { byte in
      (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
        || byte == 0x5F || byte == 0x2D
    }
  }

  /// Validates that an SDP is `<= 16_384` UTF-8 bytes and carries exactly one `m=application`
  /// section with zero `m=audio`, `m=video`, or other media sections.
  public static func onlyDataSection(_ sdp: String) -> Bool {
    let byteCount = sdp.utf8.count
    guard byteCount > 0, byteCount <= P2PConstants.maxSdpBytes else { return false }
    var mediaSections = 0
    var hasApplication = false
    for rawLine in sdp.split(
      omittingEmptySubsequences: false, whereSeparator: { $0 == "\r\n" || $0 == "\n" || $0 == "\r" })
    {
      guard rawLine.hasPrefix("m=") else { continue }
      mediaSections += 1
      let rest = rawLine.dropFirst(2)
      let loweredPrefix = rest.prefix(12).lowercased()
      if loweredPrefix.hasPrefix("application ") || loweredPrefix.hasPrefix("application\t") {
        hasApplication = true
      } else {
        return false
      }
    }
    return mediaSections == 1 && hasApplication
  }

  /// Normalizes a bare `host:port` / `[ipv6]:port` entry or `stun:` / `stuns:` URL into a
  /// WebRTC STUN URL. Strictly rejects `turn:`, `turns:`, and all non-STUN schemes.
  public static func normalizeStunUrl(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= 256,
      !trimmed.contains(where: { $0.isWhitespace }),
      !trimmed.contains("@")
    else { return nil }

    let lowered = trimmed.lowercased()
    if lowered.hasPrefix("stun:") || lowered.hasPrefix("stuns:") {
      let schemeEnd = trimmed.firstIndex(of: ":")!
      let scheme = String(trimmed[...schemeEnd]).lowercased()
      let afterScheme = trimmed[trimmed.index(after: schemeEnd)...]
      let body = String(afterScheme.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" }))
      guard !body.isEmpty, isValidStunBody(body) else { return nil }
      return "\(scheme)\(body)"
    }

    // Reject any other explicit URI scheme (e.g. `turn:`, `turns:`, `http:`, `ws:`).
    if hasExplicitScheme(trimmed) && !isBareStunHostPort(trimmed) {
      return nil
    }
    guard isBareStunHostPort(trimmed) else { return nil }
    return "stun:\(trimmed)"
  }

  /// True when `url` is a valid STUN server entry (`host:port` or `stun:` / `stuns:`). Strictly rejects TURN.
  public static func isStunUrl(_ url: String) -> Bool {
    normalizeStunUrl(url) != nil
  }

  /// Validates a bare `host:port` or `[ipv6]:port` entry as signed in `RegionList.stun`.
  public static func isBareStunHostPort(_ value: String) -> Bool {
    guard value.wholeMatch(of: /^(?:[a-zA-Z0-9.-]{1,253}|\[[0-9a-fA-F:.]{2,45}\]):(\d{1,5})$/) != nil,
      let colon = value.lastIndex(of: ":"),
      let port = Int(value[value.index(after: colon)...]),
      (1...65535).contains(port)
    else { return false }
    let hostPart = String(value[..<colon])
    if hostPart.hasPrefix("[") {
      return hostPart.hasSuffix("]") && hostPart.count >= 4
    }
    return !hostPart.isEmpty && !hostPart.hasPrefix(".") && !hostPart.hasSuffix(".")
  }

  private static func isValidStunBody(_ body: String) -> Bool {
    if isBareStunHostPort(body) { return true }
    // Allow `stun:host` without explicit port (defaults to 3478).
    if body.hasPrefix("[") && body.hasSuffix("]") {
      let inner = body.dropFirst().dropLast()
      return (2...45).contains(inner.count) && inner.wholeMatch(of: /^[0-9a-fA-F:.]+$/) != nil
    }
    return body.wholeMatch(of: /^[a-zA-Z0-9.-]{1,253}$/) != nil && !body.hasPrefix(".") && !body.hasSuffix(".")
  }

  private static func hasExplicitScheme(_ text: String) -> Bool {
    text.wholeMatch(of: /^[a-zA-Z][a-zA-Z0-9+.-]*:.*$/) != nil
  }

  private static func stunHostKey(_ url: String) -> (host: String, key: String, ipv6: Bool) {
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    let stripped: Substring
    let lowered = trimmed.lowercased()
    if lowered.hasPrefix("stuns:") {
      stripped = trimmed.dropFirst(6)
    } else if lowered.hasPrefix("stun:") {
      stripped = trimmed.dropFirst(5)
    } else {
      stripped = trimmed[...]
    }
    let body = String(stripped.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })).lowercased()
    if body.hasPrefix("[") {
      if let close = body.firstIndex(of: "]") {
        let host = String(body[body.index(after: body.startIndex)..<close])
        return (host, body, true)
      }
      return (body, body, true)
    }
    if let colon = body.lastIndex(of: ":") {
      return (String(body[..<colon]), body, false)
    }
    return (body, body, false)
  }

  /// Selects up to `max` (default 3) distinct STUN servers from a signed region list.
  /// Strictly strips TURN and non-STUN URLs, normalizes bare `host:port` entries to
  /// `stun:host:port`, ranks by optional RTT, and favors distinct hosts (mixing IPv4/hostname and
  /// IPv6 endpoints when available) to enable multi-STUN NAT diagnostics.
  public static func selectStunServers(
    _ urls: [String],
    max maxCount: Int = P2PConstants.maxStunServers,
    rtt: ((String) -> Double?)? = nil
  ) -> [String] {
    let limit = Swift.max(1, Swift.min(maxCount, 4))
    var seenKeys = Set<String>()
    struct Candidate {
      let url: String
      let host: String
      let ipv6: Bool
      let rtt: Double?
      let order: Int
    }
    var candidates: [Candidate] = []
    for (index, raw) in urls.enumerated() {
      guard let normalized = normalizeStunUrl(raw) else { continue }
      let parsed = stunHostKey(normalized)
      guard seenKeys.insert(parsed.key).inserted else { continue }
      let rawRtt = rtt?(normalized) ?? rtt?(raw)
      let validRtt = rawRtt.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
      candidates.append(Candidate(url: normalized, host: parsed.host, ipv6: parsed.ipv6, rtt: validRtt, order: index))
    }

    candidates.sort { a, b in
      switch (a.rtt, b.rtt) {
      case (let x?, let y?) where x != y: return x < y
      case (_?, nil): return true
      case (nil, _?): return false
      default: return a.order < b.order
      }
    }

    if candidates.count <= limit {
      return candidates.map(\.url)
    }

    var picked: [Candidate] = []
    var usedHosts = Set<String>()
    let firstIpv6 = candidates.first(where: \.ipv6)

    for item in candidates {
      if picked.count >= limit { break }
      if usedHosts.contains(item.host) { continue }
      if picked.count == limit - 1,
        let firstIpv6,
        !picked.contains(where: \.ipv6),
        !item.ipv6,
        !usedHosts.contains(firstIpv6.host)
      {
        picked.append(firstIpv6)
        usedHosts.insert(firstIpv6.host)
        break
      }
      picked.append(item)
      usedHosts.insert(item.host)
    }

    for item in candidates {
      if picked.count >= limit { break }
      if picked.contains(where: { $0.url == item.url }) { continue }
      picked.append(item)
    }

    return picked.map(\.url)
  }

  /// Strips an optional leading `"a="` attribute prefix emitted by libdatachannel so candidate
  /// lines follow W3C WebRTC `candidate:...` syntax consistently across peers.
  public static func normalizeCandidateLine(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("a=candidate:") {
      return String(trimmed.dropFirst(2))
    }
    return trimmed
  }

  private struct ParsedSrflx {
    let ip: String
    let port: Int
    let raddr: String
    let rport: Int
  }

  private static func parseSrflxCandidate(_ line: String) -> ParsedSrflx? {
    let normalized = normalizeCandidateLine(line)
    let tokens = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
    guard tokens.count >= 8,
      tokens[0].lowercased().hasPrefix("candidate:"),
      tokens[2].lowercased() == "udp",
      tokens[6].lowercased() == "typ",
      tokens[7].lowercased() == "srflx",
      let port = Int(tokens[5]), port > 0
    else { return nil }

    let ip = tokens[4].lowercased()
    var raddr = ""
    var rport = 0
    var idx = 8
    while idx + 1 < tokens.count {
      let key = tokens[idx].lowercased()
      if key == "raddr" {
        raddr = tokens[idx + 1].lowercased()
        idx += 2
      } else if key == "rport" {
        rport = Int(tokens[idx + 1]) ?? 0
        idx += 2
      } else {
        idx += 1
      }
    }
    return ParsedSrflx(ip: ip, port: port, raddr: raddr, rport: rport)
  }

  /// Classifies a failed P2P attempt from local ICE candidates gathered across multiple STUN servers:
  /// - Multiple distinct external `(ip, port)` mappings for the same local `(raddr, rport)` base
  ///   indicate Endpoint-Dependent Mapping (`.symmetricNat`).
  /// - Zero `srflx` candidates when STUN servers were configured indicates UDP egress is blocked
  ///   (`.udpBlocked`).
  /// - Otherwise returns the caller's fallback (`.timeout` or `.iceFailed`).
  public static func diagnoseNatFromCandidates(
    _ localCandidates: [String],
    hadStunServers: Bool,
    fallback: P2pFailureReason
  ) -> P2pFailureReason {
    let srflx = localCandidates.compactMap(parseSrflxCandidate)
    if srflx.isEmpty {
      return hadStunServers ? .udpBlocked : fallback
    }
    var mappedByBase: [String: Set<String>] = [:]
    for cand in srflx {
      let baseKey = "\(cand.raddr):\(cand.rport)"
      var endpoints = mappedByBase[baseKey] ?? []
      endpoints.insert("\(cand.ip):\(cand.port)")
      if endpoints.count >= 2 {
        return .symmetricNat
      }
      mappedByBase[baseKey] = endpoints
    }
    return fallback
  }
}

/// Exponential backoff tracker for client-side automatic P2P punch attempts (`15s -> 30s -> 60s -> 120s`).
public struct P2pBackoff: Sendable {
  public let baseMs: Int
  public let maxMs: Int
  private var failures = 0
  private var nextAllowedAtMs: Int64 = 0

  public init(baseMs: Int = P2PConstants.backoffBaseMs, maxMs: Int = P2PConstants.backoffMaxMs) {
    self.baseMs = max(1, baseMs)
    self.maxMs = max(self.baseMs, maxMs)
  }

  /// Remaining wait milliseconds before the next automatic P2P punch is allowed (0 if ready).
  public func retryAfterMs(nowMs: Int64 = Self.currentMs()) -> Int {
    let remaining = nextAllowedAtMs - nowMs
    return remaining > 0 ? Int(min(remaining, Int64(Int.max))) : 0
  }

  public func canAttempt(nowMs: Int64 = Self.currentMs()) -> Bool {
    retryAfterMs(nowMs: nowMs) == 0
  }

  public mutating func recordSuccess() {
    failures = 0
    nextAllowedAtMs = 0
  }

  @discardableResult
  public mutating func recordFailure(reason: P2pFailureReason? = nil, nowMs: Int64 = Self.currentMs()) -> Int {
    failures = min(failures + 1, 10)
    let multiplier = reason == .rateLimited ? 2 : 1
    let shift = max(0, failures - 1)
    let scaled = Int64(baseMs) * (Int64(1) << shift) * Int64(multiplier)
    let delay = Int(min(Int64(maxMs), max(Int64(baseMs), scaled)))
    nextAllowedAtMs = nowMs + Int64(delay)
    return delay
  }

  public mutating func reset() {
    failures = 0
    nextAllowedAtMs = 0
  }

  public static func currentMs() -> Int64 {
    Int64(Date.now.timeIntervalSince1970 * 1000)
  }
}

// MARK: - WebRTC PeerConnection & DataChannel Abstractions

public enum PeerConnectionState: String, Sendable, Hashable {
  case new
  case connecting
  case connected
  case disconnected
  case failed
  case closed

  var isTerminalFailure: Bool {
    self == .failed || self == .closed
  }
}

public enum PeerIceState: String, Sendable, Hashable {
  case new
  case checking
  case connected
  case completed
  case failed
  case disconnected
  case closed

  var isTerminalFailure: Bool {
    self == .failed || self == .closed
  }
}

public struct PeerSessionDescription: Hashable, Sendable {
  public enum Kind: String, Sendable, Hashable {
    case offer
    case answer
  }

  public var type: Kind
  public var sdp: String

  public init(type: Kind, sdp: String) {
    self.type = type
    self.sdp = sdp
  }
}

public struct PeerIceCandidate: Hashable, Sendable {
  public var candidate: String
  public var sdpMid: String

  public init(candidate: String, sdpMid: String) {
    self.candidate = candidate
    self.sdpMid = sdpMid
  }
}

/// Minimal ordered binary DataChannel surface shared by `libdatachannel` and in-memory test peers.
public protocol PeerDataChannel: AnyObject, Sendable {
  var label: String { get }
  var isOpen: Bool { get }
  var isClosed: Bool { get }
  var bufferedAmount: Int { get }
  func setBufferedAmountLowThreshold(_ bytes: Int)
  func setCallbacks(
    onOpen: (@Sendable () -> Void)?,
    onMessage: (@Sendable (Data) -> Void)?,
    onClose: (@Sendable () -> Void)?,
    onError: (@Sendable (String) -> Void)?,
    onBufferedAmountLow: (@Sendable () -> Void)?
  )
  func send(_ data: Data) throws
  func close()
}

/// Minimal WebRTC `RTCPeerConnection` surface shared by `libdatachannel` and in-memory test peers.
public protocol PeerConnection: AnyObject, Sendable {
  var connectionState: PeerConnectionState { get }
  var iceConnectionState: PeerIceState { get }
  var localDescription: PeerSessionDescription? { get }
  func setCallbacks(
    onLocalDescription: (@Sendable (PeerSessionDescription) -> Void)?,
    onIceCandidate: (@Sendable (PeerIceCandidate) -> Void)?,
    onDataChannel: (@Sendable (any PeerDataChannel) -> Void)?,
    onConnectionStateChange: (@Sendable (PeerConnectionState) -> Void)?,
    onIceStateChange: (@Sendable (PeerIceState) -> Void)?
  )
  func createDataChannel(label: String, ordered: Bool) throws -> any PeerDataChannel
  func setLocalDescription(type: PeerSessionDescription.Kind) throws
  func setRemoteDescription(_ description: PeerSessionDescription) throws
  func addIceCandidate(_ candidate: PeerIceCandidate) throws
  func close()
}

/// Pluggable WebRTC P2P runtime factory and STUN server source (implemented by `KettuP2P`).
public protocol PeerSystem: Sendable {
  /// Returns candidate STUN server entries from the signed region list (NEVER TURN).
  func stunServers() async -> [String]
  /// Creates a new peer connection configured exclusively with the given STUN-only servers.
  func createPeerConnection(iceServers: [String]) throws -> any PeerConnection
}

// MARK: - DataChannelTransport

/// Wraps an open ordered binary `PeerDataChannel` as a Kettu `Transport` with ordered delivery
/// and SCTP `bufferedAmount` backpressure visibility.
public final class DataChannelTransport: Transport {
  private struct State {
    var closed = false
    var queue: [Data] = []
    var reader: CheckedContinuation<Data, any Error>?
    var drainWaiters: [(limit: Int, continuation: CheckedContinuation<Void, Never>)] = []
    var pollTask: Task<Void, Never>?
  }

  private let channel: any PeerDataChannel
  private let onCloseRelease: (@Sendable () -> Void)?
  private let state: Mutex<State>

  public init(
    channel: any PeerDataChannel,
    lowWaterBytes: Int = P2PConstants.drainLowWaterBytes,
    onClose: (@Sendable () -> Void)? = nil
  ) {
    self.channel = channel
    self.onCloseRelease = onClose
    self.state = Mutex(State(closed: channel.isClosed))
    channel.setBufferedAmountLowThreshold(lowWaterBytes)
    if !channel.isClosed {
      channel.setCallbacks(
        onOpen: nil,
        onMessage: { [weak self] data in self?.deliver(data) },
        onClose: { [weak self] in self?.end() },
        onError: { [weak self] _ in self?.end() },
        onBufferedAmountLow: { [weak self] in self?.releaseDrained() }
      )
    }
  }

  public var bufferedBytes: Int {
    let closed = state.withLock { $0.closed }
    if closed { return 0 }
    return max(0, channel.bufferedAmount)
  }

  public func send(_ message: Data) throws {
    guard message.count <= maxNoiseMessage else { throw TransportError.tooLong }
    let closed = state.withLock { $0.closed }
    guard !closed, channel.isOpen else { throw TransportError.closed }
    do {
      try channel.send(message)
    } catch {
      end()
      throw TransportError.closed
    }
  }

  public func receive() async throws -> Data {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let immediate = state.withLock { state -> Result<Data, any Error>? in
          if !state.queue.isEmpty {
            return .success(state.queue.removeFirst())
          }
          if state.closed {
            return .failure(TransportError.closed)
          }
          state.reader = continuation
          return nil
        }
        if let immediate {
          continuation.resume(with: immediate)
        }
      }
    } onCancel: {
      self.close()
    }
  }

  public func drained(below limit: Int) async {
    let effectiveLimit = max(1, limit)
    if bufferedBytes < effectiveLimit { return }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let (immediate, shouldStartPoll) = state.withLock { state -> (Bool, Bool) in
        if state.closed || channel.bufferedAmount < effectiveLimit {
          return (true, false)
        }
        state.drainWaiters.append((effectiveLimit, continuation))
        let startPoll = state.pollTask == nil
        return (false, startPoll)
      }
      if immediate {
        continuation.resume()
        return
      }
      if shouldStartPoll {
        startDrainPoller()
      }
    }
  }

  public func close() {
    let shouldClose = state.withLock { !$0.closed }
    if shouldClose {
      channel.close()
    }
    end()
  }

  private func deliver(_ data: Data) {
    let reader = state.withLock { state -> CheckedContinuation<Data, any Error>? in
      guard !state.closed else { return nil }
      if let waiting = state.reader {
        state.reader = nil
        return waiting
      }
      state.queue.append(data)
      return nil
    }
    reader?.resume(returning: data)
  }

  private func releaseDrained() {
    let currentBuffered = max(0, channel.bufferedAmount)
    let (released, stopPoll) = state.withLock { state -> ([CheckedContinuation<Void, Never>], Task<Void, Never>?) in
      let done = state.drainWaiters.filter { state.closed || currentBuffered < $0.limit }
      state.drainWaiters.removeAll { state.closed || currentBuffered < $0.limit }
      let poll = state.drainWaiters.isEmpty ? state.pollTask : nil
      if state.drainWaiters.isEmpty { state.pollTask = nil }
      return (done.map(\.continuation), poll)
    }
    stopPoll?.cancel()
    for waiter in released { waiter.resume() }
  }

  private func startDrainPoller() {
    let task = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(16))
        guard let self else { return }
        self.releaseDrained()
        let hasMore = self.state.withLock { !$0.closed && !$0.drainWaiters.isEmpty }
        if !hasMore { return }
      }
    }
    let old = state.withLock { state -> Task<Void, Never>? in
      if state.closed || state.drainWaiters.isEmpty { return task }
      let prev = state.pollTask
      state.pollTask = task
      return prev
    }
    old?.cancel()
  }

  private func end() {
    let (wasOpen, reader, drainWaiters, pollTask) = state.withLock {
      state -> (Bool, CheckedContinuation<Data, any Error>?, [CheckedContinuation<Void, Never>], Task<Void, Never>?) in
      if state.closed { return (false, nil, [], nil) }
      state.closed = true
      state.queue.removeAll()
      let r = state.reader
      state.reader = nil
      let w = state.drainWaiters.map(\.continuation)
      state.drainWaiters.removeAll()
      let p = state.pollTask
      state.pollTask = nil
      return (true, r, w, p)
    }
    guard wasOpen else { return }
    pollTask?.cancel()
    channel.setCallbacks(onOpen: nil, onMessage: nil, onClose: nil, onError: nil, onBufferedAmountLow: nil)
    reader?.resume(throwing: TransportError.closed)
    for waiter in drainWaiters { waiter.resume() }
    onCloseRelease?()
  }
}

// MARK: - Single-PC Multi-DataChannel Wrapper

/// Ref-counted wrapper around an established `PeerConnection` allowing `kettu` and `kettu-data`
/// DataChannels to share one ICE/DTLS/SCTP association cleanly.
final class SharedPeerConnection: Sendable {
  private struct State {
    var closed = false
    var transports: [ObjectIdentifier: DataChannelTransport] = [:]
  }

  let pc: any PeerConnection
  private let onAllClosed: (@Sendable () -> Void)?
  private let state = Mutex(State())

  init(pc: any PeerConnection, onAllClosed: (@Sendable () -> Void)? = nil) {
    self.pc = pc
    self.onAllClosed = onAllClosed
    pc.setCallbacks(
      onLocalDescription: nil,
      onIceCandidate: nil,
      onDataChannel: nil,
      onConnectionStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.closeAll() }
      },
      onIceStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.closeAll() }
      }
    )
  }

  var isClosed: Bool {
    state.withLock { $0.closed } || pc.connectionState.isTerminalFailure || pc.iceConnectionState.isTerminalFailure
  }

  func attach(_ channel: any PeerDataChannel) -> DataChannelTransport {
    let keyBox = Mutex<ObjectIdentifier?>(nil)
    let transport = DataChannelTransport(channel: channel) { [weak self] in
      guard let self, let key = keyBox.withLock({ $0 }) else { return }
      let shouldClosePeer = self.state.withLock { state -> Bool in
        state.transports.removeValue(forKey: key)
        return state.transports.isEmpty && !state.closed
      }
      if shouldClosePeer {
        self.closePeer()
      }
    }
    let key = ObjectIdentifier(transport)
    keyBox.withLock { $0 = key }
    let alreadyClosed = state.withLock { state -> Bool in
      if state.closed { return true }
      state.transports[key] = transport
      return false
    }
    if alreadyClosed {
      transport.close()
    }
    return transport
  }

  func closeAll() {
    let transports = state.withLock { state -> [DataChannelTransport]? in
      guard !state.closed else { return nil }
      state.closed = true
      let list = Array(state.transports.values)
      state.transports.removeAll()
      return list
    }
    guard let transports else { return }
    for transport in transports { transport.close() }
    closePeer()
  }

  private func closePeer() {
    let first = state.withLock { state -> Bool in
      let wasOpen = !state.closed
      state.closed = true
      return wasOpen
    }
    pc.setCallbacks(
      onLocalDescription: nil, onIceCandidate: nil, onDataChannel: nil,
      onConnectionStateChange: nil, onIceStateChange: nil
    )
    pc.close()
    if first { onAllClosed?() }
  }
}

// MARK: - PeerOffer (Client Initiator)

/// Initiator side of a WebRTC DataChannel punch (`kettu-data` or `kettu`).
/// Creates one `PeerConnection` with STUN-only ICE servers, negotiates via `p2p.*` signaling,
/// classifies NAT failures when the punch fails, and supports opening an additional channel
/// over the established peer connection without re-running ICE.
public final class PeerOffer: Sendable {
  private struct State {
    var pc: (any PeerConnection)?
    var initialChannel: (any PeerDataChannel)?
    var shared: SharedPeerConnection?
    var hadStunServers = false
    var localCandidates: [String] = []
    var pendingRemoteCandidates: [PeerIceCandidate] = []
    var queuedLocalCandidates: [P2pMessage] = []
    var offerSent = false
    var remoteSet = false
    var remoteCandidateCount = 0
    var localCandidateCount = 0
    var settled = false
    var result: Result<DataChannelTransport, any Error>?
    var waiters: [CheckedContinuation<DataChannelTransport, any Error>] = []
    var timerTask: Task<Void, Never>?
  }

  public let id: String
  public let label: P2pChannelLabel
  private let sendMessage: @Sendable (P2pMessage) -> Void
  private let state = Mutex(State())

  public init(
    system: any PeerSystem,
    label: P2pChannelLabel = .data,
    timeout: Duration = P2PConstants.openTimeout,
    send: @escaping @Sendable (P2pMessage) -> Void
  ) {
    self.id = Self.randomAttemptId()
    self.label = label
    self.sendMessage = send

    Task { [weak self] in
      await self?.start(system: system, timeout: timeout)
    }
  }

  /// Waits until the initial DataChannel opens or the punch fails with `P2pPunchError`.
  public func waitForOpen() async throws -> DataChannelTransport {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let immediate = state.withLock { state -> Result<DataChannelTransport, any Error>? in
          if let result = state.result { return result }
          state.waiters.append(continuation)
          return nil
        }
        if let immediate {
          continuation.resume(with: immediate)
        }
      }
    } onCancel: {
      self.close()
    }
  }

  /// True while an established `PeerConnection` is open and ready to open secondary channels.
  public var isReusable: Bool {
    state.withLock { state in
      guard let shared = state.shared else { return false }
      return !shared.isClosed
    }
  }

  /// Handles an incoming `p2p.*` signaling message from the remote host.
  public func signal(_ message: P2pMessage) {
    guard message.id == id else { return }
    switch message {
    case .answer(_, let sdp):
      applyAnswer(sdp)

    case .candidate(_, let candidate, let mid):
      let immediate = state.withLock { state -> (any PeerConnection)? in
        guard !state.settled else { return nil }
        guard state.remoteCandidateCount < P2PConstants.maxCandidates else { return nil }
        state.remoteCandidateCount += 1
        let item = PeerIceCandidate(candidate: candidate, sdpMid: mid)
        if state.remoteSet, let pc = state.pc {
          return pc
        }
        state.pendingRemoteCandidates.append(item)
        return nil
      }
      if let pc = immediate {
        try? pc.addIceCandidate(PeerIceCandidate(candidate: candidate, sdpMid: mid))
      }

    case .close(_, let reason):
      fail(reason ?? .closed, notifyPeer: false)

    case .offer:
      break
    }
  }

  /// Opens an additional ordered DataChannel over this already-connected `PeerConnection`.
  public func openChannel(
    _ label: P2pChannelLabel,
    timeout: Duration = P2PConstants.openTimeout
  ) async throws -> DataChannelTransport {
    guard let shared = state.withLock({ $0.shared }), !shared.isClosed else {
      throw P2pPunchError(reason: .closed, message: "Peer connection is not open")
    }
    let channel: any PeerDataChannel
    do {
      channel = try shared.pc.createDataChannel(label: label.rawValue, ordered: true)
    } catch {
      throw P2pPunchError(reason: .iceFailed, message: "Failed to create secondary DataChannel")
    }
    if channel.isOpen {
      return shared.attach(channel)
    }
    let done = Mutex(false)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let finish: @Sendable (Result<DataChannelTransport, any Error>) -> Void = { result in
          let first = done.withLock { flag -> Bool in
            if flag { return false }
            flag = true
            return true
          }
          guard first else { return }
          channel.setCallbacks(onOpen: nil, onMessage: nil, onClose: nil, onError: nil, onBufferedAmountLow: nil)
          if case .failure = result { channel.close() }
          continuation.resume(with: result)
        }
        let timer = Task {
          try? await Task.sleep(for: timeout)
          finish(.failure(P2pPunchError(reason: .timeout, message: "Timed out opening \(label.rawValue) DataChannel")))
        }
        channel.setCallbacks(
          onOpen: {
            timer.cancel()
            finish(.success(shared.attach(channel)))
          },
          onMessage: nil,
          onClose: {
            timer.cancel()
            finish(.failure(P2pPunchError(reason: .closed, message: "Secondary \(label.rawValue) DataChannel closed")))
          },
          onError: { _ in
            timer.cancel()
            finish(
              .failure(P2pPunchError(reason: .iceFailed, message: "Secondary \(label.rawValue) DataChannel failed")))
          },
          onBufferedAmountLow: nil
        )
        if channel.isOpen {
          timer.cancel()
          finish(.success(shared.attach(channel)))
        }
      }
    } onCancel: {
      channel.close()
    }
  }

  /// Cancels an in-flight offer, or closes the established peer connection and all its channels.
  public func close() {
    let shared = state.withLock { state -> SharedPeerConnection? in
      state.settled ? state.shared : nil
    }
    if let shared {
      shared.closeAll()
    } else {
      fail(.closed, notifyPeer: true)
    }
  }

  private func start(system: any PeerSystem, timeout: Duration) async {
    let stunUrls = P2PValidation.selectStunServers(await system.stunServers())
    let alreadySettled = state.withLock { $0.settled }
    guard !alreadySettled else { return }

    let pc: any PeerConnection
    do {
      pc = try system.createPeerConnection(iceServers: stunUrls)
    } catch {
      fail(.unsupported, notifyPeer: false)
      return
    }

    let timerTask = Task { [weak self] in
      guard (try? await Task.sleep(for: timeout)) != nil, let self else { return }
      let (cands, hadStun) = self.state.withLock { ($0.localCandidates, $0.hadStunServers) }
      let reason = P2PValidation.diagnoseNatFromCandidates(cands, hadStunServers: hadStun, fallback: .timeout)
      self.fail(reason, notifyPeer: true)
    }

    let aborted = state.withLock { state -> Bool in
      if state.settled { return true }
      state.pc = pc
      state.hadStunServers = !stunUrls.isEmpty
      state.timerTask = timerTask
      return false
    }
    if aborted {
      timerTask.cancel()
      pc.close()
      return
    }

    pc.setCallbacks(
      onLocalDescription: { [weak self] desc in
        guard desc.type == .offer else { return }
        self?.handleLocalOffer(desc.sdp)
      },
      onIceCandidate: { [weak self] cand in
        self?.handleLocalCandidate(cand)
      },
      onDataChannel: nil,
      onConnectionStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.handleTransportFailure() }
      },
      onIceStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.handleTransportFailure() }
      }
    )

    let channel: any PeerDataChannel
    do {
      channel = try pc.createDataChannel(label: label.rawValue, ordered: true)
    } catch {
      fail(.iceFailed, notifyPeer: false)
      return
    }

    state.withLock { $0.initialChannel = channel }

    channel.setCallbacks(
      onOpen: { [weak self] in
        self?.handleChannelOpen()
      },
      onMessage: nil,
      onClose: { [weak self] in
        self?.fail(.closed, notifyPeer: true)
      },
      onError: { [weak self] _ in
        self?.handleTransportFailure()
      },
      onBufferedAmountLow: nil
    )

    // Trigger offer generation when the peer connection hasn't auto-negotiated already.
    if let local = pc.localDescription, local.type == .offer {
      handleLocalOffer(local.sdp)
    } else {
      try? pc.setLocalDescription(type: .offer)
    }
  }

  private func handleLocalOffer(_ sdp: String) {
    guard P2PValidation.onlyDataSection(sdp) else {
      fail(.iceFailed, notifyPeer: false)
      return
    }
    let queued = state.withLock { state -> [P2pMessage]? in
      guard !state.settled, !state.offerSent else { return nil }
      state.offerSent = true
      let list = state.queuedLocalCandidates
      state.queuedLocalCandidates.removeAll()
      return list
    }
    guard let queued else { return }
    sendMessage(.offer(id: id, sdp: sdp))
    for cand in queued {
      if state.withLock({ $0.settled }) { break }
      sendMessage(cand)
    }
  }

  private func handleLocalCandidate(_ candidate: PeerIceCandidate) {
    let line = P2PValidation.normalizeCandidateLine(candidate.candidate)
    guard !line.isEmpty, line.utf8.count <= P2PConstants.maxCandidateBytes else { return }
    let mid = candidate.sdpMid.utf8.count <= P2PConstants.maxMidLength ? candidate.sdpMid : "0"
    let msg = P2pMessage.candidate(id: id, candidate: line, mid: mid)
    let sendNow = state.withLock { state -> Bool in
      guard !state.settled else { return false }
      guard state.localCandidateCount < P2PConstants.maxCandidates else { return false }
      state.localCandidateCount += 1
      state.localCandidates.append(line)
      if state.offerSent { return true }
      state.queuedLocalCandidates.append(msg)
      return false
    }
    if sendNow { sendMessage(msg) }
  }

  private func applyAnswer(_ sdp: String) {
    guard P2PValidation.onlyDataSection(sdp) else {
      fail(.closed, notifyPeer: true)
      return
    }
    let pc = state.withLock { state -> (any PeerConnection)? in
      guard !state.settled, !state.remoteSet else { return nil }
      return state.pc
    }
    guard let pc else { return }
    do {
      try pc.setRemoteDescription(PeerSessionDescription(type: .answer, sdp: sdp))
    } catch {
      fail(.iceFailed, notifyPeer: true)
      return
    }
    let pending = state.withLock { state -> [PeerIceCandidate] in
      guard !state.settled else { return [] }
      state.remoteSet = true
      let list = state.pendingRemoteCandidates
      state.pendingRemoteCandidates.removeAll()
      return list
    }
    for cand in pending {
      if state.withLock({ $0.settled }) { break }
      try? pc.addIceCandidate(cand)
    }
  }

  private func handleChannelOpen() {
    let resolved = state.withLock {
      state -> (
        SharedPeerConnection, any PeerDataChannel, Task<Void, Never>?,
        [CheckedContinuation<DataChannelTransport, any Error>]
      )? in
      guard !state.settled, let pc = state.pc, let channel = state.initialChannel else { return nil }
      state.settled = true
      let timer = state.timerTask
      state.timerTask = nil
      let shared = SharedPeerConnection(pc: pc)
      state.shared = shared
      let waiters = state.waiters
      state.waiters.removeAll()
      return (shared, channel, timer, waiters)
    }
    guard let (shared, channel, timer, waiters) = resolved else { return }
    timer?.cancel()
    let transport = shared.attach(channel)
    state.withLock { $0.result = .success(transport) }
    for waiter in waiters { waiter.resume(returning: transport) }
  }

  private func handleTransportFailure() {
    let info = state.withLock { state -> ([String], Bool)? in
      guard !state.settled else { return nil }
      return (state.localCandidates, state.hadStunServers)
    }
    guard let (cands, hadStun) = info else { return }
    let reason = P2PValidation.diagnoseNatFromCandidates(cands, hadStunServers: hadStun, fallback: .iceFailed)
    fail(reason, notifyPeer: true)
  }

  private func fail(_ reason: P2pFailureReason, notifyPeer: Bool) {
    let error = P2pPunchError(reason: reason)
    let teardown = state.withLock {
      state -> (
        pc: (any PeerConnection)?,
        channel: (any PeerDataChannel)?,
        timer: Task<Void, Never>?,
        shouldNotify: Bool,
        waiters: [CheckedContinuation<DataChannelTransport, any Error>]
      )? in
      guard !state.settled else { return nil }
      state.settled = true
      state.result = .failure(error)
      let pc = state.pc
      let ch = state.initialChannel
      let timer = state.timerTask
      state.timerTask = nil
      let waiters = state.waiters
      state.waiters.removeAll()
      return (pc, ch, timer, notifyPeer && state.offerSent, waiters)
    }
    guard let teardown else { return }
    teardown.timer?.cancel()
    teardown.pc?.setCallbacks(
      onLocalDescription: nil, onIceCandidate: nil, onDataChannel: nil,
      onConnectionStateChange: nil, onIceStateChange: nil
    )
    teardown.channel?.setCallbacks(onOpen: nil, onMessage: nil, onClose: nil, onError: nil, onBufferedAmountLow: nil)
    if teardown.shouldNotify {
      sendMessage(.close(id: id, reason: reason))
    }
    teardown.channel?.close()
    teardown.pc?.close()
    for waiter in teardown.waiters { waiter.resume(throwing: error) }
  }

  private static func randomAttemptId() -> String {
    var bytes = [UInt8](repeating: 0, count: 16)
    _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    return bytes.map { String(format: "%02x", $0) }.joined()
  }
}

// MARK: - PeerAnswers (Host / Loopback Responder)

/// Responder side of WebRTC DataChannel signaling. Enforces SDP/candidate limits, per-device
/// sliding-window rate limiting, and single-PC dual-channel (`kettu` + `kettu-data`) acceptance.
public final class PeerAnswers: Sendable {
  private final class PendingAttempt: Sendable {
    struct Inner {
      var pendingCandidates: [PeerIceCandidate] = []
      var queuedLocalCandidates: [P2pMessage] = []
      var remoteSet = false
      var answerSent = false
      var remoteCandidateCount = 0
      var localCandidateCount = 0
      var opened = false
      var closed = false
      var shared: SharedPeerConnection?
      var timer: Task<Void, Never>?
    }
    let id: String
    let pc: any PeerConnection
    let inner = Mutex(Inner())

    init(id: String, pc: any PeerConnection) {
      self.id = id
      self.pc = pc
    }
  }

  private struct State {
    var pending: PendingAttempt?
    var offerTimestampsMs: [Int64] = []
    var closed = false
  }

  private let system: any PeerSystem
  private let sendMessage: @Sendable (P2pMessage) -> Void
  private let acceptChannel: @Sendable (DataChannelTransport, P2pChannelLabel) -> Void
  private let timeout: Duration
  private let maxOffersPerWindow: Int
  private let rateLimitWindowMs: Int64
  private let nowMs: @Sendable () -> Int64
  private let state = Mutex(State())

  public init(
    system: any PeerSystem,
    timeout: Duration = P2PConstants.openTimeout,
    maxOffersPerWindow: Int = P2PConstants.rateLimitMax,
    rateLimitWindowMs: Int = P2PConstants.rateLimitWindowMs,
    nowMs: @escaping @Sendable () -> Int64 = P2pBackoff.currentMs,
    send: @escaping @Sendable (P2pMessage) -> Void,
    accept: @escaping @Sendable (DataChannelTransport, P2pChannelLabel) -> Void
  ) {
    self.system = system
    self.timeout = timeout
    self.maxOffersPerWindow = maxOffersPerWindow
    self.rateLimitWindowMs = Int64(rateLimitWindowMs)
    self.nowMs = nowMs
    self.sendMessage = send
    self.acceptChannel = accept
  }

  public func signal(_ message: P2pMessage) {
    guard !state.withLock({ $0.closed }) else { return }
    switch message {
    case .offer(let id, let sdp):
      handleOffer(id: id, sdp: sdp)

    case .candidate(let id, let candidate, let mid):
      guard let current = state.withLock({ $0.pending }), current.id == id else { return }
      let addNow = current.inner.withLock { inner -> Bool in
        guard !inner.closed, !inner.opened, inner.remoteCandidateCount < P2PConstants.maxCandidates else {
          return false
        }
        inner.remoteCandidateCount += 1
        if inner.remoteSet { return true }
        inner.pendingCandidates.append(PeerIceCandidate(candidate: candidate, sdpMid: mid))
        return false
      }
      if addNow {
        try? current.pc.addIceCandidate(PeerIceCandidate(candidate: candidate, sdpMid: mid))
      }

    case .close(let id, _):
      guard let current = state.withLock({ $0.pending }), current.id == id else { return }
      dropPending(current, notify: false)

    case .answer:
      break
    }
  }

  public func close() {
    let pending = state.withLock { state -> PendingAttempt? in
      guard !state.closed else { return nil }
      state.closed = true
      let p = state.pending
      state.pending = nil
      return p
    }
    if let pending { dropPending(pending, notify: false) }
  }

  private func allowOfferNow() -> Bool {
    let now = nowMs()
    let cutoff = now - rateLimitWindowMs
    return state.withLock { state in
      state.offerTimestampsMs.removeAll { $0 <= cutoff }
      if state.offerTimestampsMs.count >= maxOffersPerWindow { return false }
      state.offerTimestampsMs.append(now)
      return true
    }
  }

  private func handleOffer(id: String, sdp: String) {
    guard P2PValidation.onlyDataSection(sdp) else {
      sendMessage(.close(id: id, reason: .closed))
      return
    }
    guard allowOfferNow() else {
      sendMessage(.close(id: id, reason: .rateLimited))
      return
    }
    Task { [weak self] in
      await self?.startAnswer(id: id, sdp: sdp)
    }
  }

  private func startAnswer(id: String, sdp: String) async {
    let stunUrls = P2PValidation.selectStunServers(await system.stunServers())
    guard !state.withLock({ $0.closed }) else { return }

    let pc: any PeerConnection
    do {
      pc = try system.createPeerConnection(iceServers: stunUrls)
    } catch {
      sendMessage(.close(id: id, reason: .unsupported))
      return
    }

    let attempt = PendingAttempt(id: id, pc: pc)
    let previous = state.withLock { state -> PendingAttempt? in
      if state.closed { return nil }
      let prev = state.pending
      state.pending = attempt
      return prev
    }
    if let previous { dropPending(previous, notify: false) }
    if state.withLock({ $0.closed }) {
      pc.close()
      return
    }

    let timer = Task { [weak self] in
      guard (try? await Task.sleep(for: self?.timeout ?? P2PConstants.openTimeout)) != nil else { return }
      self?.dropPending(attempt, notify: true)
    }
    attempt.inner.withLock { $0.timer = timer }

    pc.setCallbacks(
      onLocalDescription: { [weak self] desc in
        guard desc.type == .answer else { return }
        self?.handleLocalAnswer(attempt, sdp: desc.sdp)
      },
      onIceCandidate: { [weak self] cand in
        self?.handleLocalCandidate(attempt, cand: cand)
      },
      onDataChannel: { [weak self] channel in
        self?.handleIncomingChannel(attempt, channel: channel)
      },
      onConnectionStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.dropPending(attempt, notify: true) }
      },
      onIceStateChange: { [weak self] next in
        if next.isTerminalFailure { self?.dropPending(attempt, notify: true) }
      }
    )

    do {
      try pc.setRemoteDescription(PeerSessionDescription(type: .offer, sdp: sdp))
      let pending = attempt.inner.withLock { inner -> [PeerIceCandidate] in
        guard !inner.closed else { return [] }
        inner.remoteSet = true
        let list = inner.pendingCandidates
        inner.pendingCandidates.removeAll()
        return list
      }
      for cand in pending {
        if attempt.inner.withLock({ $0.closed }) { return }
        try? pc.addIceCandidate(cand)
      }
      if let local = pc.localDescription, local.type == .answer {
        handleLocalAnswer(attempt, sdp: local.sdp)
      } else {
        try? pc.setLocalDescription(type: .answer)
      }
    } catch {
      dropPending(attempt, notify: true)
    }
  }

  private func handleLocalAnswer(_ attempt: PendingAttempt, sdp: String) {
    guard P2PValidation.onlyDataSection(sdp) else {
      dropPending(attempt, notify: true)
      return
    }
    let queued = attempt.inner.withLock { inner -> [P2pMessage]? in
      guard !inner.closed, !inner.answerSent else { return nil }
      inner.answerSent = true
      let list = inner.queuedLocalCandidates
      inner.queuedLocalCandidates.removeAll()
      return list
    }
    guard let queued else { return }
    sendMessage(.answer(id: attempt.id, sdp: sdp))
    for cand in queued {
      if attempt.inner.withLock({ $0.closed || $0.opened }) { break }
      sendMessage(cand)
    }
  }

  private func handleLocalCandidate(_ attempt: PendingAttempt, cand: PeerIceCandidate) {
    let line = P2PValidation.normalizeCandidateLine(cand.candidate)
    guard !line.isEmpty, line.utf8.count <= P2PConstants.maxCandidateBytes else { return }
    let mid = cand.sdpMid.utf8.count <= P2PConstants.maxMidLength ? cand.sdpMid : "0"
    let msg = P2pMessage.candidate(id: attempt.id, candidate: line, mid: mid)
    let sendNow = attempt.inner.withLock { inner -> Bool in
      guard !inner.closed, !inner.opened, inner.localCandidateCount < P2PConstants.maxCandidates else {
        return false
      }
      inner.localCandidateCount += 1
      if inner.answerSent { return true }
      inner.queuedLocalCandidates.append(msg)
      return false
    }
    if sendNow { sendMessage(msg) }
  }

  private func handleIncomingChannel(_ attempt: PendingAttempt, channel: any PeerDataChannel) {
    guard let label = P2pChannelLabel(rawValue: channel.label) else {
      channel.close()
      return
    }
    let deliver: @Sendable () -> Void = { [weak self] in
      guard let self else {
        channel.close()
        return
      }
      let (shared, timer, clearedPending) = attempt.inner.withLock {
        inner -> (SharedPeerConnection?, Task<Void, Never>?, Bool) in
        guard !inner.closed else { return (nil, nil, false) }
        var timer: Task<Void, Never>?
        var firstOpen = false
        if !inner.opened {
          inner.opened = true
          timer = inner.timer
          inner.timer = nil
          inner.shared = SharedPeerConnection(pc: attempt.pc)
          firstOpen = true
        }
        return (inner.shared, timer, firstOpen)
      }
      timer?.cancel()
      if clearedPending {
        self.state.withLock { state in
          if state.pending === attempt { state.pending = nil }
        }
      }
      guard let shared, !shared.isClosed else {
        channel.close()
        return
      }
      let transport = shared.attach(channel)
      self.acceptChannel(transport, label)
    }

    if channel.isOpen {
      deliver()
      return
    }
    channel.setCallbacks(
      onOpen: { deliver() },
      onMessage: nil,
      onClose: {
        channel.setCallbacks(onOpen: nil, onMessage: nil, onClose: nil, onError: nil, onBufferedAmountLow: nil)
      },
      onError: { _ in
        channel.setCallbacks(onOpen: nil, onMessage: nil, onClose: nil, onError: nil, onBufferedAmountLow: nil)
      },
      onBufferedAmountLow: nil
    )
    if channel.isOpen { deliver() }
  }

  private func dropPending(_ attempt: PendingAttempt, notify: Bool) {
    let timer = attempt.inner.withLock { inner -> Task<Void, Never>? in
      guard !inner.closed, !inner.opened else { return nil }
      inner.closed = true
      let t = inner.timer
      inner.timer = nil
      return t
    }
    guard timer != nil || attempt.inner.withLock({ $0.closed && !$0.opened }) else { return }
    timer?.cancel()
    state.withLock { state in
      if state.pending === attempt { state.pending = nil }
    }
    attempt.pc.setCallbacks(
      onLocalDescription: nil, onIceCandidate: nil, onDataChannel: nil,
      onConnectionStateChange: nil, onIceStateChange: nil
    )
    if notify { sendMessage(.close(id: attempt.id, reason: nil)) }
    attempt.pc.close()
  }
}
