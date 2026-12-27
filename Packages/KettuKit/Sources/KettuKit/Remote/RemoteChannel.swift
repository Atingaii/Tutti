import Foundation
import os

/// The device's line to one host over its direct addresses and the Kettu relay: the Noise
/// handshake as the initiator, the hello and the host's welcome, then the host protocol as a
/// window's port carries it, `request` out and `response`, `error` and `event` in.
///
/// Each round tries every direct address and, for a host on the relay while this device is signed
/// in, the host's relays, all at once; the first handshake to finish carries the connection, and
/// when it drops the next round tries them all again. Each welcome replaces the host's addresses
/// and relays, which the channel keeps.
///
/// Once connected, it keeps the session on the fastest path, as the hosts' `paths.ts` ranks them by
/// measured round trips: in the foreground it tries the other paths to a finished handshake on a
/// network change, on coming back, a moment after a welcome on the relay, when the host sends new
/// addresses or regions and when the current path slows, and moves the session to one clearly
/// faster, resumed as after a drop but with no drop to show. Leaving the relay for a host that
/// keeps a standby, the relay connection stays open as the session's standby, carrying only pings,
/// and takes the session over at once when the path it moved to fails; a session that starts on
/// a path without a relay joins one. A move that gets no welcome leaves the session where it was,
/// since the system does not say when local network access is denied.
///
/// A channel made from a known host connects with Noise IK. One made from a pairing code pairs on
/// its first connection: Noise IKpsk1 with the code's secret, a hello that adds the device's name
/// and model, and the welcome once the host's owner adds the device. From then on it is that
/// host's channel, and every later connection is IK.
///
/// It connects once `messages()` or `pair()` is first called. In the foreground it reconnects with
/// backoff whenever the connection drops; in the background it waits for the foreground. A drop in
/// the background or just after coming back, which the host keeps the session through, stays out of
/// sight for a moment: the state stays connected while the session resumes, as when it moves, and
/// shows as reconnecting only when it takes longer or a round fails. Requests
/// made while it connects wait for the connection, as a window's do; those in flight when it drops
/// fail with `host_restarted`, unless the host keeps the device session.
///
/// A host of version 2 keeps the device session for a while after a drop: the channel counts and
/// acknowledges what the host sends, names its count and the welcome's token in the next hello,
/// keeps what is in flight, and sends again the requests the host did not read. From version 3 it
/// pings a host it has not heard from for a while, and ends a connection that stays silent after
/// a ping, as when the host hangs or its computer sleeps, so the next one resumes the session.
///
/// Binary values go as byte streams: a request's `JSONValue.bytes` are uploaded first, each named
/// in its place as `{"$stream": id}`, and a result's `{"$stream": id, "size": n}` are read from
/// the streams that follow it before the request resolves.
public actor RemoteChannel: HostChannel {
  public typealias Connect = @Sendable (DirectAddress) async throws -> any Transport

  /// How this device reaches hosts through the Kettu relay.
  public struct RelayAccess: Sendable {
    /// The main relay's origin, asked for every host on the relay. The token goes only to relays
    /// `Relay.isTrusted` takes under it and to the regions of a verified list, whatever a code or
    /// a host names.
    public var main: String
    /// What this device gives the relays, or nil while it is signed in to no account. `refused`
    /// is the token a relay just refused, which is refreshed rather than given again.
    public var token: @Sendable (_ refused: String?) async -> String?
    /// Opens a socket to a relay, through the pin of a region at an IP address.
    public var open: @Sendable (URL, _ pin: String?) throws -> any RelaySocket
    /// The relay regions: the host's ranked by the whole path, and this device's fastest told to
    /// it. Without them, the relays a welcome names in their order.
    public var regions: RelayRegionService?
    /// How long a relay has to join before the next one is asked too.
    public var stagger: Duration = Relay.stagger
    /// Whether this device may use the relay now; off, it reaches hosts directly alone, as on
    /// the user's own network or VPN.
    public var allowed: @Sendable () -> Bool

    public init(
      main: String = Relay.main, token: @escaping @Sendable (_ refused: String?) async -> String?,
      regions: RelayRegionService? = nil, allowed: @escaping @Sendable () -> Bool = { true },
      open: @escaping @Sendable (URL, _ pin: String?) throws -> any RelaySocket = {
        URLSessionRelaySocket(url: $0, pin: $1)
      }
    ) {
      self.main = main
      self.token = token
      self.regions = regions
      self.allowed = allowed
      self.open = open
    }
  }

  /// Snapshot of connection parameters needed by `ClientDataLane` to dial an independent `role: "data"` lane.
  public struct DataLaneContext: Sendable {
    public let host: KnownHost
    public let client: ClientInfo
    public let deviceKey: @Sendable () throws -> NoiseKeyPair
    public let addresses: [DirectAddress]
    public let connect: Connect
    public let relay: RelayAccess?
    public let ownRelay: RelayEndpoint?
    /// All enabled self-hosted relays for this host in priority order (`sendsToken: false`).
    public let ownRelays: [RelayEndpoint]
    /// Relays permitted for Remote Desktop Data Lanes (self-hosted and paid Official Relay Pro
    /// ONLY; strictly excludes Community Sponsored Pool and primary fallback main relay).
    public let allowedRdRelays: [RelayEndpoint]
    /// Effective relay dialing mode for permitted Remote Desktop relays.
    public let rdRelayMode: RelayRoutingMode
    public let currentReach: HostReach?
    public let isOnOfficialRelay: Bool
    /// Whether the Control Lane is currently on a relay tier blocked for Remote Desktop
    /// (Community Sponsored Pool or primary fallback main relay). False on direct, self-hosted,
    /// and paid Official Relay (Pro).
    public let isOnBlockedRdRelay: Bool
    public let hostFeatures: Set<String>
    public let hasLocalPeers: Bool
    public let isConnected: Bool

    public var supportsDataLane: Bool { hostFeatures.contains(dataLaneFeature) }
    public var supportsP2p: Bool {
      hasLocalPeers && (hostFeatures.contains(P2PConstants.dataFeature) || hostFeatures.contains(P2PConstants.feature))
    }
  }

  /// One round's way to the host through the relay.
  private typealias RelayRoute = @Sendable () async throws -> (any Transport, HostReach)

  public struct Timing: Sendable {
    /// How long one round may take, from trying the addresses to the host's welcome. While
    /// pairing it covers only the handshake, since the host's owner may take a while to answer.
    public var attempt: Duration = .seconds(10)
    /// How long pairing keeps trying the code's addresses before no handshake means unreachable.
    public var pairing: Duration = .seconds(15)
    /// How long a dropped connection shows as reconnecting before it shows as unreachable.
    public var reconnecting: Duration = .seconds(5)
    /// The wait after the first failed round, doubled after each one up to `maxBackoff`.
    public var backoff: Duration = .seconds(1)
    public var maxBackoff: Duration = .seconds(30)
    /// How long a host of version 2 keeps the device session after its connection drops.
    public var resume: Duration = .seconds(60)
    /// The same for a drop while the app is in the background, as the hosts keep it from then on.
    public var backgroundResume: Duration = .seconds(300)
    /// How long an acknowledgement waits for more messages to cover.
    public var ack: Duration = .milliseconds(20)
    /// How long a connection to a host of version 3 hears nothing before the channel pings.
    public var quiet: Duration = .seconds(10)
    /// How long the channel then waits for anything before it ends the connection.
    public var answer: Duration = .seconds(5)
    /// The same two while a request waits for its answer on a direct path, so a connection that
    /// stalled under it is noticed within seconds.
    public var waitingQuiet: Duration = .seconds(2)
    public var waitingAnswer: Duration = .seconds(3)
    /// Two-tier waiting-for-request-answer keepalive on relay sessions: ping after 3s quiet,
    /// trigger a non-destructive background path compare at +2s (5s total), and hard disconnect at
    /// +6s (9s total).
    public var relayWaitingQuiet: Duration = .seconds(3)
    public var relayWaitingEarlyCompare: Duration = .seconds(2)
    public var relayWaitingAnswer: Duration = .seconds(6)
    /// How long a host of version 3 hears nothing from the device before it gives the connection
    /// up: its quiet spell, 15 s, and the answer it then waits for.
    public var hostSilence: Duration = .seconds(20)
    /// How long after a welcome on the relay, or the host's new addresses or regions, the paths are
    /// compared.
    public var compareAfter: Duration = .seconds(3)
    /// 仅因单次慢 ping 触发路径比较时距离上次比较的最小间隔（默认 2 分钟，见 ios#330）。
    public var slowCompareGap: Duration = CompareSchedule.slowCompareGap
    /// How long a path tried beside the session's has to finish its handshake.
    public var probe: Duration = .seconds(4)
    /// How long the standby has to answer its promotion with a welcome.
    public var promote: Duration = .seconds(5)
    /// How long after a standby ended another is joined.
    public var rejoin: Duration = .seconds(10)
    /// How long a drop after coming back to the foreground, or one in the background, stays out of
    /// sight while the session resumes, counted from the later of the two.
    public var returning: Duration = .seconds(2)
    /// Anti-flap cooldown before failing back to a recovered higher-priority relay tier in
    /// priority routing mode (default 60 seconds).
    public var failbackCooldown: Duration = .seconds(60)

    public init() {}
  }

  private struct Session: Sendable {
    let transport: any Transport
    var channel: NoiseChannel
    /// The route this connection reached the host by.
    var reach: HostReach
    /// The protocol version of the welcome.
    var version = 1
    /// What the welcome offers.
    var features: Set<String> = []
    /// How long its handshake took, for a connection a round opened.
    var handshake: Duration?

    /// The address this connection reached the host at, when it is a direct one.
    var address: DirectAddress? {
      if case .direct(let address) = reach { address } else { nil }
    }
  }

  /// How a connection ended.
  private enum Ending {
    case dropped
    /// The host said it closes, for a reason this side may not know yet; the session ends with it.
    case closing(ClosingReason?)
    /// Another connection took the session over; `held` came on this one meanwhile, unread.
    case moved(held: Data?)
    /// After a move that got no welcome, the host welcomed the session back on this connection.
    case reclaimed(Welcome)

    var isClosing: Bool {
      if case .closing = self { true } else { false }
    }
  }

  private enum Attempt: Sendable {
    case welcomed(Session, Welcome)
    case closing(ClosingReason)
    /// No handshake finished; `relay` says why the relay did not reach the host.
    case failed(relay: RelayProblem?)
    /// The host took the connection, then dropped it without answering the handshake.
    case refused
    /// The handshake finished, but the connection ended without a welcome.
    case lost
  }

  /// The first connection of a channel made from a pairing code, until the host's welcome.
  private struct Pairing {
    let secret: Data
    let device: PairingDevice
    /// The code's addresses, kept for the host when its welcome lists none.
    let addresses: [DirectAddress]
    /// The code's relay, kept for the host when its welcome names none.
    let relay: HostRelay?
    var deadline: ContinuousClock.Instant?
    var waiter: CheckedContinuation<KnownHost, any Error>?
    var confirming: (@Sendable (String) -> Void)?
  }

  /// A connection the host welcomed in place of the session's, with the resume it answered.
  private struct Move {
    let session: Session
    let welcome: Welcome
    let resume: ResumeRequest?
  }

  /// A connection past its handshake, not yet greeted, and how long the handshake took.
  private struct Opened: Sendable {
    let transport: any Transport
    let ciphers: NoiseTransportCiphers
    let handshakeHash: Data
    let reach: HostReach
    let rtt: Duration
  }

  /// A path to try beside the session's.
  private struct Candidate: Sendable {
    let open: @Sendable () async throws -> (any Transport, HostReach)
  }

  /// Outcome of probing one candidate path to a finished Noise handshake.
  private enum ProbeResult: Sendable {
    case opened(Opened)
    case failed(reach: HostReach?)
  }

  /// The host dropped the handshake before answering it.
  private struct Refused: Error {}

  /// No route finished a handshake; `relay` says why the relay did not reach the host.
  private struct Missed: Error {
    var relay: RelayProblem?
  }

  /// A request from `request(_:_:)`, until it settles.
  private struct Call {
    let method: String
    let params: JSONValue
    let pending: Pending
    /// Said among the messages where its answer starts, for a caller that asked for its place.
    var mark: UUID?
    let asked = ContinuousClock.now
    /// The connection it went out on; nil while it waits for one.
    var connection: Int?
    /// The request itself went out, after its uploads ended.
    var posted = false
    /// Its request's id on the session, once it went out.
    var wire: Int?
    /// The task that made it gave it up; its result's streams go once they come.
    var cancelled = false
    /// Its uploads, given up when it ends before its request goes out.
    var uploads: [UInt32] = []
    /// Its result while the streams it names come in, and what has come in.
    var result: JSONValue?
    var waiting: Set<UInt32> = []
    var received: [UInt32: Data] = [:]
  }

  /// 接收中的字节流种类：常规结果中的二进制占位字段流，或整条大 JSON 回答流（`response.stream`）。
  private enum DownloadKind {
    case field
    case response(deflated: Bool)
  }

  /// A stream of a result on its way. `size` is nil for unknown-length streams (e.g. live ZIP archives).
  private struct Download {
    let call: Int
    let size: Int?
    var kind: DownloadKind = .field
    var data = Data()
  }

  /// Upper bound for unknown-length streams over Control Lane (512 MiB) to guard device memory.
  static let maxUnknownStreamBytes = 512 * 1024 * 1024

  /// The data of a bytes message that fills one frame, as the hosts send their streams.
  static let bytesPerFrame = NoiseChannel.maxPayload - 4
  /// What the transport may hold before an upload waits for it, as the hosts' streams wait.
  static let highWater = 256 * 1024
  /// Messages received before they are acknowledged at once rather than a moment later.
  static let ackEvery = 32
  /// Stream bytes received before they are acknowledged at once.
  static let ackBytes = 256 * 1024
  /// How often a host that only turned this account away is tried again, as the desktop does.
  static let refusedRetry = Duration.seconds(10 * 60)

  private typealias Pending = CheckedContinuation<JSONValue, any Error>

  /// The host as this channel last heard of it, its addresses included.
  public private(set) var host: KnownHost
  /// 最近一次 `welcome` 中与 daemon 账号挂载相关的状态快照。
  public private(set) var latestAttachSnapshot: DaemonAttachSnapshot?
  private let client: ClientInfo
  /// The Kettu account this device is signed in to now, read for each hello.
  private let account: @Sendable () -> String?
  /// The account the last hello named.
  private var sentAccount: String?
  private let deviceKey: @Sendable () throws -> NoiseKeyPair
  private let store: KnownHostStore?
  private let connect: Connect
  private let relay: RelayAccess?
  private let peers: (any PeerSystem)?
  private let timing: Timing

  private let stream: AsyncStream<ChannelMessage>
  private let continuation: AsyncStream<ChannelMessage>.Continuation
  private var runner: Task<Void, Never>?
  private var state: ConnectionState = .connecting
  private var foreground = true
  private var stopped = false
  /// A closing reason that does not reconnect ended the channel.
  private var ended = false
  private var failures = 0
  private var session: Session?
  /// Counts connections, so an upload stops once its connection ends.
  private var connection = 0
  /// Rising on the session in the order the requests go, so the host's last one read says which
  /// went before it; the stream ids rise on it too.
  private var nextId = 1
  private var nextStream: UInt32 = 1
  /// The token of the last welcome, while the host keeps the session for the next hello to resume.
  private var resumeToken: String?
  /// The host's messages received on the session, JSON and stream bytes alike.
  private var received = 0
  private var unacked = 0
  private var unackedBytes = 0
  private var ackTimer: Task<Void, Never>?
  /// When the host stops keeping the session, while the channel cannot reach it.
  private var keptUntil: ContinuousClock.Instant?
  private var keptTimer: Task<Void, Never>?
  /// A round is under way; its welcome says whether a kept session went on.
  private var attempting = false
  /// True when `reconnect()` cancelled an in-flight dial attempt so the loop redials immediately
  /// without sleeping or accepting a stale resumed session.
  private var forceRedial = false
  /// 当前尚未进入配对确认阶段的拨号任务；切网时若无活跃连接可立刻取消旧网拨号并重拨。
  private var activeAttempt: Task<Attempt, any Error>?
  /// 是否处于仅蜂窝网络（无 Wi-Fi/有线且无 VPN）；开启时跳过局域网私有 IPv4 与 ULA IPv6 直连地址。
  private var cellularOnly = false
  /// When the connection last carried anything from the host.
  private var heardAt = ContinuousClock.now
  /// When this side last sent anything on the connection, which the host last heard from it.
  private var sentAt = ContinuousClock.now
  /// When the app last came back to the foreground.
  private var cameForwardAt: ContinuousClock.Instant?
  /// A drop the screens are not shown yet, while the session resumes.
  private var quiet = false
  private var quietTimer: Task<Void, Never>?
  private var keepalive: Task<Void, Never>?
  /// When the keepalive next checks the connection.
  private var aliveDue: ContinuousClock.Instant?
  /// When the keepalive pinged, until anything is heard after it.
  private var pingedAt: ContinuousClock.Instant?
  /// How long the in-flight ping waits before closing the connection (tightened to `waitingAnswer`
  /// on quick network-change verification).
  private var pingAnswerLimit: Duration?
  /// Optional delay after an in-flight waiting relay ping before running an early path compare.
  private var pingEarlyCompareLimit: Duration?
  /// Whether the in-flight ping already fired its one-shot early path compare.
  private var pingEarlyCompared = false
  /// When the current waiting-for-request-answer burst began.
  private var waitingSince: ContinuousClock.Instant?
  /// Connection id that requested an early path compare while a waiting relay ping was pending.
  private var earlyCompareConnection: Int?
  /// Requests until they settle, by an id of the channel's own; the queued ones wait to connect.
  private var calls: [Int: Call] = [:]
  private var nextCall = 1
  private var queued: [Int] = []
  /// How many calls of each batch of `requests(_:)` have come so far, by the batch's first id.
  private var holding: [Int: Int] = [:]
  /// The calls on the connection, by their requests' ids there.
  private var inFlight: [Int: Int] = [:]
  /// Uploads the host may still give up, to their calls.
  private var uploads: [UInt32: Int] = [:]
  private var downloads: [UInt32: Download] = [:]
  private var sleeping: CheckedContinuation<Void, Never>?
  private var sleepTimer: Task<Void, Never>?
  /// When a host folded only for turning this account away was last tried.
  private var refusedTriedAt: ContinuousClock.Instant?
  private var reconnectingTimer: Task<Void, Never>?
  private var pairing: Pairing?
  /// How pairing ended, for a `pair()` that comes after.
  private var paired: Result<KnownHost, any Error>?
  /// Why the relay did not reach the host on the last round that reached it by no route.
  private var missed: RelayProblem?
  /// What the channel last said of how it reaches the host.
  private var reach: HostReach?
  /// When the last connection ended, which a host offline is shown since.
  private var lastOnline: Date?
  /// From the hello of a connection taking the session over until it is welcomed or not; meanwhile
  /// what the session's connection brings waits unread, in `serve()` until `moveWaiter` lets it go.
  private var moving = false
  private var moveWaiter: CheckedContinuation<Void, Never>?
  /// The connection the session moved to, for the run loop to go on on.
  private var moved: Move?
  /// Whether the connection the session moved from becomes its standby.
  private var keepAside = false
  /// After a move that got no welcome, until the host welcomes the session back on its connection;
  /// what comes before that welcome comes again after it.
  private var reclaiming = false
  private var reclaimed: ResumeRequest?
  /// While the standby takes the session over after its path failed; requests wait for it.
  private var promoting = false
  /// The standby/aside connection currently being promoted, so `reconnect()` or `stop()` can abort it.
  private var promotingAside: AsideConnection?
  /// Each path's round trips and failures, which moving to the fastest goes by.
  private var times = PathTimes()
  /// 慢 ping 路径比较冷却调度器（防止抖动网络反复重握手，主动事件零等待）。
  private var compareSchedule: CompareSchedule
  private var comparing = false
  private var comparePending = false
  private var compareTimer: Task<Void, Never>?
  private var compareAt: ContinuousClock.Instant?
  /// Timestamp of the latest connect or route move, for 60s anti-flap priority failback.
  private var lastMoveAt: ContinuousClock.Instant = .now
  /// Scheduled timer to probe higher-priority relay tiers once `timing.failbackCooldown` elapses.
  private var failbackTimer: Task<Void, Never>?
  /// When the last ping on the connection went, until its answer, which times the path.
  private var pingSentAt: ContinuousClock.Instant?
  /// The relay connection a move left, until the host makes it the standby or it ends.
  private var aside: AsideConnection?
  /// The relay connection kept beside a session on a path without one, once the host took it.
  private var standby: AsideConnection?
  private var joining = false
  /// Monotonic identifier for the active `joinStandby` attempt so cancelling it does not clear a replacement join.
  private var standbyJoinId = 0
  /// The in-flight dial + handshake task for `joinStandby`, cancelled when relay access or account changes.
  private var standbyJoinTask: Task<Opened, any Error>?
  /// Monotonic epoch bumped whenever relay access, account, route preference, or host relay metadata changes.
  private var standbyJoinEpoch = 0
  private var joinTimer: Task<Void, Never>?
  /// Follows the relay regions, so the host hears of this device's fastest once they change.
  private var regionWatch: Task<Void, Never>?
  /// The `relay.prefer` sent on this connection, sent again only once it changes.
  private var sentPrefer: JSONValue?
  /// Active outbound P2P signaling offers keyed by attempt id.
  private var p2pOffers: [String: PeerOffer] = [:]
  /// Reusable established PeerConnection for single-PC dual-channel sharing.
  private var activePeer: PeerOffer?
  /// Exponential backoff after failed P2P punches (15s -> 30s -> 60s -> 120s).
  private var p2pBackoff = P2pBackoff()

  /// - Parameters:
  ///   - deviceKey: the device's key, read for each connection, so it is made on first use.
  ///   - store: where the host's name, addresses and relays are kept once a welcome changes them.
  ///   - relay: how to reach hosts through the Kettu relay; without it, only directly.
  ///   - account: the Kettu account this device is signed in to now, which each hello names; a
  ///     host of another account is not dialed until it changes.
  public init(
    host: KnownHost, client: ClientInfo, deviceKey: @escaping @Sendable () throws -> NoiseKeyPair,
    store: KnownHostStore? = nil, relay: RelayAccess? = nil, account: @escaping @Sendable () -> String? = { nil },
    timing: Timing = Timing(), cellularOnly: Bool = false, peers: (any PeerSystem)? = nil,
    connect: @escaping Connect = { try await TCPTransport.connect(to: $0) }
  ) {
    self.init(
      host: host, pairing: nil, client: client, deviceKey: deviceKey, store: store, relay: relay, account: account,
      timing: timing, cellularOnly: cellularOnly, peers: peers, connect: connect)
  }

  /// A channel that pairs with the host of `code` on its first connection; `pair()` follows it.
  /// - Parameters:
  ///   - device: the name and model the host's owner sees before adding the device.
  ///   - store: where the host is kept once it welcomes the device, replacing one with its key.
  public init(
    pairing code: PairingCode, device: PairingDevice, client: ClientInfo,
    deviceKey: @escaping @Sendable () throws -> NoiseKeyPair, store: KnownHostStore? = nil,
    relay: RelayAccess? = nil, account: @escaping @Sendable () -> String? = { nil }, timing: Timing = Timing(),
    cellularOnly: Bool = false, peers: (any PeerSystem)? = nil,
    connect: @escaping Connect = { try await TCPTransport.connect(to: $0) }
  ) {
    self.init(
      host: KnownHost(name: "", publicKey: code.hostKey, addresses: code.addresses, relay: code.relay),
      pairing: Pairing(secret: code.secret, device: device, addresses: code.addresses, relay: code.relay),
      client: client, deviceKey: deviceKey, store: store, relay: relay, account: account, timing: timing,
      cellularOnly: cellularOnly, peers: peers, connect: connect)
  }

  private init(
    host: KnownHost, pairing: Pairing?, client: ClientInfo, deviceKey: @escaping @Sendable () throws -> NoiseKeyPair,
    store: KnownHostStore?, relay: RelayAccess?, account: @escaping @Sendable () -> String?, timing: Timing,
    cellularOnly: Bool, peers: (any PeerSystem)?, connect: @escaping Connect
  ) {
    self.host = host
    self.pairing = pairing
    self.client = client
    self.account = account
    self.deviceKey = deviceKey
    self.store = store
    self.relay = relay
    self.peers = peers
    self.timing = timing
    self.cellularOnly = cellularOnly
    self.compareSchedule = CompareSchedule(slowGap: timing.slowCompareGap)
    self.connect = connect
    (stream, continuation) = AsyncStream.makeStream()
  }

  public nonisolated func messages() -> AsyncStream<ChannelMessage> {
    Task { await start() }
    return stream
  }

  public func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await asked(method, params, mark: nil)
  }

  public func request(_ method: String, _ params: JSONValue, mark: UUID) async throws
    -> (result: JSONValue, marked: Bool)
  {
    (try await asked(method, params, mark: mark), true)
  }

  private func asked(_ method: String, _ params: JSONValue, mark: UUID?) async throws -> JSONValue {
    guard !stopped, !ended, state == .connecting || state == .reconnecting || session != nil || quiet || promoting
    else {
      throw Self.offline
    }
    let id = nextCall
    nextCall += 1
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { pending in
        calls[id] = Call(method: method, params: params, pending: pending, mark: mark)
        if session != nil && !holdsRequests { send(id) } else { queued.append(id) }
      }
    } onCancel: {
      Task { await self.cancel(id) }
    }
  }

  public func requests(_ list: [(method: String, params: JSONValue)]) async -> [Result<JSONValue, any Error>] {
    guard !list.isEmpty else { return [] }
    guard !stopped, !ended, state == .connecting || state == .reconnecting || session != nil || quiet || promoting
    else {
      return list.map { _ in .failure(Self.offline) }
    }
    let first = nextCall
    nextCall += list.count
    return await withTaskGroup(of: (Int, Result<JSONValue, any Error>).self) { group in
      for (offset, call) in list.enumerated() {
        group.addTask {
          do {
            return (offset, .success(try await self.held(first + offset, call, batch: first, of: list.count)))
          } catch {
            return (offset, .failure(error))
          }
        }
      }
      var results = [Result<JSONValue, any Error>?](repeating: nil, count: list.count)
      for await (offset, result) in group { results[offset] = result }
      return results.map { $0 ?? .failure(Self.offline) }
    }
  }

  /// One call of `requests(_:)`. Its task may come after a later one's, so each waits until the
  /// whole batch has its calls, and the last to come sends them all in order.
  private func held(_ id: Int, _ call: (method: String, params: JSONValue), batch: Int, of count: Int) async throws
    -> JSONValue
  {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { pending in
        calls[id] = Call(method: call.method, params: call.params, pending: pending)
        holding[batch, default: 0] += 1
        guard holding[batch] == count else { return }
        holding[batch] = nil
        for each in batch..<(batch + count) where calls[each] != nil {
          if session != nil && !holdsRequests { send(each) } else { queued.append(each) }
        }
      }
    } onCancel: {
      Task { await self.cancel(id) }
    }
  }

  /// Whether the app is in the foreground, where a dropped connection is made again at once and
  /// the paths are compared on coming back.
  public func setForeground(_ foreground: Bool) {
    guard self.foreground != foreground else { return }
    self.foreground = foreground
    guard foreground else {
      closeP2pConnections()
      return sendPace()
    }
    cameForwardAt = .now
    failures = 0
    p2pBackoff.reset()
    if let session, session.version >= keepaliveVersion, ContinuousClock.now - sentAt >= timing.hostSilence {
      // The host gave the connection up while the app was away, whatever the socket says; the
      // session it keeps resumes on the next one.
      Logger.remote.info("Back after the host stopped waiting; reconnecting at once")
      session.transport.close()
    } else {
      sendPace()
      compareSoon(.zero)
      Task { await joinStandby() }
    }
    if quiet { showQuietDrop() }
    wake()
  }

  /// 更新当前是否处于仅蜂窝网络状态（不触发重连，供首次启动同步系统网络路径状态）。
  public func setCellularOnly(_ cellularOnly: Bool) {
    self.cellularOnly = cellularOnly
  }

  /// 设备网络变化（切换 Wi-Fi / 蜂窝 / 开关 VPN）：
  /// 1. 立即用等回答短计时（2 秒发 ping，再 3 秒无回即放下）验证待命与现存连接；
  /// 2. 不等待验证超时，立刻零等待并行比较候选路径或取消旧网拨号立即重拨；
  /// 3. 若当前处于仅蜂窝网络，自动跳过局域网私有 IPv4 / ULA IPv6 直连地址。
  public func networkChanged(cellularOnly: Bool? = nil) {
    if let cellularOnly { self.cellularOnly = cellularOnly }
    guard !stopped, !ended else { return }
    p2pBackoff.reset()
    aside?.verify(quiet: timing.waitingQuiet, answer: timing.waitingAnswer)
    standby?.verify(quiet: timing.waitingQuiet, answer: timing.waitingAnswer)
    guard let session else {
      // 当前无活跃连接时，取消可能卡在旧网络接口上的拨号并立即重拨
      activeAttempt?.cancel()
      return retry()
    }
    if session.version >= keepaliveVersion { pingNow(quick: true) }
    compareSoon(compareSchedule.immediateDelay())
  }

  /// Compares the paths to the host now, and moves the session when another is clearly faster.
  public func comparePaths() async {
    compareTimer?.cancel()
    await compareNow()
  }

  /// Whether a connection beside the session's is its standby now.
  var hasStandby: Bool { standby?.isStanding == true }

  /// Pairs with the host of the code the channel was made from, and returns the host as it is kept
  /// once the host welcomes this device; the channel then goes on as that host's. `confirming`
  /// runs once the IKpsk1 handshake finishes and the host is asking its owner, receiving the
  /// deterministic 6-digit out-of-band verification code derived from the handshake hash. It throws
  /// `PairingError`, or `CancellationError` once cancelled or stopped, which closes the connection
  /// and frees the code for another try. On a channel made from a known host it returns that host.
  public func pair(confirming: @escaping @Sendable (_ verificationCode: String) -> Void = { _ in }) async throws
    -> KnownHost
  {
    if let paired { return try paired.get() }
    guard pairing != nil else { return host }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<KnownHost, any Error>) in
        guard pairing != nil, !stopped else { return waiter.resume(throwing: CancellationError()) }
        pairing?.waiter = waiter
        pairing?.confirming = confirming
        start()
      }
    } onCancel: {
      Task { await self.stop() }
    }
  }

  /// When the owner turned the Kettu relay on/off or changed network; kept own-relay connections
  /// stay undisturbed while Kettu-relay sessions are re-evaluated or ended.
  public func relayChanged() {
    guard !stopped, !ended else { return }
    guard relay?.allowed() == false else { return networkChanged() }
    cancelStandbyJoin()
    if onKettuRelay(aside?.reach) {
      aside?.close()
      aside = nil
    }
    if onKettuRelay(standby?.reach) {
      standby?.close()
      standby = nil
    }
    if onKettuRelay(session?.reach) {
      session?.transport.close()
    } else if standby == nil, session?.reach.isRelay == false {
      // Allow re-joining an owner-hosted standby while on a direct path when Kettu relay goes off.
      Task { await joinStandby() }
    }
  }

  /// Updates this host's per-host relay route preference (`auto`, `own`, or `official`), persists
  /// it to the known-host store, and re-evaluates active or standby connections.
  public func setRelayRoutePreference(_ preference: RelayRoutePreference) async {
    guard host.relayRoutePreference != preference else { return }
    host.relayRoutePreference = preference
    cancelStandbyJoin()
    // Explicit user route changes take effect immediately rather than waiting for anti-flap failback.
    lastMoveAt = .now - timing.failbackCooldown
    clearFailbackTimer()
    keep()
    continuation.yield(.host(host))
    guard !stopped, !ended else { return }
    if session == nil {
      activeAttempt?.cancel()
      retry()
    } else {
      await preferenceChanged()
    }
  }

  /// Updates stored official relay metadata from same-account discovery when this host is offline
  /// or disconnected, preserving any owner-hosted relay, seeds verified regional endpoints, and
  /// wakes the channel to reconnect immediately.
  @discardableResult
  public func healDiscoveredRelay(from discovered: AccountHost, main: String? = nil) async -> Bool {
    guard !stopped, !ended, !host.wasRemoved, pairing == nil, session == nil else { return false }
    guard discovered.publicKey == host.publicKey, Relay.isHostId(discovered.relayId) else { return false }
    let signedIn = account()
    if host.belongsElsewhere(signedIn: signedIn) && !host.onlyRefused(signedIn: signedIn) {
      return false
    }
    let effectiveMain = main ?? relay?.main ?? Relay.main
    let endpoints =
      discovered.relayEndpoints.isEmpty
      ? discovered.relays.map { RelayEndpoint(origin: $0) }
      : discovered.relayEndpoints
    var trustedUrls: [String] = []
    for endpoint in endpoints {
      if let origin = Relay.origin(of: endpoint.origin), Relay.isTrusted(origin, main: effectiveMain),
        !trustedUrls.contains(origin)
      {
        trustedUrls.append(origin)
      }
    }
    if trustedUrls.isEmpty {
      trustedUrls = [effectiveMain]
    }
    let knownOfficial = await relay?.regions?.officialOrigins() ?? []
    let preservedOwns = host.relay?.ownEndpoints(main: effectiveMain, officialOrigins: knownOfficial) ?? []
    let nextRelay = HostRelay(
      id: discovered.relayId,
      urls: trustedUrls,
      pin: nil,
      own: preservedOwns.first,
      owns: preservedOwns.isEmpty ? nil : preservedOwns,
      groups: host.relay?.groups,
      policy: host.relay?.policy)
    var updated = false
    if host.relay != nextRelay {
      host.relay = nextRelay
      updated = true
    }
    if let firstTrusted = trustedUrls.first, host.lastRelay != firstTrusted {
      host.lastRelay = firstTrusted
      updated = true
    }
    if host.onlyRefused(signedIn: signedIn) {
      host.refusedAccount = nil
      updated = true
    }
    if updated {
      keep()
      continuation.yield(.host(host))
    }
    if let regions = relay?.regions {
      await regions.seedDiscoveredHost(host.id, endpoints: endpoints)
    }
    failures = 0
    activeAttempt?.cancel()
    wake()
    return true
  }

  /// Tries to connect at once rather than at the end of the wait after a failed round, as once this
  /// device signed in to the account the relay needs.
  public func retry() {
    guard !stopped, !ended, session == nil else { return }
    failures = 0
    wake()
  }

  /// Recovers an unreachable host immediately: when no active session is held, behaves like
  /// `retry()`; when a live or half-open transport session (or quiet/promoting handoff) is still
  /// held, tears it down along with its resumable device session so the run loop dials a fresh
  /// non-resumed connection at once (transitioning `.reconnecting` -> `.connected`).
  public func reconnect() {
    guard !stopped, !ended else { return }
    failures = 0
    if session != nil || moved != nil || quiet || promoting || state == .connected {
      if session != nil { lastOnline = .now }
      forceRedial = attempting
      endQuiet(showing: false)
      compareTimer?.cancel()
      compareTimer = nil
      compareAt = nil
      clearFailbackTimer()
      moved?.session.transport.close()
      moved = nil
      promotingAside?.close()
      promotingAside = nil
      closeAsides()
      closeP2pConnections()
      endSession()
      closeConnection()
      endMoving()
      activeAttempt?.cancel()
      setState(.reconnecting)
      wake()
      return
    }
    wake()
  }

  /// The device signed in, out or to another account: any active or standby official Kettu relay
  /// connection ends immediately on sign-out or account switch while direct and owner-hosted relay
  /// connections remain undisturbed; hosts of another account wait and hosts this account may reach
  /// are tried again at once.
  public func accountChanged() {
    guard !stopped, !ended else { return }
    let signedIn = account()
    let mustDropOfficial = signedIn == nil || signedIn != sentAccount
    let belongsElsewhere = host.belongsElsewhere(signedIn: signedIn)
    var closedOfficialStandby = false
    var cancelledStandbyJoin = false
    if mustDropOfficial || belongsElsewhere {
      if joining { cancelledStandbyJoin = true }
      cancelStandbyJoin()
    }
    if mustDropOfficial {
      if onKettuRelay(aside?.reach) {
        aside?.close()
        aside = nil
      }
      if onKettuRelay(standby?.reach) {
        standby?.close()
        standby = nil
        closedOfficialStandby = true
      }
    }
    if session != nil {
      // End the connection if the host belongs to another account or is using the official Kettu
      // relay under a signed-out or switched account; direct and own-relay sessions stay up.
      if belongsElsewhere || (mustDropOfficial && onKettuRelay(session?.reach)) {
        session?.transport.close()
      } else if closedOfficialStandby || cancelledStandbyJoin, standby == nil, session?.reach.isRelay == false {
        Task { await joinStandby() }
      }
      return
    }
    failures = 0
    wake()
  }

  /// Asks the host to call this device `name`, cleaned up as the hosts do; the host answers with
  /// `deviceName` on every channel of this device.
  public func rename(_ name: String) throws {
    guard let name = normalizedDeviceName(name) else {
      throw HostRequestError(code: "invalid_params", message: Self.text("The name is empty."))
    }
    guard session != nil else { throw Self.offline }
    do {
      for frame in try session!.channel.seal(.json(["type": "rename", "name": .string(name)])) {
        try session!.transport.send(frame)
      }
    } catch {
      session?.transport.close()
      throw Self.dropped
    }
  }

  /// Ends the connection for good, as when the host is removed from the device.
  public func stop() {
    guard !stopped else { return }
    stopped = true
    if let waiter = pairing?.waiter {
      paired = .failure(CancellationError())
      pairing = nil
      waiter.resume(throwing: CancellationError())
    }
    runner?.cancel()
    runner = nil
    activeAttempt?.cancel()
    activeAttempt = nil
    regionWatch?.cancel()
    regionWatch = nil
    compareTimer?.cancel()
    clearFailbackTimer()
    moved?.session.transport.close()
    moved = nil
    promotingAside?.close()
    promotingAside = nil
    closeAsides()
    closeP2pConnections()
    reconnectingTimer?.cancel()
    quietTimer?.cancel()
    drop()
    failQueued()
    wake()
    continuation.finish()
  }

  // MARK: Connecting

  private func start() {
    guard runner == nil, !stopped else { return }
    continuation.onTermination = { [weak self] _ in
      Task { await self?.stop() }
    }
    continuation.yield(.state(.connecting))
    if pairing != nil { pairing?.deadline = ContinuousClock.now + timing.pairing }
    runner = Task { await run() }
    if let regions = relay?.regions {
      let changes = regions.changes()
      regionWatch = Task { [weak self] in
        var lastPreference = await regions.currentPreference()
        for await _ in changes {
          guard let self else { return }
          let currentPreference = await regions.currentPreference()
          await self.refreshReach()
          await self.sendPreference()
          if currentPreference != lastPreference {
            lastPreference = currentPreference
            await self.preferenceChanged()
          }
        }
      }
    }
  }

  private func run() async {
    // A host that removed this device is not dialed again.
    if host.wasRemoved {
      continuation.yield(.closing(.removed))
      return end()
    }
    while !stopped && !Task.isCancelled {
      // A direct connection that took the session over goes on at once.
      let move = moved
      moved = nil
      if !foreground && move == nil {
        await sleep(nil)
        continue
      }
      // A host of another account than the device's now would only close it; it waits for a change.
      // One that only turned this account away is tried quietly at start and every 10 minutes, so
      // it comes back by itself once it signs in to this account again.
      let signedIn = account()
      if pairing == nil && move == nil && host.belongsElsewhere(signedIn: signedIn) {
        if state != .unreachable { setState(.unreachable) }
        let due = refusedTriedAt.map { $0 + Self.refusedRetry } ?? .now
        if !host.onlyRefused(signedIn: signedIn) || due > .now {
          await sleep(host.onlyRefused(signedIn: signedIn) ? due - .now : nil)
          continue
        }
        refusedTriedAt = .now
      }
      if pairing != nil && (pairingTimeLeft <= .zero || (host.addresses.isEmpty && host.relay == nil)) {
        return failPairing(Self.pairingFailure(missed) ?? .unreachable)
      }
      let resume = move != nil ? move?.resume : resumeToken.map { ResumeRequest(token: $0, received: received) }
      let result: Attempt
      if let move {
        result = .welcomed(move.session, move.welcome)
      } else {
        attempting = true
        result = await attempt(resume: resume)
        attempting = false
        if forceRedial {
          forceRedial = false
          switch result {
          case .welcomed(let session, let welcome) where resume != nil && welcome.resumed != nil:
            session.transport.close()
            continue
          case .welcomed:
            break
          default:
            continue
          }
        }
      }
      if pairing != nil, !stopped, let failure = pairingFailure(result) { return failPairing(failure) }
      switch result {
      case .welcomed(var session, let welcome):
        guard !stopped else { return session.transport.close() }
        failures = 0
        session.version = welcome.version
        session.features = welcome.features
        let resumed = resume != nil && welcome.resumed != nil
        let wasQuiet = quiet
        endQuiet(showing: false)
        if resumed {
          Logger.remote.info("Connected with protocol \(welcome.version); the device session went on")
        } else {
          Logger.remote.info("Connected with protocol \(welcome.version); a new device session")
          // The host has none of the last session, so what was in flight on it is lost.
          endSession()
          // Moving, or a quiet drop, without the session is a drop the screens read everything
          // again after.
          if move != nil || wasQuiet { setState(.reconnecting) }
        }
        keptTimer?.cancel()
        keptTimer = nil
        keptUntil = nil
        resumeToken = welcome.resume
        if let rtt = session.handshake { times.sample(session.reach.pathKey, rtt) }
        // A standby belongs to the session it was kept for.
        if !resumed { closeAsides() }
        self.session = session
        connection += 1
        lastMoveAt = .now
        clearFailbackTimer()
        // The hello just went.
        sentAt = .now
        missed = nil
        remember(welcome, via: session.reach)
        continuation.yield(.host(host))
        continuation.yield(.features(welcome.features))
        continuation.yield(.terminal(allowed: welcome.terminal))
        sendPace()
        sentPrefer = nil
        Task { await sendPreference() }
        if welcome.version >= keepaliveVersion { keepAlive(connection) }
        // A session that moved, or resumed after a quiet drop, went on with no drop for the screens
        // to see.
        if resumed && move == nil && !wasQuiet { continuation.yield(.resumed) }
        say(session.reach, always: true)
        setState(.connected)
        finishPairing()
        let again = resumed ? resending(after: welcome.resumed ?? 0) : []
        let waiting = (again + queued).sorted()
        queued = []
        for id in waiting { send(id) }
        // Calls the host read before the drop wait on for their answers here.
        expectAnswer()
        // On the relay the other paths are tried a moment later; off it, the relay joins as standby.
        if session.reach.isRelay {
          compareSoon(timing.compareAfter)
          Task { await scheduleFailbackCheck() }
        } else {
          clearFailbackTimer()
          Task { await joinStandby() }
        }
        if comparePending && !comparing {
          comparePending = false
          compareSoon(.zero)
        }
        let ending = await serve()
        switch ending {
        case .moved(let held):
          // Left for the standby, the connection keeps being read there, from what came meanwhile.
          let old = self.session
          let keep = keepAside
          keepAside = false
          if keep, let old, let handoff = old.transport as? HandoffTransport {
            if let held { handoff.putBack(held) }
            aside?.close()
            aside = makeAside(handoff, old.channel, old.reach)
          }
          closeConnection(closingTransport: !keep)
          continue
        case .reclaimed(let welcome):
          if let current = self.session {
            moved = Move(session: current, welcome: welcome, resume: reclaimed)
          }
          reclaimed = nil
          closeConnection(closingTransport: false)
          continue
        default:
          break
        }
        if case .dropped = ending, let reach = self.session?.reach {
          times.failed(reach.pathKey)
          if !stopped, case .relay(let origin, _, _, _) = reach {
            await relay?.regions?.failed(origin: origin)
          }
        }
        // A path that went while another connection is kept beside it: that one takes the
        // session over at once, with nothing to show.
        if case .dropped = ending, resumeToken != nil, let kept = takeAside() {
          lastOnline = .now
          closeConnection()
          promoting = true
          promotingAside = kept
          Logger.remote.info("The connection went; the standby takes the session over")
          let move = await promote(kept)
          promoting = false
          promotingAside = nil
          if stopped { return }
          if let move {
            moved = move
            continue
          }
        }
        var reason: ClosingReason?
        if case .closing(let said) = ending { reason = said }
        // A host that says why ends the session; one that just went keeps it for a while.
        drop(keepingSession: resumeToken != nil && !ending.isClosing)
        if stopped { return }
        if let reason {
          hostClosed(reason)
          if reason == .otherAccount && host.refusedAccount != nil { continue }
          if !reason.reconnects { return end() }
        }
        // A dropped connection is tried again at once. One the host keeps the session through, while
        // the app is away or just back, is shown only if it lasts.
        if reason == nil && keptUntil != nil && (!foreground || isReturning) {
          quiet = true
          if foreground { showQuietDrop() }
        } else {
          setState(.reconnecting)
        }
        continue
      case .closing(let reason):
        endSession()
        hostClosed(reason)
        if reason == .otherAccount && host.refusedAccount != nil { continue }
        if !reason.reconnects { return end() }
      case .failed(let relay):
        expireKept()
        missed = relay
        say(.missed(relay: relay))
      case .refused, .lost:
        // A route reached the host, which ended the connection.
        expireKept()
        missed = nil
        say(.missed(relay: nil))
      }
      if stopped { return }
      failures += 1
      if pairing != nil {
        // The code's addresses are tried again until its deadline, as while the user answers the
        // system's local network prompt.
        await sleep(min(backoff(), max(pairingTimeLeft, .zero)))
        continue
      }
      // A round that failed shows a quiet drop at once.
      endQuiet(showing: true)
      // Before the first connection there is nothing to show meanwhile; after a drop, the
      // reconnecting state turns unreachable on its own timer.
      if state != .reconnecting { setState(missedState) }
      let wait = backoff()
      continuation.yield(.waiting(attempt: failures + 1, until: Date.now + wait / .seconds(1)))
      await sleep(wait)
    }
  }

  // MARK: Pairing

  private var pairingTimeLeft: Duration {
    pairing?.deadline.map { $0 - ContinuousClock.now } ?? timing.pairing
  }

  /// What a round that ends pairing says, or nil when it goes on. A code that reaches its host
  /// only through the relay ends at once when the relay will not take this device; one with
  /// addresses too is tried again until its deadline, as while the user answers the system's
  /// local network prompt.
  private func pairingFailure(_ result: Attempt) -> PairingError? {
    switch result {
    case .welcomed: nil
    case .failed(let relay): host.addresses.isEmpty ? Self.pairingFailure(relay) : nil
    case .closing(let reason): .closing(reason)
    case .refused: .codeNotValid
    case .lost: .dropped
    }
  }

  /// The pairing error a relay problem stands for, nil for one that trying again may get past.
  private static func pairingFailure(_ relay: RelayProblem?) -> PairingError? {
    switch relay {
    case .signedOut: .signedOut
    case .wrongAccount: .wrongAccount
    case .hostOffline, .unreachable, nil: nil
    }
  }

  private func confirmingStarted(verificationCode: String) {
    pairing?.confirming?(verificationCode)
  }

  private func finishPairing() {
    guard let waiter = pairing?.waiter else {
      pairing = nil
      return
    }
    paired = .success(host)
    pairing = nil
    waiter.resume(returning: host)
  }

  /// Ends the channel: a pairing that failed is not tried again on its own.
  private func failPairing(_ failure: PairingError) {
    paired = .failure(failure)
    let waiter = pairing?.waiter
    pairing = nil
    ended = true
    setState(.unreachable)
    waiter?.resume(throwing: failure)
    stop()
  }

  /// What the next hello says of this device, with the account it is signed in to now.
  private func helloClient() -> ClientInfo {
    var client = client
    client.account = account()
    sentAccount = client.account
    return client
  }

  private func backoff() -> Duration {
    let doubled = timing.backoff * (1 << min(failures - 1, 16))
    return min(doubled, timing.maxBackoff)
  }

  /// 当前网络环境下适合拨号的直连地址：仅蜂窝网络时跳过局域网私有 IPv4 与 ULA IPv6 地址，直接尝试公网或中继。
  private var dialableAddresses: [DirectAddress] {
    guard cellularOnly else { return host.addresses }
    return host.addresses.filter { !$0.isPrivateLAN }
  }

  /// One round: every address and the relay at once, the first finished handshake kept, then hello
  /// and welcome.
  private func attempt(resume: ResumeRequest?) async -> Attempt {
    let (host, client, deviceKey, connect) = (host, helloClient(), deviceKey, connect)
    let addresses = dialableAddresses
    let regions = self.relay?.regions != nil
    let hasP2p = self.peers != nil
    let pairing = pairing.map { (secret: $0.secret, device: $0.device) }
    let limit = pairing == nil ? timing.attempt : min(timing.attempt, pairingTimeLeft)
    let handshaken = OSAllocatedUnfairLock(initialState: false)
    let timedOut = OSAllocatedUnfairLock(initialState: false)
    let joinedRelayOrigin = OSAllocatedUnfairLock<String?>(initialState: nil)
    let relay = await relayRoute(timedOut: timedOut)
    guard !addresses.isEmpty || relay != nil else { return .failed(relay: nil) }
    let confirming: @Sendable (String) async -> Void = { [weak self] code in
      await self?.confirmingStarted(verificationCode: code)
    }
    let work = Task { () async throws -> Attempt in
      let key = try deviceKey()
      let opened = try await Self.handshake(
        addresses, relay: relay, hostKey: host.publicKey, key: key, psk: pairing?.secret, connect: connect)
      let (transport, ciphers, reach) = (opened.transport, opened.ciphers, opened.reach)
      handshaken.withLock { $0 = true }
      if case .relay(let origin, _, _, _) = reach {
        joinedRelayOrigin.withLock { $0 = origin }
      }
      do {
        var channel = NoiseChannel(ciphers: ciphers)
        let hello = helloMessage(
          client, pairing: pairing?.device, resume: resume, regions: regions, deviceListWatch: true, p2p: hasP2p)
        for frame in try channel.seal(.json(hello)) {
          try transport.send(frame)
        }
        if pairing != nil, let verificationCode = PairingCode.verificationCode(handshakeHash: opened.handshakeHash) {
          await confirming(verificationCode)
        }
        while true {
          guard case .json(let value)? = try channel.open(try await transport.receive()) else { continue }
          if let welcome = Welcome(json: value) {
            return .welcomed(
              Session(transport: transport, channel: channel, reach: reach, handshake: opened.rtt), welcome)
          }
          transport.close()
          if value["type"]?.stringValue == "closing",
            let reason = value["reason"]?.stringValue.flatMap(ClosingReason.init(rawValue:))
          {
            return .closing(reason)
          }
          return .lost
        }
      } catch {
        transport.close()
        throw error
      }
    }
    if pairing == nil { activeAttempt = work }
    defer { if activeAttempt == work { activeAttempt = nil } }
    let deadline = Task {
      guard (try? await Task.sleep(for: limit)) != nil else { return }
      // Once paired, the host's owner answers in their own time.
      if pairing != nil && handshaken.withLock({ $0 }) { return }
      if pairing == nil { timedOut.withLock { $0 = true } }
      work.cancel()
    }
    defer { deadline.cancel() }
    do {
      let attemptResult = try await withTaskCancellationHandler {
        try await work.value
      } onCancel: {
        work.cancel()
      }
      if case .lost = attemptResult, pairing == nil, let origin = joinedRelayOrigin.withLock({ $0 }) {
        times.failed("relay \(origin)")
        await self.relay?.regions?.failed(origin: origin)
      }
      return attemptResult
    } catch is Refused {
      return .refused
    } catch {
      Logger.remote.debug("A connection attempt failed: \(String(describing: error))")
      if handshaken.withLock({ $0 }) {
        if pairing == nil, let origin = joinedRelayOrigin.withLock({ $0 }) {
          times.failed("relay \(origin)")
          await self.relay?.regions?.failed(origin: origin)
        }
        return .lost
      }
      return .failed(relay: (error as? Missed)?.relay ?? (relay == nil ? nil : .unreachable))
    }
  }

  /// Builds the relay dial route for this round, combining allowed cloud relay tiers and all
  /// enabled self-hosted own relays (dialed strictly without any account token), honoring host
  /// routing policy and per-host route override.
  private func relayRoute(
    excluding: String? = nil,
    maxTier: Int? = nil,
    exactTier: Int? = nil,
    skipDisconnectedOwn: Bool = false,
    timedOut: OSAllocatedUnfairLock<Bool>? = nil
  ) async -> RelayRoute? {
    guard let hostRelay = host.relay, let access = relay else { return nil }
    let knownOfficial = await access.regions?.officialOrigins() ?? []
    let owns: [OwnRelayEndpoint]
    if let regions = access.regions {
      owns = await regions.effectiveOwnEndpoints(for: host.id, hostRelay: hostRelay)
    } else {
      owns = hostRelay.ownEndpoints(main: access.main, officialOrigins: knownOfficial)
    }
    let usableOwns = owns.filter { $0.url != excluding }
    let activeGroups = hostRelay.groups
    let cloudAllowedByGroups = activeGroups == nil || !(activeGroups?.isEmpty ?? true)
    let hasOfficial =
      cloudAllowedByGroups
      && (!hostRelay.isOwn(main: access.main, officialOrigins: knownOfficial)
        || (activeGroups != nil && !(activeGroups?.isEmpty ?? true)))
      && access.allowed()
    guard hasOfficial || !usableOwns.isEmpty else { return nil }

    let (hostId, timeout, main, lastRelay) = (host.id, timing.attempt, access.main, host.lastRelay)
    let isPairing = pairing != nil
    let routePreference = host.relayRoutePreference
    let regions = access.regions
    let pathTimes = self.times
    let drained: @Sendable (String, Bool) -> Void = { [weak self] origin, isOwn in
      Task { await self?.regionDrained(origin, isOwn: isOwn) }
    }
    let dialUnreachable: @Sendable (String, Bool) -> Task<Void, Never> = { [weak self] origin, isOfficial in
      Task { await self?.recordRelayDialFailure(origin: origin, isOfficial: isOfficial) }
    }
    let officialNamed =
      hasOfficial ? Relay.relays(for: hostRelay, main: main, last: lastRelay).filter { $0 != excluding } : []

    return {
      let token: String? = hasOfficial ? await access.token(nil) : nil
      let allowOfficialWithToken = hasOfficial && token != nil

      if hasOfficial && token == nil && usableOwns.isEmpty {
        throw Missed(relay: .signedOut)
      }

      let sortFallback: @Sendable ([RelayEndpoint]) -> [RelayEndpoint] = { list in
        guard list.count > 1 else { return list }
        let at = ContinuousClock.now
        return list.enumerated().sorted { lhs, rhs in
          let leftKey = "relay \(lhs.element.origin)"
          let rightKey = "relay \(rhs.element.origin)"
          let leftCooling = pathTimes.isCoolingDown(leftKey, at: at)
          let rightCooling = pathTimes.isCoolingDown(rightKey, at: at)
          if leftCooling != rightCooling { return !leftCooling }
          let leftPenalty = PathTimes.failurePenalty(for: pathTimes.recentFailureCount(leftKey, at: at))
          let rightPenalty = PathTimes.failurePenalty(for: pathTimes.recentFailureCount(rightKey, at: at))
          if leftPenalty != rightPenalty { return leftPenalty < rightPenalty }
          return lhs.offset < rhs.offset
        }.map(\.element)
      }

      let resolvePlan: @Sendable () async -> (endpoints: [RelayEndpoint], mode: RelayRoutingMode) = {
        var resolved: [RelayEndpoint]
        var mode: RelayRoutingMode
        if let regions {
          let plan = await regions.rankedPlan(
            for: hostId,
            hostRelay: hostRelay,
            includeOfficial: allowOfficialWithToken,
            excluding: excluding,
            routePreference: routePreference,
            forPairing: isPairing)
          resolved = plan.endpoints
          mode = plan.mode
        } else {
          let fallback = Self.fallbackRelayPlan(
            hostRelay: hostRelay,
            officialNamed: allowOfficialWithToken ? officialNamed : [],
            ownEndpoints: usableOwns,
            routePreference: routePreference,
            main: main,
            excluding: excluding,
            pathTimes: pathTimes,
            sortFallback: sortFallback)
          resolved = fallback.endpoints
          mode = fallback.mode
        }

        // Propagate local `PathTimes` cooldown state into endpoint metadata for priority tiering.
        let at = ContinuousClock.now
        resolved = resolved.map { endpoint in
          var updated = endpoint
          if pathTimes.isCoolingDown("relay \(endpoint.origin)", at: at) {
            updated.coolingDown = true
          }
          return updated
        }

        // Optional tier filters for priority-mode background compare & failback probes.
        if let exactTier {
          resolved = resolved.filter { $0.tier == exactTier }
        } else if let maxTier {
          resolved = resolved.filter { endpoint in
            guard let tier = endpoint.tier else { return false }
            return tier <= maxTier
          }
        }
        if skipDisconnectedOwn {
          var filtered: [RelayEndpoint] = []
          for endpoint in resolved {
            if endpoint.coolingDown { continue }
            if !endpoint.sendsToken, let regions,
              await regions.isOwnRelayConnected(hostId: hostId, origin: endpoint.origin) == false
            {
              continue
            }
            filtered.append(endpoint)
          }
          resolved = filtered
        }
        return (resolved, mode)
      }

      var plan = await resolvePlan()
      guard !plan.endpoints.isEmpty else {
        throw Missed(relay: hasOfficial && token == nil ? .signedOut : .unreachable)
      }
      Logger.remote.debug(
        "Relays to try (\(plan.mode.rawValue, privacy: .public)): \(plan.endpoints.map(\.origin), privacy: .public)")

      // Race all pairing relay candidates concurrently alongside direct LAN addresses;
      // use tiered staggered failover in priority mode and standard stagger in auto mode.
      let dialStagger: Duration = isPairing ? .zero : access.stagger
      let dial: @Sendable ([RelayEndpoint], RelayRoutingMode, String?) async throws -> RelayDialResult = {
        relays, mode, token in
        let officialOrigins = Set(relays.filter(\.sendsToken).map(\.origin))
        let socketOrigins = Dictionary(
          relays.compactMap { endpoint in
            Relay.socketURL(endpoint.origin, path: Relay.connectPath(hostRelay.id)).map { ($0, endpoint.origin) }
          },
          uniquingKeysWith: { first, _ in first })
        let openAttempts = OSAllocatedUnfairLock<[String: Int]>(initialState: [:])
        let validSocketOrigins = Set(socketOrigins.values)
        let pendingStats = OSAllocatedUnfairLock<[Task<Void, Never>]>(initialState: [])

        let recordAttempt: @Sendable (String, RelayAttempt) -> Void = { origin, attempt in
          let isOfficial = officialOrigins.contains(origin)
          if attempt == .unreachable {
            let task = dialUnreachable(origin, isOfficial)
            pendingStats.withLock { $0.append(task) }
          }
          // Count all cloud endpoints (including bare-IP pinned regions), never owner-run relays.
          guard isOfficial, let regions else { return }
          let task = Task { await regions.dialed(origin, attempt) }
          pendingStats.withLock { $0.append(task) }
        }

        do {
          let outcome = try await Relay.dial(
            relays: relays, id: hostRelay.id, token: token, timeout: timeout, stagger: dialStagger,
            mode: isPairing ? .auto : mode,
            open: { url, pin in
              if let origin = socketOrigins[url] {
                openAttempts.withLock { $0[origin, default: 0] += 1 }
              }
              return try access.open(url, pin)
            },
            attempted: { origin, attempt in
              let shouldRecord: Bool
              if validSocketOrigins.contains(origin) {
                shouldRecord = openAttempts.withLock { counts in
                  guard let count = counts[origin], count > 0 else { return false }
                  if count > 1 {
                    counts[origin] = count - 1
                  } else {
                    counts.removeValue(forKey: origin)
                  }
                  return true
                }
              } else {
                shouldRecord = true
              }
              if shouldRecord { recordAttempt(origin, attempt) }
            })
          let stats = pendingStats.withLock { tasks in
            defer { tasks.removeAll() }
            return tasks
          }
          if case .joined = outcome {
            // Keep reporting asynchronously on the success fast path.
          } else {
            for task in stats { await task.value }
          }
          return outcome
        } catch {
          // If the outer attempt deadline fired before Relay.dial's own timer, cool down every
          // opened endpoint that never settled so the next round advances past silent relays.
          if error is CancellationError, timedOut?.withLock({ $0 }) == true {
            let unsettled = openAttempts.withLock { counts in
              defer { counts.removeAll() }
              return counts.keys.sorted()
            }
            for origin in unsettled {
              recordAttempt(origin, .unreachable)
            }
          }
          let stats = pendingStats.withLock { tasks in
            defer { tasks.removeAll() }
            return tasks
          }
          for task in stats { await task.value }
          throw error
        }
      }

      var result = try await dial(plan.endpoints, plan.mode, token)
      // Refresh the relay token once on a 4401/4403 auth refusal from an official endpoint.
      if result.isOfficialAuthRefusal,
        let currentToken = token, let fresh = await access.token(currentToken), fresh != currentToken
      {
        plan = await resolvePlan()
        result = try await dial(plan.endpoints, plan.mode, fresh)
      }
      switch result {
      case .joined(let socket, let origin):
        let joinedEndpoint = plan.endpoints.first { $0.origin == origin }
        let isOwn: Bool
        if let joinedEndpoint {
          isOwn = !joinedEndpoint.sendsToken
        } else {
          let isOfficial = await regions?.isOfficialOrigin(origin) ?? false
          isOwn = !isOfficial && owns.contains(where: { $0.url == origin }) && Relay.isOwn(origin, main: main)
        }
        Logger.remote.info("Joined the host through \(origin, privacy: .public)")
        // Read through a handoff, so the connection can pass to the standby and back.
        let transport = HandoffTransport(RelayTransport(socket) { drained(origin, isOwn) })
        if isOwn {
          return (transport, .relay(origin: origin, region: nil, regionNames: [:], own: true))
        }
        return (transport, await Self.officialReach(origin: origin, main: main, regions: regions))
      case .offline: throw Missed(relay: .hostOffline)
      case .forbidden, .unauthorized:
        throw Missed(relay: plan.endpoints.contains(where: \.sendsToken) ? .wrongAccount : .unreachable)
      case .refused, .unreachable: throw Missed(relay: .unreachable)
      }
    }
  }

  /// Fallback policy + endpoint planner when no `RelayRegionService` is attached (e.g. direct unit tests).
  private static func fallbackEffectivePolicy(
    hostRelay: HostRelay,
    ownEndpoints: [OwnRelayEndpoint],
    routePreference: RelayRoutePreference,
    main: String
  ) -> RelayRegionService.EffectiveRelayPolicy {
    let hostPolicy = hostRelay.policy
    let activeGroups = hostRelay.groups
    let hasCloud = !hostRelay.isOwn(main: main) || !(activeGroups?.isEmpty ?? true)
    var base: [String] = []
    func appendUnique(_ slot: String) {
      if !base.contains(slot) { base.append(slot) }
    }
    if let declared = hostPolicy?.order {
      for slot in declared where Relay.isPolicySlot(slot) { appendUnique(slot) }
    }
    if let activeGroups {
      if activeGroups.contains(.official) { appendUnique("official") }
      if activeGroups.contains(.community) { appendUnique("community") }
    } else if hasCloud {
      appendUnique("official")
      appendUnique("community")
    }
    for ep in ownEndpoints { appendUnique("own:\(ep.url)") }

    switch routePreference {
    case .auto:
      return RelayRegionService.EffectiveRelayPolicy(mode: .auto, order: base, hasHostPolicy: false)
    case .preferOfficial:
      return RelayRegionService.EffectiveRelayPolicy(
        mode: .priority, order: ["official"] + base.filter { $0 != "official" }, hasHostPolicy: true)
    case .preferCommunity:
      return RelayRegionService.EffectiveRelayPolicy(
        mode: .priority, order: ["community"] + base.filter { $0 != "community" }, hasHostPolicy: true)
    case .preferOwn(let origin):
      let slot = "own:\(Relay.origin(of: origin) ?? origin)"
      return RelayRegionService.EffectiveRelayPolicy(
        mode: .priority, order: [slot] + base.filter { $0 != slot }, hasHostPolicy: true)
    case .own:
      return RelayRegionService.EffectiveRelayPolicy(
        mode: .priority,
        order: base.filter { $0.hasPrefix("own:") } + base.filter { !$0.hasPrefix("own:") },
        hasHostPolicy: true)
    case .official:
      return RelayRegionService.EffectiveRelayPolicy(
        mode: .priority,
        order: base.filter { $0 == "official" || $0 == "community" }
          + base.filter { $0 != "official" && $0 != "community" },
        hasHostPolicy: true)
    case .follow:
      if let hostPolicy {
        return RelayRegionService.EffectiveRelayPolicy(mode: hostPolicy.mode, order: base, hasHostPolicy: true)
      }
      return RelayRegionService.EffectiveRelayPolicy(mode: .auto, order: base, hasHostPolicy: false)
    }
  }

  private static func fallbackSlotTier(
    origin: String,
    isOwn: Bool,
    main: String,
    order: [String]
  ) -> Int {
    if isOwn {
      return order.firstIndex(of: "own:\(origin)") ?? order.count
    }
    let normalizedMain = Relay.origin(of: main) ?? main
    if origin != normalizedMain, order.contains("official"), !order.contains("community") {
      return order.firstIndex(of: "official") ?? order.count
    }
    if let comm = order.firstIndex(of: "community") { return comm }
    if let off = order.firstIndex(of: "official") { return off }
    return order.count
  }

  private static func fallbackRelayPlan(
    hostRelay: HostRelay,
    officialNamed: [String],
    ownEndpoints: [OwnRelayEndpoint],
    routePreference: RelayRoutePreference,
    main: String,
    excluding: String?,
    pathTimes: PathTimes,
    sortFallback: ([RelayEndpoint]) -> [RelayEndpoint]
  ) -> (endpoints: [RelayEndpoint], mode: RelayRoutingMode) {
    let effective = fallbackEffectivePolicy(
      hostRelay: hostRelay, ownEndpoints: ownEndpoints, routePreference: routePreference, main: main)
    let normalizedMain = Relay.origin(of: main) ?? main
    let cloudEndpoints = sortFallback(
      officialNamed.map { origin in
        RelayEndpoint(
          origin: origin,
          group: origin == normalizedMain ? .main : .community)
      })
    let rawOwn = ownEndpoints.map {
      RelayEndpoint(origin: $0.url, pin: $0.pin, sendsToken: false, group: nil)
    }
    let includedOwn =
      (routePreference == .official && excluding != nil && !cloudEndpoints.isEmpty)
      ? []
      : rawOwn.filter { own in !cloudEndpoints.contains(where: { $0.origin == own.origin }) }
    let combined = cloudEndpoints + includedOwn
    if effective.mode == .priority {
      let at = ContinuousClock.now
      let annotated = combined.enumerated().map { idx, ep -> (ep: RelayEndpoint, tier: Int, cooling: Bool, idx: Int) in
        let tier = fallbackSlotTier(origin: ep.origin, isOwn: !ep.sendsToken, main: main, order: effective.order)
        let cooling = pathTimes.isCoolingDown("relay \(ep.origin)", at: at)
        var tagged = ep
        tagged.tier = tier
        tagged.coolingDown = cooling
        return (tagged, tier, cooling, idx)
      }
      let sorted = annotated.sorted { a, b in
        if a.cooling != b.cooling { return !a.cooling }
        if a.tier != b.tier { return a.tier < b.tier }
        return a.idx < b.idx
      }
      return (sorted.map(\.ep), .priority)
    }
    return (sortFallback(combined), .auto)
  }

  /// Resolves the effective routing policy and current relay's 0-based priority tier (nil in auto mode).
  private func effectivePolicyAndTier(
    for origin: String?
  ) async -> (policy: RelayRegionService.EffectiveRelayPolicy, currentTier: Int?) {
    guard let hostRelay = host.relay else {
      return (RelayRegionService.EffectiveRelayPolicy(mode: .auto, order: [], hasHostPolicy: false), nil)
    }
    let main = relay?.main ?? Relay.main
    if let regions = relay?.regions {
      let policy = await regions.resolveEffectivePolicy(
        for: host.id, hostRelay: hostRelay, routePreference: host.relayRoutePreference)
      let tier: Int?
      if let origin, policy.mode == .priority {
        tier = await regions.relayTier(
          for: origin, hostId: host.id, hostRelay: hostRelay, routePreference: host.relayRoutePreference)
      } else {
        tier = nil
      }
      return (policy, tier)
    }
    let owns = hostRelay.ownEndpoints(main: main)
    let policy = Self.fallbackEffectivePolicy(
      hostRelay: hostRelay, ownEndpoints: owns, routePreference: host.relayRoutePreference, main: main)
    let tier: Int?
    if let origin, policy.mode == .priority {
      let normalized = Relay.origin(of: origin) ?? origin
      let isOwn = owns.contains(where: { $0.url == normalized }) || Relay.isOwn(normalized, main: main)
      tier = Self.fallbackSlotTier(origin: normalized, isOwn: isOwn, main: main, order: policy.order)
    } else {
      tier = nil
    }
    return (policy, tier)
  }

  private func tierFor(origin: String, policy: RelayRegionService.EffectiveRelayPolicy) async -> Int? {
    guard policy.mode == .priority, let hostRelay = host.relay else { return nil }
    let main = relay?.main ?? Relay.main
    if let regions = relay?.regions {
      return await regions.relayTier(
        for: origin, hostId: host.id, hostRelay: hostRelay, routePreference: host.relayRoutePreference)
    }
    let normalized = Relay.origin(of: origin) ?? origin
    let owns = hostRelay.ownEndpoints(main: main)
    let isOwn = owns.contains(where: { $0.url == normalized }) || Relay.isOwn(normalized, main: main)
    return Self.fallbackSlotTier(origin: normalized, isOwn: isOwn, main: main, order: policy.order)
  }

  private func clearFailbackTimer() {
    failbackTimer?.cancel()
    failbackTimer = nil
  }

  /// Schedules a background failback probe when running on a lower-priority relay tier in
  /// `.priority` mode, enforcing the anti-flap cooldown (`timing.failbackCooldown`, default 60s)
  /// since the last route transition.
  private func scheduleFailbackCheck() async {
    guard !stopped, !ended, foreground, let session, case .relay(let origin, _, _, _) = session.reach else {
      clearFailbackTimer()
      return
    }
    let (policy, currentTier) = await effectivePolicyAndTier(for: origin)
    guard policy.mode == .priority, let currentTier, currentTier > 0 else {
      clearFailbackTimer()
      return
    }
    let elapsed = ContinuousClock.now - lastMoveAt
    if elapsed >= timing.failbackCooldown {
      clearFailbackTimer()
      compareSoon(.zero)
      return
    }
    guard failbackTimer == nil else { return }
    let wait = timing.failbackCooldown - elapsed
    failbackTimer = Task { [weak self] in
      guard (try? await Task.sleep(for: wait)) != nil else { return }
      await self?.fireFailbackCheck()
    }
  }

  private func fireFailbackCheck() {
    failbackTimer = nil
    guard !stopped, !ended, foreground, session?.reach.isRelay == true else { return }
    compareSoon(.zero)
  }

  /// Builds the official `HostReach` for `origin`, using `nil` / empty names for the main relay
  /// and verified region metadata (never exposing bare IPs as region text) for regional nodes.
  private static func officialReach(origin: String, main: String, regions: RelayRegionService?) async -> HostReach {
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    if normalized == normalizedMain {
      return .relay(origin: origin, region: nil, regionNames: [:], own: false)
    }
    let info = await regions?.regionInfo(origin)
    let region = info?.name ?? Relay.region(of: origin, main: main)
    let regionNames = info?.names ?? [:]
    return .relay(origin: origin, region: region, regionNames: regionNames, own: false)
  }

  /// Whether `reach` goes through the Kettu relay (including bare-IP pinned official regions),
  /// which turning the relay off on this device ends; a relay the host's owner runs is not it.
  private func onKettuRelay(_ reach: HostReach?) -> Bool {
    guard case .relay(_, _, _, let own)? = reach else { return false }
    return !own
  }

  /// Resolves the preferred relay origin for this specific host, or `nil` when neither the per-host
  /// route preference nor the global relay preference matches an available route on this host.
  private func currentPreferredOrigin() async -> String? {
    let main = relay?.main ?? Relay.main
    let knownOfficial = await relay?.regions?.officialOrigins() ?? []
    if case .preferOwn(let targetOrigin) = host.relayRoutePreference {
      let normalized = Relay.origin(of: targetOrigin) ?? targetOrigin
      let owns = host.relay?.ownEndpoints(main: main, officialOrigins: knownOfficial) ?? []
      return owns.contains(where: { $0.url == normalized }) ? normalized : nil
    }
    if host.relayRoutePreference == .own {
      return host.relay?.ownEndpoint(main: main, officialOrigins: knownOfficial)?.url
    }
    guard let regions = relay?.regions else { return nil }
    let includeOfficial =
      (relay?.allowed() ?? false) && (host.relay?.isOwn(main: main, officialOrigins: knownOfficial) == false)
    return await regions.preferredOrigin(
      for: host.id,
      hostRelay: host.relay,
      includeOfficial: includeOfficial,
      routePreference: host.relayRoutePreference)
  }

  /// Connects to every address and through the relay at once, and returns the first connection
  /// whose handshake finishes; the others are closed. With `psk` it is the pairing handshake: when
  /// none finishes and a route took the connection and dropped it, it throws `Refused`. Another
  /// route may still finish meanwhile, as a proxy that takes every connection drops those it
  /// cannot pass on. Otherwise it throws `Missed`, with what the relay said.
  private static func handshake(
    _ addresses: [DirectAddress], relay: RelayRoute?, hostKey: Data, key: NoiseKeyPair, psk: Data?,
    connect: @escaping Connect
  ) async throws -> Opened {
    try await withThrowingTaskGroup(of: Opened.self) { group in
      @Sendable func shake(_ transport: any Transport, _ reach: HostReach) async throws -> Opened {
        try await Self.shake(transport, reach, hostKey: hostKey, key: key, psk: psk)
      }
      for address in addresses {
        group.addTask { try await shake(try await connect(address), .direct(address)) }
      }
      if let relay {
        group.addTask {
          let (transport, reach) = try await relay()
          return try await shake(transport, reach)
        }
      }
      var problem: RelayProblem?
      var refused = false
      while let result = await group.nextResult() {
        switch result {
        case .success(let won):
          group.cancelAll()
          // One that finished meanwhile is closed too.
          while let other = await group.nextResult() {
            if case .success(let late) = other { late.transport.close() }
          }
          return won
        case .failure(let error):
          if error is Refused { refused = true }
          if let missed = error as? Missed { problem = missed.relay }
        }
      }
      // A relay that never answered within the round is as unreachable as one that refused.
      throw refused && psk != nil ? Refused() : Missed(relay: problem ?? (relay == nil ? nil : .unreachable))
    }
  }

  /// The Noise handshake as the initiator on a connection just opened, timed from the first
  /// message out to the answer in. The connection is closed when it fails.
  private static func shake(
    _ transport: any Transport, _ reach: HostReach, hostKey: Data, key: NoiseKeyPair, psk: Data?
  ) async throws -> Opened {
    do {
      var handshake = try NoiseHandshake(
        pattern: psk == nil ? .ik : .ikpsk1, role: .initiator(remoteStaticKey: hostKey), staticKey: key, psk: psk)
      let started = ContinuousClock.now
      try transport.send(try handshake.writeMessage())
      let reply: Data
      do {
        reply = try await transport.receive()
      } catch {
        // A transport ends its reads when cancelled; that is the deadline, not the host.
        if Task.isCancelled { throw error }
        throw Refused()
      }
      let rtt = ContinuousClock.now - started
      _ = try handshake.readMessage(reply)
      let handshakeHash = try handshake.handshakeHash
      return Opened(
        transport: transport, ciphers: try handshake.split(), handshakeHash: handshakeHash, reach: reach, rtt: rtt)
    } catch {
      transport.close()
      throw error
    }
  }

  // MARK: Moving

  /// Compares the paths after `delay`, once, however often it is asked meanwhile, the soonest.
  private func compareSoon(_ delay: Duration) {
    guard !stopped, !ended else { return }
    let at = ContinuousClock.now + delay
    if compareTimer != nil, let compareAt, compareAt <= at { return }
    compareTimer?.cancel()
    clearFailbackTimer()
    compareAt = at
    compareTimer = Task { [weak self] in
      guard (try? await Task.sleep(until: at)) != nil else { return }
      await self?.compareNow()
    }
  }

  /// Records an unreachable relay dial attempt on local `PathTimes` and (for non-official relays)
  /// on `RelayRegionService` without double-counting official `dialed(_, .unreachable)` calls.
  private func recordRelayDialFailure(origin: String, isOfficial: Bool) async {
    times.failed("relay \(origin)")
    if !isOfficial {
      await relay?.regions?.failed(origin: origin)
    }
  }

  /// Tries the host's other paths, each to a finished handshake, and moves the session to the best
  /// when it is clearly better by composite score; when `failing` (or an early-compare relay ping
  /// remains unanswered), moves to the best other path that opened. Returns whether the session moved.
  @discardableResult
  private func compareNow(failing: Bool = false) async -> Bool {
    compareTimer = nil
    compareAt = nil
    let isEarlyCompare = earlyCompareConnection == connection && isPingPending
    guard !stopped, !ended, foreground || failing || isEarlyCompare else { return false }
    // Reserve the comparison before reading region state. An actor hop can let another network
    // change arrive before the probe starts, or while a new session is taking over.
    if comparing || moved != nil {
      if !failing { comparePending = true }
      return false
    }
    guard !holdsRequests, let session, resumeToken != nil, session.version >= resumeVersion else { return false }
    comparing = true
    defer {
      comparing = false
      if comparePending && moved == nil {
        comparePending = false
        compareSoon(.zero)
      }
    }
    if earlyCompareConnection == connection { earlyCompareConnection = nil }
    let from = connection
    let current = session.reach
    let suspect = failing || isEarlyCompare
    let preferredOrigin: String? = suspect ? nil : await currentPreferredOrigin()
    let knownOfficial = await relay?.regions?.officialOrigins() ?? []
    let currentOrigin: String? = if case .relay(let origin, _, _, _) = current { origin } else { nil }
    let (effectivePolicy, currentTier) = await effectivePolicyAndTier(for: currentOrigin)
    let failbackReady = ContinuousClock.now - lastMoveAt >= timing.failbackCooldown
    let lockedOnPreferred = !suspect && current.isRelay && preferredOrigin != nil && currentOrigin == preferredOrigin
    let preferOfficialOverOwn =
      !suspect && host.relayRoutePreference == .official && (relay?.allowed() ?? false)
      && host.relay?.isOwn(main: relay?.main ?? Relay.main, officialOrigins: knownOfficial) == false
    var candidates: [Candidate] = []
    let connect = connect
    for address in dialableAddresses where address.key != session.address?.key {
      candidates.append(
        Candidate { (try await connect(address), .direct(address)) })
    }
    if case .relay(let origin, _, _, _) = current {
      if !lockedOnPreferred {
        if !suspect, effectivePolicy.mode == .priority, let currentTier {
          if currentTier > 0 {
            if failbackReady {
              if let higherRoute = await relayRoute(
                excluding: origin, maxTier: currentTier - 1, skipDisconnectedOwn: true)
              {
                candidates.append(Candidate(open: higherRoute))
              }
            } else {
              await scheduleFailbackCheck()
            }
          }
          if let sameTierRoute = await relayRoute(excluding: origin, exactTier: currentTier) {
            candidates.append(Candidate(open: sameTierRoute))
          }
        } else if let route = await relayRoute(excluding: origin) {
          candidates.append(Candidate(open: route))
        }
      }
    } else if standby == nil, let route = await relayRoute() {
      candidates.append(Candidate(open: route))
    }
    let rawKept = standby?.isStanding == true ? standby : nil
    let kept: AsideConnection?
    if let rawKept, !(await standbyReachAllowed(rawKept.reach)) {
      if standby === rawKept { standby = nil }
      rawKept.close()
      kept = nil
    } else {
      kept = rawKept
    }
    guard !candidates.isEmpty || kept != nil, let key = try? deviceKey() else { return false }
    compareSchedule.started(at: .now)
    let probed = await Self.probe(candidates, hostKey: host.publicKey, key: key, limit: timing.probe)
    var opened: [Opened] = []
    for result in probed {
      switch result {
      case .opened(let path):
        times.sample(path.reach.pathKey, path.rtt)
        opened.append(path)
      case .failed(let reach):
        if let reach {
          times.failed(reach.pathKey)
          if case .relay(let origin, _, _, _) = reach {
            await relay?.regions?.failed(origin: origin)
          }
        }
      }
    }
    let penalties = await relay?.regions?.regionPenalties() ?? [:]
    guard !stopped, connection == from, self.session != nil, !holdsRequests else {
      for path in opened { path.transport.close() }
      return false
    }
    func makePathRef(_ reach: HostReach) -> PathRef {
      guard case .relay(let origin, _, _, let isOwn) = reach, !isOwn else {
        return PathRef(reach)
      }
      let normalized = Relay.origin(of: origin) ?? origin
      return PathRef(reach, penaltyMs: penalties[normalized] ?? 0)
    }
    let effectiveFailing = failing || (isEarlyCompare && isPingPending)
    let currentPath = makePathRef(current)
    let validKept: AsideConnection?
    if let kept, kept === standby, kept.isStanding, await standbyReachAllowed(kept.reach) {
      validKept = kept
    } else {
      if let kept, kept === standby {
        standby = nil
        kept.close()
      }
      validKept = nil
    }
    let keptPath = validKept.map { makePathRef($0.reach) }
    var paths = [currentPath]
    if let keptPath { paths.append(keptPath) }
    paths += opened.map { makePathRef($0.reach) }
    let ranked = times.rank(paths)
    let best = effectiveFailing ? ranked.first { $0.key != currentPath.key } : ranked.first
    let target =
      best.flatMap { best in times.shouldMove(from: currentPath, to: best, failing: effectiveFailing) ? best : nil }
    var preferredIndex: Int?
    if !effectiveFailing, !lockedOnPreferred, current.isRelay {
      if let preferredOrigin {
        preferredIndex = opened.firstIndex {
          if case .relay(let origin, _, _, _) = $0.reach { origin == preferredOrigin } else { false }
        }
      } else if preferOfficialOverOwn, !onKettuRelay(current) {
        preferredIndex = opened.firstIndex { onKettuRelay($0.reach) }
      }
    }
    let chosen: Int?
    if let target, !target.relay, let directIndex = opened.firstIndex(where: { $0.reach.pathKey == target.key }) {
      chosen = directIndex
    } else if let preferredIndex {
      chosen = preferredIndex
    } else if !effectiveFailing, preferredOrigin != nil, current.isRelay {
      // Only lock relay-to-relay switching when the preference actually applies to this host.
      chosen = target.flatMap { target in
        opened.firstIndex { $0.reach.pathKey == target.key && !$0.reach.isRelay }
      }
    } else if !effectiveFailing, effectivePolicy.mode == .priority, let currentTier, current.isRelay {
      // Priority mode anti-flap auto-failback + same-tier RTT improvement without downgrading tiers.
      var picked: Int?
      if currentTier > 0, ContinuousClock.now - lastMoveAt >= timing.failbackCooldown {
        var higherCandidates: [(index: Int, tier: Int, pathRef: PathRef)] = []
        for (idx, path) in opened.enumerated() {
          guard case .relay(let candOrigin, _, _, _) = path.reach,
            let candTier = await tierFor(origin: candOrigin, policy: effectivePolicy),
            candTier < currentTier
          else { continue }
          higherCandidates.append((idx, candTier, makePathRef(path.reach)))
        }
        if let bestTier = higherCandidates.map(\.tier).min() {
          let bestTierItems = higherCandidates.filter { $0.tier == bestTier }
          let rankedBest = times.rank(bestTierItems.map(\.pathRef))
          if let fastest = rankedBest.first,
            let matched = bestTierItems.first(where: { $0.pathRef.key == fastest.key })
          {
            picked = matched.index
          } else {
            picked = bestTierItems.first?.index
          }
        }
      }
      if picked == nil {
        var sameTierPaths: [(index: Int, pathRef: PathRef)] = []
        for (idx, path) in opened.enumerated() {
          guard case .relay(let candOrigin, _, _, _) = path.reach,
            let candTier = await tierFor(origin: candOrigin, policy: effectivePolicy),
            candTier == currentTier
          else { continue }
          sameTierPaths.append((idx, makePathRef(path.reach)))
        }
        if !sameTierPaths.isEmpty {
          let rankedSame = times.rank([currentPath] + sameTierPaths.map(\.pathRef))
          if let bestSame = rankedSame.first,
            times.shouldMove(from: currentPath, to: bestSame, failing: false),
            let matched = sameTierPaths.first(where: { $0.pathRef.key == bestSame.key })
          {
            picked = matched.index
          }
        }
      }
      chosen = picked
    } else if !effectiveFailing, preferOfficialOverOwn, current.isRelay, onKettuRelay(current) {
      chosen = target.flatMap { target in
        opened.firstIndex { $0.reach.pathKey == target.key && (!$0.reach.isRelay || onKettuRelay($0.reach)) }
      }
    } else {
      chosen = target.flatMap { target in opened.firstIndex { $0.reach.pathKey == target.key } }
    }
    for (index, path) in opened.enumerated() where index != chosen { path.transport.close() }
    if let chosen {
      let moved = await move(to: opened[chosen], from: from)
      if moved && !failing && effectiveFailing {
        times.failed(currentPath.key)
        if case .relay(let origin, _, _, _) = current {
          await relay?.regions?.failed(origin: origin)
        }
      }
      return moved
    }
    // The standby is the faster path: it takes the session over, and the host drops the other.
    if let validKept, let target, target.key == keptPath?.key {
      let took = await takeOver(validKept, from: from)
      if took && !failing && effectiveFailing {
        times.failed(currentPath.key)
        if case .relay(let origin, _, _, _) = current {
          await relay?.regions?.failed(origin: origin)
        }
      }
      return took
    }
    return false
  }

  /// Opens every candidate at once and finishes its handshake without a hello, for its round trip.
  /// Returns once each opened or failed, or after `limit`, which fails the rest, in their order.
  private static func probe(_ candidates: [Candidate], hostKey: Data, key: NoiseKeyPair, limit: Duration) async
    -> [ProbeResult]
  {
    await withTaskGroup(of: (Int, ProbeResult).self) { group in
      for (index, candidate) in candidates.enumerated() {
        group.addTask {
          guard let (transport, reach) = try? await candidate.open() else { return (index, .failed(reach: nil)) }
          guard let opened = try? await shake(transport, reach, hostKey: hostKey, key: key, psk: nil) else {
            return (index, .failed(reach: reach))
          }
          return (index, .opened(opened))
        }
      }
      group.addTask {
        try? await Task.sleep(for: limit)
        return (-1, .failed(reach: nil))
      }
      var results = [ProbeResult](repeating: .failed(reach: nil), count: candidates.count)
      var settled = 0
      for await (index, outcome) in group {
        guard index >= 0 else {
          group.cancelAll()
          continue
        }
        results[index] = outcome
        settled += 1
        if settled == candidates.count { group.cancelAll() }
      }
      return results
    }
  }

  /// Moves the device session onto a connection whose handshake just finished, unless the one it
  /// is on ended meanwhile. From the hello on, what the old connection brings waits unread: a host
  /// that takes the session over sends it again after the hello's count. Leaving the relay for a
  /// path without one, a host that keeps a standby keeps the relay connection as it, and drops it
  /// otherwise. Without a welcome the session stays where it was, taken back from a host that may
  /// have moved it already. Returns whether it moved.
  private func move(to target: Opened, from connection: Int) async -> Bool {
    guard !stopped, self.connection == connection, let current = session, !holdsRequests, let token = resumeToken
    else {
      target.transport.close()
      return false
    }
    let resume = ResumeRequest(token: token, received: received)
    let standbys = current.features.contains(standbyFeature)
    let keep = standbys && current.reach.isRelay && !target.reach.isRelay && current.transport is HandoffTransport
    moving = true
    let greeted = await Self.greet(
      target.transport, target.ciphers, client: helloClient(), resume: resume, regions: relay?.regions != nil,
      standby: keep ? .keep : nil, p2p: peers != nil, limit: timing.attempt)
    guard let (channel, welcome) = greeted, !stopped, self.connection == connection, session != nil else {
      target.transport.close()
      times.failed(target.reach.pathKey)
      if case .relay(let origin, _, _, _) = target.reach {
        await relay?.regions?.failed(origin: origin)
      }
      if !stopped, self.connection == connection, session != nil, standbys {
        Logger.remote.info("The new path got no welcome; taking the session back")
        reclaim(resume)
      } else {
        Logger.remote.info("The new path got no welcome; staying on the one before")
      }
      endMoving()
      return false
    }
    Logger.remote.info("Moving the device session to \(target.reach.pathKey, privacy: .public)")
    moved = Move(
      session: Session(transport: target.transport, channel: channel, reach: target.reach), welcome: welcome,
      resume: resume)
    keepAside = keep
    // serve() sees the move once its read is let go of, or the connection ends under it.
    if keep, let handoff = current.transport as? HandoffTransport {
      handoff.release()
    } else {
      current.transport.close()
    }
    endMoving()
    return true
  }

  /// The standby takes the session over while the session's connection still works, as when it is
  /// the faster path; the host drops the other connection.
  private func takeOver(_ kept: AsideConnection, from connection: Int) async -> Bool {
    guard !stopped, self.connection == connection, session != nil, !holdsRequests, kept === standby else {
      return false
    }
    guard await standbyReachAllowed(kept.reach) else {
      if standby === kept { standby = nil }
      kept.close()
      return false
    }
    guard !stopped, self.connection == connection, let current = session, !holdsRequests, kept === standby else {
      return false
    }
    standby = nil
    moving = true
    guard let move = await promote(kept), !stopped, self.connection == connection, session != nil else {
      Logger.remote.info("The standby could not take the session over")
      endMoving()
      return false
    }
    guard await standbyReachAllowed(move.session.reach) else {
      Logger.remote.info("Dropping promoted standby that is no longer allowed")
      move.session.transport.close()
      endMoving()
      return false
    }
    Logger.remote.info("Moving the device session to the standby")
    moved = move
    current.transport.close()
    endMoving()
    return true
  }

  private func endMoving() {
    moving = false
    moveWaiter?.resume()
    moveWaiter = nil
    // What was asked meanwhile goes on the connection the session stayed on; after a move, on the
    // new one once the run loop is on it.
    if moved == nil { flushQueued() }
  }

  /// Requests wait instead of going out, while the session's connection may be about to change.
  private var holdsRequests: Bool { moving || reclaiming || promoting }

  private func flushQueued() {
    guard session != nil, !holdsRequests, !queued.isEmpty else { return }
    let waiting = queued
    queued = []
    for id in waiting { send(id) }
  }

  /// After a move that got no welcome, asks the host to go on with the session on its connection:
  /// the host may have read that hello and moved the session already. The host's welcome follows,
  /// then again what it sent after `received`.
  private func reclaim(_ resume: ResumeRequest) {
    reclaimed = resume
    reclaiming = true
    if !sendJSON(["type": "standby.promote", "received": .int(resume.received)]) { return }
    let current = connection
    Task { [weak self, limit = timing.promote] in
      guard (try? await Task.sleep(for: limit)) != nil else { return }
      await self?.reclaimTimedOut(current)
    }
  }

  private func reclaimTimedOut(_ connection: Int) {
    guard reclaiming, self.connection == connection else { return }
    Logger.remote.info("The host did not take the session back; reconnecting")
    session?.transport.close()
  }

  /// Takes the session over on a connection kept aside: the host answers with a welcome naming what
  /// it read, as for a resuming hello. Nil when it does not within `timing.promote`.
  private func promote(_ kept: AsideConnection) async -> Move? {
    guard let token = resumeToken else {
      kept.close()
      return nil
    }
    let resume = ResumeRequest(token: token, received: received)
    guard let (transport, channel) = kept.promote(received: received) else {
      times.failed(kept.reach.pathKey)
      if case .relay(let origin, _, _, _) = kept.reach {
        await relay?.regions?.failed(origin: origin)
      }
      return nil
    }
    guard let (channel, welcome) = await Self.welcome(on: transport, channel, limit: timing.promote) else {
      transport.close()
      times.failed(kept.reach.pathKey)
      if case .relay(let origin, _, _, _) = kept.reach {
        await relay?.regions?.failed(origin: origin)
      }
      return nil
    }
    return Move(
      session: Session(transport: transport, channel: channel, reach: kept.reach), welcome: welcome, resume: resume)
  }

  /// The connection kept aside that takes the session over when its path fails: the one a move
  /// left, which the host may still have as the session's own, or the standby.
  private func takeAside() -> AsideConnection? {
    let signedIn = account()
    let officialBlocked =
      relay?.allowed() != true || host.belongsElsewhere(signedIn: signedIn)
      || (sentAccount != nil && signedIn != sentAccount)
    if let aside, aside.isOpen {
      self.aside = nil
      if officialBlocked && onKettuRelay(aside.reach) {
        aside.close()
      } else {
        return aside
      }
    }
    if let standby, standby.isStanding {
      self.standby = nil
      if officialBlocked && onKettuRelay(standby.reach) {
        standby.close()
      } else {
        return standby
      }
    }
    return nil
  }

  private func cancelStandbyJoin() {
    standbyJoinEpoch += 1
    standbyJoinTask?.cancel()
    standbyJoinTask = nil
    joining = false
  }

  /// Whether `reach` is currently permitted as a standby relay under the host's relay
  /// configuration, the official-relay setting, and the signed-in account.
  private func standbyReachAllowed(_ reach: HostReach) async -> Bool {
    guard case .relay(let origin, _, _, _) = reach,
      let access = relay,
      let hostRelay = host.relay,
      let session, !session.reach.isRelay
    else { return false }
    let main = access.main
    let normalized = Relay.origin(of: origin) ?? origin
    let knownOfficial = await access.regions?.officialOrigins() ?? []
    if onKettuRelay(reach) {
      guard access.allowed() else { return false }
      let signedIn = account()
      if host.belongsElsewhere(signedIn: signedIn) { return false }
      if let sentAccount, signedIn != sentAccount { return false }
      let activeGroups = hostRelay.groups
      let cloudAllowedByGroups = activeGroups == nil || !(activeGroups?.isEmpty ?? true)
      let hasOfficial =
        cloudAllowedByGroups
        && (!hostRelay.isOwn(main: main, officialOrigins: knownOfficial)
          || (activeGroups != nil && !(activeGroups?.isEmpty ?? true)))
      guard hasOfficial else { return false }
      let namedOfficial = Relay.relays(for: hostRelay, main: main, last: host.lastRelay)
        .contains { (Relay.origin(of: $0) ?? $0) == normalized }
      return namedOfficial || knownOfficial.contains(normalized)
    }
    let owns: [OwnRelayEndpoint]
    if let regions = access.regions {
      owns = await regions.effectiveOwnEndpoints(for: host.id, hostRelay: hostRelay)
    } else {
      owns = hostRelay.ownEndpoints(main: main, officialOrigins: knownOfficial)
    }
    return owns.contains { (Relay.origin(of: $0.url) ?? $0.url) == normalized }
  }

  private func canFinishStandbyJoin(
    _ reach: HostReach, from connection: Int, epoch: Int, joinId: Int, fromAccount: String?
  ) async -> Bool {
    guard !stopped, !ended, self.connection == connection, standbyJoinEpoch == epoch, standbyJoinId == joinId,
      session != nil, standby == nil, aside == nil
    else { return false }
    if onKettuRelay(reach), account() != fromAccount { return false }
    return await standbyReachAllowed(reach)
  }

  /// Opens a relay connection that the host keeps as the session's standby, for a session on a
  /// path without a relay, so losing that path loses nothing.
  private func joinStandby() async {
    guard !stopped, !ended, foreground, !joining, standby == nil, aside == nil, !holdsRequests, let session,
      !session.reach.isRelay, session.features.contains(standbyFeature), let token = resumeToken
    else { return }
    let from = connection
    let fromEpoch = standbyJoinEpoch
    let fromAccount = account()
    guard !host.belongsElsewhere(signedIn: fromAccount) else { return }
    standbyJoinId += 1
    let myId = standbyJoinId
    joining = true
    defer {
      if standbyJoinId == myId {
        joining = false
        standbyJoinTask = nil
      }
    }
    guard let route = await relayRoute() else { return }
    guard !stopped, !ended, connection == from, standbyJoinEpoch == fromEpoch, standbyJoinId == myId,
      self.session != nil, standby == nil, aside == nil
    else { return }
    let (hostKey, deviceKey, limit) = (host.publicKey, deviceKey, timing.attempt)
    let work = Task { [weak self] () async throws -> Opened in
      let (transport, reach) = try await route()
      guard !Task.isCancelled, let self else {
        transport.close()
        throw CancellationError()
      }
      guard
        await self.canFinishStandbyJoin(
          reach, from: from, epoch: fromEpoch, joinId: myId, fromAccount: fromAccount)
      else {
        transport.close()
        throw CancellationError()
      }
      return try await Self.shake(transport, reach, hostKey: hostKey, key: try deviceKey(), psk: nil)
    }
    standbyJoinTask = work
    let deadline = Task {
      guard (try? await Task.sleep(for: limit)) != nil else { return }
      work.cancel()
    }
    defer { deadline.cancel() }
    guard let opened = try? await work.value else { return }
    guard
      await canFinishStandbyJoin(
        opened.reach, from: from, epoch: fromEpoch, joinId: myId, fromAccount: fromAccount),
      let transport = opened.transport as? HandoffTransport
    else { return opened.transport.close() }
    var channel = NoiseChannel(ciphers: opened.ciphers)
    let hello = helloMessage(
      helloClient(), resume: ResumeRequest(token: resumeToken ?? token, received: received),
      regions: relay?.regions != nil, standby: .join, deviceListWatch: true, p2p: peers != nil)
    do {
      for frame in try channel.seal(.json(hello)) { try transport.send(frame) }
    } catch {
      return transport.close()
    }
    times.sample(opened.reach.pathKey, opened.rtt)
    Logger.remote.info("Keeping \(opened.reach.pathKey, privacy: .public) as the standby")
    standby = makeAside(transport, channel, opened.reach)
  }

  /// Joins a standby again a while after one ended, so a relay that keeps dropping it is not
  /// dialed in a loop.
  private func joinSoon() {
    guard !stopped, joinTimer == nil else { return }
    joinTimer = Task { [weak self, rejoin = timing.rejoin] in
      guard (try? await Task.sleep(for: rejoin)) != nil else { return }
      await self?.rejoin()
    }
  }

  private func rejoin() async {
    joinTimer = nil
    await joinStandby()
  }

  /// A connection beside the session's, whose pings time its path.
  private func makeAside(_ transport: HandoffTransport, _ channel: NoiseChannel, _ reach: HostReach)
    -> AsideConnection
  {
    AsideConnection(
      transport: transport, channel: channel, reach: reach, quiet: timing.quiet, answer: timing.answer
    ) { [weak self] kept, event in
      Task { await self?.asideEvent(kept, event) }
    }
  }

  private func asideEvent(_ kept: AsideConnection, _ event: AsideConnection.Event) async {
    switch event {
    case .rtt(let rtt):
      times.sample(kept.reach.pathKey, rtt)
    case .standingBy:
      // The connection a move left is the standby now.
      guard kept === aside, kept.isOpen else { return }
      aside = nil
      guard await standbyReachAllowed(kept.reach), !stopped, !ended, kept.isOpen, session != nil else {
        // When it ended during the wait it was neither kept connection, so its end joined no other.
        if !kept.isOpen { joinSoon() }
        kept.close()
        return
      }
      let before = standby
      standby = kept
      if let before, before !== kept { before.close() }
    case .ended:
      guard kept === aside || kept === standby else { return }
      if kept === aside { aside = nil }
      if kept === standby { standby = nil }
      joinSoon()
    }
  }

  private func closeAsides() {
    cancelStandbyJoin()
    aside?.close()
    standby?.close()
    aside = nil
    standby = nil
    joinTimer?.cancel()
    joinTimer = nil
  }

  /// The hello on a connection whose handshake finished, and the host's welcome; nil when the
  /// connection ends, the host answers with anything else, or `limit` passes.
  private static func greet(
    _ transport: any Transport, _ ciphers: NoiseTransportCiphers, client: ClientInfo, resume: ResumeRequest?,
    regions: Bool, standby: StandbyRequest? = nil, p2p: Bool = false, limit: Duration
  ) async -> (NoiseChannel, Welcome)? {
    var channel = NoiseChannel(ciphers: ciphers)
    do {
      let hello = helloMessage(
        client, resume: resume, regions: regions, standby: standby, deviceListWatch: true, p2p: p2p)
      for frame in try channel.seal(.json(hello)) { try transport.send(frame) }
    } catch {
      return nil
    }
    return await welcome(on: transport, channel, limit: limit)
  }

  /// The host's welcome on a connection, past its pings; nil when the connection ends, the host
  /// sends anything else or `limit` passes, which ends the connection.
  private static func welcome(on transport: any Transport, _ channel: NoiseChannel, limit: Duration) async
    -> (NoiseChannel, Welcome)?
  {
    let deadline = Task {
      guard (try? await Task.sleep(for: limit)) != nil else { return }
      transport.close()
    }
    defer { deadline.cancel() }
    var channel = channel
    do {
      while true {
        guard case .json(let value)? = try channel.open(try await transport.receive()) else { continue }
        if let welcome = Welcome(json: value) { return (channel, welcome) }
        switch value["type"]?.stringValue {
        case "ping", "pong", "standby": continue
        default: return nil
        }
      }
    } catch {
      return nil
    }
  }

  // MARK: Connected

  /// Reads the host's messages until the connection ends.
  private func serve() async -> Ending {
    while let transport = session?.transport {
      let frame = try? await transport.receive()
      // While another connection takes the session over, the frame or the end waits to see how
      // that goes.
      if moving { await withCheckedContinuation { moveWaiter = $0 } }
      if moved != nil { return .moved(held: frame) }
      guard let frame, session != nil else { return .dropped }
      heardAt = .now
      pingedAt = nil
      pingAnswerLimit = nil
      pingEarlyCompareLimit = nil
      pingEarlyCompared = false
      let message: NoiseChannel.Message?
      do {
        message = try session!.channel.open(frame)
      } catch let unreadable as NoiseChannel.Unreadable {
        // Only what it answers fails. While the session is taken back it comes again after the welcome.
        if !reclaiming { received(unreadable) }
        continue
      } catch {
        Logger.remote.error("The channel ended: \(String(describing: error))")
        return .dropped
      }
      if reclaiming {
        // The host's welcome takes the session back; what came before it comes again after it.
        guard case .json(let value)? = message else { continue }
        switch value["type"]?.stringValue {
        case "welcome":
          guard let welcome = Welcome(json: value) else { return .dropped }
          reclaiming = false
          return .reclaimed(welcome)
        case "ping":
          sendJSON(["type": "pong"])
        case "closing":
          return .closing(value["reason"]?.stringValue.flatMap(ClosingReason.init(rawValue:)))
        default:
          break
        }
        continue
      }
      let value: JSONValue
      switch message {
      case .bytes(let stream, let data)?:
        received(data, on: stream)
        counted(bytes: data.count)
        continue
      case .json(let json)?: value = json
      case nil: continue
      }
      let type = value["type"]?.stringValue
      if type != "closing" && type != "ping" && type != "pong" { counted() }
      switch type {
      case "response":
        if let wire = value["id"]?.intValue, let id = inFlight.removeValue(forKey: wire) {
          sayPlace(of: id)
          received(value["result"] ?? .null, for: id)
        }
      case "response.stream":
        if let wire = value["id"]?.intValue, let id = inFlight.removeValue(forKey: wire) {
          // Its place is where it starts: events come between its parts, and are not in it.
          sayPlace(of: id)
          receivedStreamedResponse(value, for: id)
        }
      case "error":
        if let wire = value["id"]?.intValue, let id = inFlight.removeValue(forKey: wire) {
          finish(id, .failure(Self.hostError(value["error"])))
        }
      case "stream.end":
        if let stream = Self.streamId(value["stream"]) { ended(stream) }
      case "stream.cancel":
        if let stream = Self.streamId(value["stream"]) { gaveUp(stream, value["error"]) }
      case "terminal":
        if case .bool(let allowed) = value["allowed"] { continuation.yield(.terminal(allowed: allowed)) }
      case "terminals.restarted":
        var ids: [String] = []
        if case .array(let items) = value["ids"] { ids = items.compactMap(\.stringValue) }
        continuation.yield(.terminalsRestarted(ids))
      case "event":
        continuation.yield(.event(value["event"] ?? .null))
      case "addresses":
        if session != nil { remember(Welcome.addresses(value["addresses"]), at: session?.address) }
        // As when the host starts listening directly, or joined a network this device is on.
        if session?.reach.isRelay == true { compareSoon(timing.compareAfter) }
      case "renamed":
        if let name = value["name"]?.stringValue {
          host.deviceName = name
          keep()
          continuation.yield(.deviceName(name))
        }
      case "host.renamed":
        // A name the welcome could not carry is ignored.
        if let name = value["name"]?.stringValue, isHostName(name) {
          host.name = name
          keep()
          continuation.yield(.host(host))
        }
      case "relay":
        // The host moves to another relay, or to none, before it leaves the one it used: the next
        // round goes through the new one. A relay this side cannot read is ignored.
        if let moved = value["relay"] {
          if case .null = moved {
            host.relay = nil
          } else if let next = HostRelay(json: moved) {
            host.relay = next
          } else {
            continue
          }
          host.lastRelay = nil
          keep()
          continuation.yield(.host(host))
        }
      case "resync":
        continuation.yield(.resync)
      case "relay.regions":
        if let regions = relay?.regions, session?.features.contains(RelayRegions.channelFeature) == true {
          let hostId = host.id
          Task { await regions.hostRegions(hostId, message: value) }
          // The host may be signed in to a faster or preferred region now.
          if session?.reach.isRelay == true { compareSoon(timing.compareAfter) }
        }
      case "relay.own":
        let mainOrigin = relay?.main ?? Relay.main
        let knownOfficial = await relay?.regions?.officialOrigins() ?? []
        if let message = RelayOwnMessage(json: value, main: mainOrigin, officialOrigins: knownOfficial) {
          let hostId = host.id
          if var updated = host.relay {
            var changedHost = false
            let nextOwns = message.owns?.map(\.endpoint)
            if message.own != updated.own {
              updated.own = message.own
              changedHost = true
            }
            if let nextOwns {
              let normalizedOwns: [OwnRelayEndpoint]? = nextOwns.isEmpty ? nil : nextOwns
              if normalizedOwns != updated.owns {
                updated.owns = normalizedOwns
                changedHost = true
              }
            } else if message.own == nil && updated.owns != nil {
              updated.owns = nil
              changedHost = true
            }
            if let nextGroups = message.groups, nextGroups != updated.groups {
              updated.groups = nextGroups
              changedHost = true
            }
            if let nextPolicy = message.policy, nextPolicy != updated.policy {
              updated.policy = nextPolicy
              changedHost = true
            }
            if changedHost {
              host.relay = updated
              standbyJoinEpoch += 1
              keep()
              continuation.yield(.host(host))
              if let standby, !(await standbyReachAllowed(standby.reach)) {
                self.standby = nil
                standby.close()
              }
            }
          }
          if let regions = relay?.regions {
            Task { await regions.hostOwnRelay(hostId, message: message) }
          }
          if session?.reach.isRelay == true {
            compareSoon(timing.compareAfter)
            Task { await scheduleFailbackCheck() }
          }
        }
      case "ping":
        if session?.version ?? 0 >= keepaliveVersion { sendJSON(["type": "pong"]) }
      case "pong":
        // 单次保活 ping 超过中位数两倍时，受最小比较间隔（默认 2 分钟）冷却约束，防止抖动网络反复重握手。
        if let sent = pingSentAt, let reach = session?.reach {
          pingSentAt = nil
          if times.sample(reach.pathKey, .now - sent) {
            compareSoon(compareSchedule.slowPingDelay(at: .now))
          }
        }
      case "closing":
        // A reason this side does not know yet reconnects as after a drop.
        return .closing(value["reason"]?.stringValue.flatMap(ClosingReason.init(rawValue:)))
      default:
        if P2pMessage.isP2pMessage(value) {
          if let signal = P2pMessage(json: value) {
            p2pOffers[signal.id]?.signal(signal)
          }
          continue
        }
        // What a newer host adds is ignored.
        continue
      }
    }
    return .dropped
  }

  // MARK: Relay regions

  /// Refreshes official relay region metadata on the live session, standby, and aside connections
  /// whenever verified region lists update (for example, once a bare-IP node's name arrives).
  private func refreshReach() async {
    guard !stopped, !ended, let regions = relay?.regions else { return }
    let main = relay?.main ?? Relay.main

    if let current = session?.reach, case .relay(let origin, _, _, false) = current {
      let updated = await Self.officialReach(origin: origin, main: main, regions: regions)
      if var activeSession = session, case .relay(let activeOrigin, _, _, false) = activeSession.reach,
        activeOrigin == origin, activeSession.reach != updated
      {
        activeSession.reach = updated
        session = activeSession
        say(updated)
      }
    }

    for kept in [standby, aside] {
      guard let kept, case .relay(let origin, _, _, false) = kept.reach else { continue }
      let updated = await Self.officialReach(origin: origin, main: main, regions: regions)
      if case .relay(let latestOrigin, _, _, false) = kept.reach, latestOrigin == origin, kept.reach != updated {
        kept.updateReach(updated)
      }
    }
  }

  /// Tells a host that hears of them this device's fastest relay regions, once timed, and again
  /// when they change.
  private func sendPreference() async {
    guard let regions = relay?.regions, session?.features.contains(RelayRegions.channelFeature) == true else {
      return
    }
    let current = connection
    guard let prefer = await regions.preferMessage(), connection == current, session != nil, prefer != sentPrefer
    else { return }
    sentPrefer = prefer
    sendJSON(prefer)
  }

  /// Re-evaluates active paths and standby connections when the relay preference changes.
  /// Only rotates a direct connection's standby socket when this host has a non-nil preferred
  /// origin that differs from the current standby (or when per-host official preference rejects an
  /// own-relay standby), avoiding unnecessary standby churn on unrelated hosts.
  private func preferenceChanged() async {
    guard !stopped, !ended else { return }
    let preferred = await currentPreferredOrigin()
    let knownOfficial = await relay?.regions?.officialOrigins() ?? []
    if let standby {
      let standbyOrigin: String? = if case .relay(let origin, _, _, _) = standby.reach { origin } else { nil }
      let violatesOfficialPreference =
        (host.relayRoutePreference == .official || host.relayRoutePreference == .preferOfficial
          || host.relayRoutePreference == .preferCommunity)
        && (relay?.allowed() ?? false)
        && host.relay?.isOwn(main: relay?.main ?? Relay.main, officialOrigins: knownOfficial) == false
        && !onKettuRelay(standby.reach)
      if (preferred != nil && standbyOrigin != preferred) || violatesOfficialPreference {
        standby.close()
        self.standby = nil
        Task { await joinStandby() }
      }
    }
    if session?.reach.isRelay == true {
      compareSoon(.zero)
    } else if standby == nil, session?.reach.isRelay == false {
      Task { await joinStandby() }
    }
  }

  /// A relay the channel goes through says its region drains: official drains report to
  /// `RelayRegionService` while owner-hosted relay drains only trigger local path failover.
  private func regionDrained(_ origin: String, isOwn: Bool) async {
    if !isOwn {
      await relay?.regions?.drained(origin)
    } else {
      await relay?.regions?.failed(origin: origin)
    }
    times.failed(HostReach.relay(origin: origin, region: nil, own: isOwn).pathKey)
    for kept in [aside, standby] {
      if let kept, case .relay(origin, _, _, isOwn) = kept.reach { kept.close() }
    }
    guard case .relay(origin, _, _, isOwn)? = session?.reach else { return }
    Logger.remote.info("The relay region drains; moving off it")
    let current = connection
    if await compareNow(failing: true) { return }
    if connection == current, case .relay(origin, _, _, isOwn)? = session?.reach { session?.transport.close() }
  }

  // MARK: The session

  /// One more of the host's messages came, `bytes` long when it was stream bytes; a host of
  /// version 2 hears of it at once after a burst, otherwise a moment after the last one.
  private func counted(bytes: Int = 0) {
    guard let session, session.version >= resumeVersion else { return }
    received += 1
    unacked += 1
    unackedBytes += bytes
    if unacked >= Self.ackEvery || unackedBytes >= Self.ackBytes { return acknowledge() }
    guard ackTimer == nil else { return }
    ackTimer = Task { [weak self, timing] in
      guard (try? await Task.sleep(for: timing.ack)) != nil else { return }
      await self?.acknowledge()
    }
  }

  private func acknowledge() {
    ackTimer?.cancel()
    ackTimer = nil
    guard unacked > 0, session != nil else { return }
    unacked = 0
    unackedBytes = 0
    sendJSON(["type": "ack", "received": .int(received)])
  }

  /// True while a keepalive ping is outstanding and nothing has been heard since it was sent.
  private var isPingPending: Bool {
    guard let pinged = pingedAt else { return false }
    return heardAt < pinged
  }

  private func activeWaitingQuiet(for session: Session) -> Duration {
    session.reach.isRelay ? timing.relayWaitingQuiet : timing.waitingQuiet
  }

  private func activeWaitingAnswer(for session: Session) -> Duration {
    session.reach.isRelay ? timing.relayWaitingAnswer : timing.waitingAnswer
  }

  private func activeEarlyCompareLimit(for session: Session, waiting: Bool, answerLimit: Duration) -> Duration? {
    guard waiting, session.reach.isRelay else { return nil }
    let early = timing.relayWaitingEarlyCompare
    guard early > .zero, early < answerLimit else { return nil }
    return early
  }

  private func nextPingAt(for session: Session, waiting: Bool) -> ContinuousClock.Instant {
    let idleAt = heardAt + timing.quiet
    guard waiting else { return idleAt }
    let base = waitingSince.map { max(heardAt, $0) } ?? heardAt
    return min(idleAt, base + activeWaitingQuiet(for: session))
  }

  /// Watches the connection with a host of version 3. Hearing anything only notes the time, so a
  /// busy connection costs no timer; the one timer checks what was heard since its ping, and one
  /// that fires late, as after the app was suspended, pings again rather than judge, since the
  /// answer may be waiting unread. It never ends a connection that answered.
  private func keepAlive(_ connection: Int) {
    heardAt = .now
    pingedAt = nil
    pingAnswerLimit = nil
    pingEarlyCompareLimit = nil
    pingEarlyCompared = false
    waitingSince = nil
    scheduleAlive(connection, at: .now + timing.quiet)
  }

  /// Starts the keepalive's one timer over, to check the connection next at `due`.
  private func scheduleAlive(_ connection: Int, at due: ContinuousClock.Instant) {
    keepalive?.cancel()
    aliveDue = due
    keepalive = Task { [weak self, timing] in
      var due = due
      while true {
        guard (try? await Task.sleep(until: due)) != nil, let self else { return }
        let now = ContinuousClock.now
        guard let next = await self.checkAlive(connection, at: now, late: now - due > timing.answer) else { return }
        due = next
      }
    }
  }

  /// One check of `keepAlive(_:)`: nil once the connection ended, or the time of the next one.
  private func checkAlive(_ connection: Int, at now: ContinuousClock.Instant, late: Bool) -> ContinuousClock.Instant? {
    guard self.connection == connection, let session else { return nil }
    let waiting = awaitsAnswer
    if !waiting { waitingSince = nil }
    let answerIn = pingAnswerLimit ?? (waiting ? activeWaitingAnswer(for: session) : timing.answer)
    let next: ContinuousClock.Instant
    if let pinged = pingedAt, heardAt < pinged, !late {
      let elapsed = now - pinged
      if elapsed >= answerIn {
        Logger.remote.info("The host did not answer a ping; ending the connection")
        // As if the network went, so the session resumes on the next connection.
        session.transport.close()
        aliveDue = nil
        pingAnswerLimit = nil
        pingEarlyCompareLimit = nil
        pingEarlyCompared = false
        return nil
      }
      if let earlyLimit = pingEarlyCompareLimit, !pingEarlyCompared, elapsed >= earlyLimit {
        pingEarlyCompared = true
        earlyCompareConnection = connection
        compareSoon(.zero)
      }
      if let earlyLimit = pingEarlyCompareLimit, !pingEarlyCompared {
        next = pinged + earlyLimit
      } else {
        next = pinged + answerIn
      }
    } else if !late, now < nextPingAt(for: session, waiting: waiting) {
      pingedAt = nil
      pingAnswerLimit = nil
      pingEarlyCompareLimit = nil
      pingEarlyCompared = false
      next = nextPingAt(for: session, waiting: waiting)
    } else {
      pingedAt = now
      pingSentAt = now
      let limit = waiting ? activeWaitingAnswer(for: session) : timing.answer
      let early = activeEarlyCompareLimit(for: session, waiting: waiting, answerLimit: limit)
      pingAnswerLimit = limit
      pingEarlyCompareLimit = early
      pingEarlyCompared = false
      sendJSON(["type": "ping"])
      next = now + (early ?? limit)
    }
    aliveDue = next
    return next
  }

  /// Sends a keepalive ping immediately to verify the connection; `quick: true` (e.g. on network
  /// change) tightens the wait to `timing.waitingAnswer` (3s) so dead sockets fail fast.
  private func pingNow(quick: Bool = false) {
    guard let session else { return }
    let now = ContinuousClock.now
    let waiting = awaitsAnswer
    let limit = quick ? timing.waitingAnswer : (waiting ? activeWaitingAnswer(for: session) : timing.answer)
    let early = quick ? nil : activeEarlyCompareLimit(for: session, waiting: waiting, answerLimit: limit)
    if let pinged = pingedAt, heardAt < pinged {
      // Tighten an already in-flight ping timeout on network change instead of waiting out the full limit.
      guard quick else { return }
      pingAnswerLimit = limit
      pingEarlyCompareLimit = nil
      let due = min(now + limit, pinged + limit)
      if aliveDue == nil || due < aliveDue! {
        scheduleAlive(connection, at: due)
      }
      return
    }
    pingedAt = now
    pingSentAt = now
    pingAnswerLimit = limit
    pingEarlyCompareLimit = early
    pingEarlyCompared = false
    sendJSON(["type": "ping"])
    scheduleAlive(connection, at: now + (early ?? limit))
  }

  /// Whether a request on the connection waits for its answer with nothing of this side's still
  /// going up: a large upload can hold the ping's answer back longer than the quick check allows.
  private var awaitsAnswer: Bool {
    uploads.isEmpty && inFlight.values.contains { calls[$0] != nil }
  }

  /// A request went out: while it waits, a silent connection is checked within seconds instead of
  /// after the idle spell.
  private func expectAnswer() {
    guard let session, session.version >= keepaliveVersion, awaitsAnswer else { return }
    let now = ContinuousClock.now
    if waitingSince == nil { waitingSince = now }
    guard !isPingPending else { return }
    let due = nextPingAt(for: session, waiting: true)
    if let aliveDue, aliveDue <= due { return }
    scheduleAlive(connection, at: due)
  }

  /// How often a host of version 2 may send patches: as they come in the foreground, a batch a
  /// second in the background.
  private func sendPace() {
    guard let session, session.version >= resumeVersion else { return }
    sendJSON(["type": "pace", "ms": .int(foreground ? 0 : backgroundPaceMs)])
  }

  /// The calls of the resumed session to send again: those whose requests the host did not read,
  /// with their uploads, which went with the connection. One given up meanwhile settles instead.
  private func resending(after read: Int) -> [Int] {
    uploads = [:]
    var again: [Int] = []
    for (id, call) in calls where call.connection != nil {
      if let wire = call.wire, wire <= read { continue }
      if let wire = call.wire { inFlight[wire] = nil }
      calls[id]?.wire = nil
      calls[id]?.posted = false
      calls[id]?.uploads = []
      if call.cancelled {
        finish(id, .failure(CancellationError()))
        continue
      }
      again.append(id)
    }
    return again
  }

  /// Gives up the session the host kept once it would keep it no longer, unless a round that
  /// names it is under way, whose welcome says.
  private func expireKept() {
    guard resumeToken != nil, session == nil, !attempting, let keptUntil, ContinuousClock.now >= keptUntil else {
      return
    }
    endSession()
  }

  /// The device session is over: what went on it fails, and the next welcome starts a new one.
  private func endSession() {
    resumeToken = nil
    keptUntil = nil
    keptTimer?.cancel()
    keptTimer = nil
    received = 0
    nextId = 1
    nextStream = 1
    inFlight = [:]
    uploads = [:]
    downloads = [:]
    let lost = calls.filter { $0.value.connection != nil }
    for (id, call) in lost {
      calls[id] = nil
      settle(call, .failure(Self.dropped))
    }
  }

  // MARK: Requests and streams

  /// Sends a call on the connection: its binary values first, each opened as an upload in its
  /// place, then the bytes, then the request that names them.
  private func send(_ id: Int) {
    guard session != nil, var call = calls[id] else { return }
    if Self.binaryValues(in: call.params).contains(where: { $0.count > ByteStreams.maxUpload }) {
      return finish(id, .failure(HostRequestError(code: "invalid_params", message: Self.tooLarge)))
    }
    var streams: [(stream: UInt32, data: Data)] = []
    let params = placing(call.params, into: &streams)
    call.connection = connection
    call.uploads = streams.map(\.stream)
    calls[id] = call
    if streams.isEmpty { return post(id, params) }
    // Opened here and in order, since each id has to be above the last one opened.
    for (stream, data) in streams {
      uploads[stream] = id
      sendJSON(["type": "stream.open", "stream": .int(Int(stream)), "size": .int(data.count)])
    }
    let current = connection
    Task { await upload(id, streams, then: params, on: current) }
  }

  /// The value with each binary value replaced by an upload's ref, the uploads kept in order.
  private func placing(_ value: JSONValue, into streams: inout [(stream: UInt32, data: Data)]) -> JSONValue {
    switch value {
    case .bytes(let data):
      let stream = nextStream
      nextStream += 2
      streams.append((stream, data))
      return ["$stream": .int(Int(stream))]
    case .array(let items):
      var placed: [JSONValue] = []
      for item in items { placed.append(placing(item, into: &streams)) }
      return .array(placed)
    case .object(let object):
      var placed: JSONObject = [:]
      for (key, item) in object { placed[key] = placing(item, into: &streams) }
      return .object(placed)
    default:
      return value
    }
  }

  /// A call's uploads a frame at a time, waiting while the connection is full so other messages
  /// get through, then its request. It stops once the call or its connection ends.
  private func upload(
    _ id: Int, _ streams: [(stream: UInt32, data: Data)], then params: JSONValue, on connection: Int
  ) async {
    for (stream, data) in streams {
      var offset = 0
      while offset < data.count {
        guard let transport = transport(for: id, on: connection) else { return }
        let end = min(offset + Self.bytesPerFrame, data.count)
        guard sendMessage(.bytes(stream: stream, data: data.subdata(in: offset..<end))) else { return }
        offset = end
        await transport.drained(below: Self.highWater)
      }
      guard transport(for: id, on: connection) != nil else { return }
      sendJSON(["type": "stream.end", "stream": .int(Int(stream))])
    }
    guard transport(for: id, on: connection) != nil else { return }
    post(id, params)
  }

  /// The transport while the call and the connection last.
  private func transport(for id: Int, on connection: Int) -> (any Transport)? {
    guard self.connection == connection, calls[id] != nil else { return nil }
    return session?.transport
  }

  private func post(_ id: Int, _ params: JSONValue) {
    guard session != nil, let call = calls[id] else { return }
    let wire = nextId
    nextId += 1
    let request: JSONValue = ["type": "request", "id": .int(wire), "method": .string(call.method), "params": params]
    let frames: [Data]
    do {
      frames = try session!.channel.seal(.json(request))
    } catch NoiseChannel.Failure.tooLong {
      return finish(
        id, .failure(HostRequestError(code: "invalid_params", message: Self.text("The request is too long."))))
    } catch NoiseChannel.Failure.notJSON {
      return finish(
        id, .failure(HostRequestError(code: "invalid_params", message: Self.text("The request is not valid."))))
    } catch {
      // The channel ended; serve() sees the transport close and reconnects.
      session?.transport.close()
      return finish(id, .failure(Self.dropped))
    }
    calls[id]?.posted = true
    calls[id]?.wire = wire
    inFlight[wire] = id
    do {
      for frame in frames { try session!.transport.send(frame) }
      sentAt = .now
      expectAnswer()
    } catch {
      session?.transport.close()
    }
  }

  /// A message whose text broke off after what it is: the call it answers fails alone. Anything
  /// else is lost, so the sessions on screen read their snapshots again.
  private func received(_ unreadable: NoiseChannel.Unreadable) {
    counted()
    let type = unreadable.head["type"]?.stringValue
    if type == "response" || type == "error" {
      if let wire = unreadable.head["id"]?.intValue, let id = inFlight.removeValue(forKey: wire) {
        finish(id, .failure(Self.broken(unreadable.failure)))
      }
      return
    }
    unreadable.failure.log("event", after: .zero)
    continuation.yield(.resync)
  }

  /// Says where a call's answer starts among the messages, before its result can return.
  private func sayPlace(of id: Int) {
    if let mark = calls[id]?.mark { continuation.yield(.answered(mark)) }
  }

  /// A call's result: it settles now, or once the streams it names have come in.
  private func received(_ result: JSONValue, for id: Int) {
    let streams = Self.streamRefs(in: result)
    guard let call = calls[id], !call.cancelled || streams.isEmpty else {
      // Given up meanwhile, and so are its streams.
      for (stream, _) in streams { sendJSON(Self.cancelling(stream)) }
      return finish(id, .failure(CancellationError()))
    }
    guard !streams.isEmpty else { return finish(id, .success(result)) }
    calls[id]?.result = result
    calls[id]?.waiting = Set(streams.map(\.stream))
    for (stream, size) in streams { downloads[stream] = Download(call: id, size: size) }
  }

  /// 处理主机发来的流式大 JSON 回答头（`response.stream`），复用下载流管线分块收集并按需 raw deflate 解压还原。
  private func receivedStreamedResponse(_ message: JSONValue, for id: Int) {
    guard let call = calls[id] else { return }
    guard let stream = Self.streamId(message["stream"]),
      let size = message["size"]?.intValue,
      size >= 0, size <= NoiseChannel.maxMessage,
      downloads[stream] == nil
    else {
      if let stream = Self.streamId(message["stream"]) { sendJSON(Self.cancelling(stream)) }
      return finish(id, .failure(Self.brokenStream("header")))
    }
    let deflated: Bool
    switch message["encoding"]?.stringValue {
    case nil: deflated = false
    case "deflate": deflated = true
    default:
      sendJSON(Self.cancelling(stream))
      return finish(id, .failure(Self.brokenStream("encoding")))
    }
    guard !call.cancelled else {
      sendJSON(Self.cancelling(stream))
      return finish(id, .failure(CancellationError()))
    }
    calls[id]?.waiting = [stream]
    downloads[stream] = Download(call: id, size: size, kind: .response(deflated: deflated))
  }

  private func received(_ data: Data, on stream: UInt32) {
    // Bytes of a stream given up may still be on their way.
    guard downloads[stream] != nil else { return }
    downloads[stream]!.data.append(data)
    guard let download = downloads[stream] else { return }
    let limit = download.size ?? Self.maxUnknownStreamBytes
    guard download.data.count > limit else { return }
    downloads[stream] = nil
    calls[download.call]?.waiting.remove(stream)
    sendJSON(Self.cancelling(stream))
    finish(download.call, .failure(Self.brokenStream("tooLong")))
  }

  private func ended(_ stream: UInt32) {
    guard let download = downloads.removeValue(forKey: stream) else { return }
    calls[download.call]?.waiting.remove(stream)
    if let expected = download.size, download.data.count != expected {
      return finish(download.call, .failure(Self.brokenStream("size")))
    }
    switch download.kind {
    case .field:
      calls[download.call]?.received[stream] = download.data
      guard let call = calls[download.call], call.waiting.isEmpty else { return }
      finish(download.call, .success(Self.filled(call.result ?? .null, call.received)))
    case .response(let deflated):
      let json: Data
      do {
        json = deflated ? try RawDeflate.inflate(download.data, limit: NoiseChannel.maxMessage) : download.data
      } catch {
        let code = error as? NoiseChannel.Failure == .tooLong ? "tooLong" : "malformedDeflate"
        return finish(download.call, .failure(Self.broken(ReplyFailure(stage: .inflate, code: code))))
      }
      do {
        finish(download.call, .success(try JSONValue(parsing: json)))
      } catch {
        let failure = ReplyFailure(stage: .parse, code: String((error as NSError).code))
        finish(download.call, .failure(Self.broken(failure)))
      }
    }
  }

  /// The host gave a stream up: an upload it would not take, or a result it could not finish.
  private func gaveUp(_ stream: UInt32, _ error: JSONValue?) {
    if let id = uploads[stream] { return finish(id, .failure(Self.hostError(error)), gaveUp: stream) }
    guard let download = downloads.removeValue(forKey: stream) else { return }
    calls[download.call]?.waiting.remove(stream)
    finish(download.call, .failure(Self.hostError(error)))
  }

  /// The task that made the request gave it up, and its streams go with it: its uploads before its
  /// request goes out, its result's as they come in or once they would. What else it asked for is
  /// answered as before, since the host does it either way.
  private func cancel(_ id: Int) {
    guard let call = calls[id] else { return }
    if (!call.uploads.isEmpty && !call.posted) || !call.waiting.isEmpty {
      return finish(id, .failure(CancellationError()))
    }
    calls[id]?.cancelled = true
  }

  /// Settles a call once. The streams it leaves behind are given up: its result's still coming
  /// in, and its uploads when its request never went out.
  private func finish(_ id: Int, _ result: Result<JSONValue, any Error>, gaveUp: UInt32? = nil) {
    guard let call = calls.removeValue(forKey: id) else { return }
    for stream in call.waiting {
      downloads[stream] = nil
      sendJSON(Self.cancelling(stream))
    }
    for stream in call.uploads {
      uploads[stream] = nil
      if !call.posted && stream != gaveUp { sendJSON(Self.cancelling(stream)) }
    }
    if !awaitsAnswer { waitingSince = nil }
    settle(call, result)
  }

  /// Gives a call its result, with a line in the log for one that failed.
  private func settle(_ call: Call, _ result: Result<JSONValue, any Error>) {
    if case .failure(let error) = result { ReplyFailure(error)?.log(call.method, after: .now - call.asked) }
    call.pending.resume(with: result)
  }

  /// Sends one message; false once it cannot, which ends the connection.
  @discardableResult
  private func sendMessage(_ message: NoiseChannel.Message) -> Bool {
    guard session != nil else { return false }
    do {
      for frame in try session!.channel.seal(message) { try session!.transport.send(frame) }
      sentAt = .now
      return true
    } catch {
      session?.transport.close()
      return false
    }
  }

  @discardableResult
  private func sendJSON(_ value: JSONValue) -> Bool { sendMessage(.json(value)) }

  private static func cancelling(_ stream: UInt32) -> JSONValue {
    ["type": "stream.cancel", "stream": .int(Int(stream))]
  }

  private static func streamId(_ value: JSONValue?) -> UInt32? {
    value?.intValue.flatMap(UInt32.init(exactly:))
  }

  /// The binary values in a request's params.
  private static func binaryValues(in value: JSONValue) -> [Data] {
    switch value {
    case .bytes(let data): [data]
    case .array(let items): items.flatMap(binaryValues)
    case .object(let object): object.values.flatMap(binaryValues)
    default: []
    }
  }

  /// A result's streams, `{"$stream": id, "size": n}` (or `{"$stream": id}` when length is unknown) where a binary value goes.
  private static func streamRefs(in value: JSONValue) -> [(stream: UInt32, size: Int?)] {
    switch value {
    case .object(let object):
      if let ref = streamRef(object) { return [ref] }
      return object.values.flatMap(streamRefs)
    case .array(let items): return items.flatMap(streamRefs)
    default: return []
    }
  }

  private static func streamRef(_ object: JSONObject) -> (stream: UInt32, size: Int?)? {
    guard let stream = streamId(object["$stream"]) else { return nil }
    if object.count == 1 { return (stream, nil) }
    guard object.count == 2, let size = object["size"]?.intValue, size >= 0 else { return nil }
    return (stream, size)
  }

  /// The result with each stream's bytes in its ref's place.
  private static func filled(_ value: JSONValue, _ received: [UInt32: Data]) -> JSONValue {
    switch value {
    case .object(let object):
      if let ref = streamRef(object) { return .bytes(received[ref.stream] ?? Data()) }
      return .object(object.mapValues { filled($0, received) })
    case .array(let items): return .array(items.map { filled($0, received) })
    default: return value
    }
  }

  /// Forgets the connection. A session the host keeps goes on with the next one, until the host
  /// would keep it no longer; otherwise the host will never answer or stream what is still on it.
  private func drop(keepingSession keep: Bool = false) {
    if session != nil { lastOnline = .now }
    closeConnection()
    // A connection kept beside it goes with the session, and with a path that failed with it.
    closeAsides()
    closeP2pConnections()
    guard keep else { return endSession() }
    let kept = foreground ? timing.resume : timing.backgroundResume
    keptUntil = ContinuousClock.now + kept
    keptTimer?.cancel()
    keptTimer = Task { [weak self] in
      guard (try? await Task.sleep(for: kept)) != nil else { return }
      await self?.expireKept()
    }
  }

  /// Ends the connection, leaving the session to the next one; `closingTransport` false when the
  /// transport goes on elsewhere.
  private func closeConnection(closingTransport: Bool = true) {
    if closingTransport { session?.transport.close() }
    session = nil
    connection += 1
    pingSentAt = nil
    reclaiming = false
    reclaimed = nil
    keepalive?.cancel()
    keepalive = nil
    aliveDue = nil
    pingedAt = nil
    pingAnswerLimit = nil
    pingEarlyCompareLimit = nil
    pingEarlyCompared = false
    waitingSince = nil
    earlyCompareConnection = nil
    // The hello that resumes the session says the count instead.
    ackTimer?.cancel()
    ackTimer = nil
    unacked = 0
    unackedBytes = 0
  }

  private func end() {
    ended = true
    endQuiet(showing: false)
    setState(.unreachable)
  }

  /// The host ended the connection for `reason`; a host that removed this device is kept so, and
  /// one of another account is marked as not the account the hello named.
  private func hostClosed(_ reason: ClosingReason) {
    if reason == .removed && !host.wasRemoved {
      host.wasRemoved = true
      keep()
    }
    if reason == .otherAccount, let sentAccount, pairing == nil {
      host.refusedAccount = sentAccount
      refusedTriedAt = .now
      keep()
      continuation.yield(.host(host))
    }
    continuation.yield(.closing(reason))
  }

  private func failQueued() {
    let waiting = queued
    queued = []
    for id in waiting {
      if let call = calls.removeValue(forKey: id) { settle(call, .failure(Self.offline)) }
    }
  }

  private func remember(_ welcome: Welcome, via reach: HostReach) {
    latestAttachSnapshot = DaemonAttachSnapshot(
      account: welcome.account,
      deviceId: welcome.deviceId,
      features: welcome.features,
      daemon: welcome.daemon
    )
    host.name = welcome.name
    host.platform = welcome.platform
    host.version = welcome.hostVersion
    host.account = welcome.account
    host.refusedAccount = nil
    if let name = welcome.deviceName {
      host.deviceName = name
      continuation.yield(.deviceName(name))
    }
    // A host that no longer uses the relay names none, and is reached directly alone; while
    // pairing, the code's relay stands in for a welcome that names none.
    host.relay = welcome.relay ?? pairing?.relay
    if case .relay(let origin, _, _, _) = reach { host.lastRelay = origin }
    // While pairing, the code's addresses stand in for a welcome that lists none.
    let addresses = welcome.addresses.isEmpty ? pairing?.addresses ?? [] : welcome.addresses
    var direct: DirectAddress?
    if case .direct(let address) = reach { direct = address }
    remember(addresses, at: direct)
  }

  /// 在通过 `account.attach` 成功为未登录 daemon 挂载账号后，同步更新本地主机缓存与快照。
  public func markDaemonAccountAttached(_ accountId: String) {
    host.account = accountId
    host.refusedAccount = nil
    if var snapshot = latestAttachSnapshot {
      snapshot.account = accountId
      latestAttachSnapshot = snapshot
    }
    keep()
    continuation.yield(.host(host))
  }

  /// Keeps the host's addresses for the next connection, and the one this connection used when
  /// the host does not list it, as a loopback or forwarded address.
  private func remember(_ addresses: [DirectAddress], at address: DirectAddress?) {
    var addresses = addresses
    if let address, !addresses.contains(where: { $0.key == address.key }) { addresses.append(address) }
    host.addresses = addresses
    keep()
  }

  // MARK: Data Lane & WebRTC P2P

  /// Returns a snapshot of connection parameters for dialing an independent `role: "data"` lane.
  public func dataLaneContext() async -> DataLaneContext {
    let main = relay?.main ?? Relay.main
    let knownOfficial = await relay?.regions?.officialOrigins() ?? []
    let ownEndpoints: [RelayEndpoint]
    let allowedRdRelays: [RelayEndpoint]
    let rdRelayMode: RelayRoutingMode
    if let hostRelay = host.relay {
      if let regions = relay?.regions {
        let owns = await regions.effectiveOwnEndpoints(for: host.id, hostRelay: hostRelay)
        ownEndpoints = owns.map { RelayEndpoint(origin: $0.url, pin: $0.pin, sendsToken: false, group: nil) }
        let includeCloud = relay?.allowed() ?? false
        let rdPlan = await regions.dataLaneRelayEndpoints(
          for: host.id,
          hostRelay: hostRelay,
          includeOfficial: includeCloud,
          policy: .noCommunity,
          routePreference: host.relayRoutePreference)
        allowedRdRelays = rdPlan.endpoints
        rdRelayMode = rdPlan.mode
      } else {
        let owns = hostRelay.ownEndpoints(main: main, officialOrigins: knownOfficial)
        ownEndpoints = owns.map { RelayEndpoint(origin: $0.url, pin: $0.pin, sendsToken: false, group: nil) }
        allowedRdRelays = ownEndpoints
        rdRelayMode = hostRelay.policy?.mode ?? .auto
      }
    } else {
      ownEndpoints = []
      allowedRdRelays = []
      rdRelayMode = .auto
    }
    let isOnCloud = onKettuRelay(session?.reach)
    let isOnBlockedRdRelay: Bool
    if case .relay(let origin, _, _, false)? = session?.reach {
      if let regions = relay?.regions {
        isOnBlockedRdRelay = await regions.cloudRelayGroup(for: origin) != .official
      } else {
        isOnBlockedRdRelay = true
      }
    } else {
      isOnBlockedRdRelay = false
    }
    return DataLaneContext(
      host: host,
      client: helloClient(),
      deviceKey: deviceKey,
      addresses: dialableAddresses,
      connect: connect,
      relay: relay,
      ownRelay: ownEndpoints.first,
      ownRelays: ownEndpoints,
      allowedRdRelays: allowedRdRelays,
      rdRelayMode: rdRelayMode,
      currentReach: session?.reach,
      isOnOfficialRelay: isOnCloud,
      isOnBlockedRdRelay: isOnBlockedRdRelay,
      hostFeatures: session?.features ?? [],
      hasLocalPeers: peers != nil,
      isConnected: !stopped && !ended && session != nil
    )
  }

  /// Opens a WebRTC `kettu-data` DataChannel transport over the active encrypted Control Lane.
  /// Reuses an established PeerConnection when possible and records anonymous daily P2P punch stats.
  public func openP2pDataTransport(bypassBackoff: Bool = false) async throws -> DataChannelTransport {
    guard !stopped, !ended, let session else {
      throw P2pPunchError(reason: .closed, message: "Host session is offline")
    }
    let features = session.features
    guard features.contains(P2PConstants.dataFeature) || features.contains(P2PConstants.feature) else {
      throw P2pPunchError(reason: .unsupported, message: "Host does not support WebRTC P2P")
    }
    guard let system = peers else {
      throw P2pPunchError(reason: .unsupported, message: "Peer-to-peer transport is unavailable")
    }
    try Task.checkCancellation()

    if let active = activePeer, active.isReusable {
      do {
        let transport = try await active.openChannel(.data)
        if Task.isCancelled {
          transport.close()
          throw CancellationError()
        }
        p2pBackoff.recordSuccess()
        await relay?.regions?.recordP2pPunch(opened: true)
        return transport
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        activePeer = nil
      }
    }

    if bypassBackoff {
      p2pBackoff.reset()
    } else if !p2pBackoff.canAttempt() {
      let waitMs = p2pBackoff.retryAfterMs()
      throw P2pPunchError(
        reason: .rateLimited,
        message: "P2P punch cooling down (\(waitMs)ms)",
        retryAfterMs: waitMs
      )
    }

    let currentConnection = connection
    let (signalStream, signalContinuation) = AsyncStream.makeStream(of: P2pMessage.self)
    let forwarder = Task { [weak self] in
      for await message in signalStream {
        await self?.sendP2pMessage(message, onConnection: currentConnection)
      }
    }
    let offer = PeerOffer(system: system, label: .data) { message in
      signalContinuation.yield(message)
    }
    p2pOffers[offer.id] = offer

    defer {
      p2pOffers[offer.id] = nil
      signalContinuation.finish()
    }

    do {
      let transport = try await offer.waitForOpen()
      if Task.isCancelled {
        transport.close()
        offer.close()
        forwarder.cancel()
        throw CancellationError()
      }
      activePeer = offer
      p2pBackoff.recordSuccess()
      await relay?.regions?.recordP2pPunch(opened: true)
      return transport
    } catch is CancellationError {
      offer.close()
      forwarder.cancel()
      throw CancellationError()
    } catch {
      let punchError =
        (error as? P2pPunchError)
        ?? P2pPunchError(reason: .iceFailed, message: error.localizedDescription)
      p2pBackoff.recordFailure(reason: punchError.reason)
      await relay?.regions?.recordP2pPunch(opened: false, reason: punchError.reason)
      throw punchError
    }
  }

  /// Closes any active or in-flight WebRTC P2P connections (e.g. on backgrounding or disconnect).
  public func closeP2pConnections() {
    let pending = Array(p2pOffers.values)
    p2pOffers.removeAll()
    for offer in pending { offer.close() }
    activePeer?.close()
    activePeer = nil
  }

  private func sendP2pMessage(_ message: P2pMessage, onConnection expected: Int) {
    guard !stopped, !ended, connection == expected, session != nil else { return }
    sendJSON(message.json)
  }

  // MARK: Notifications

  /// `notifications.get`: this device's notifications on the host, from protocol 4 on a host
  /// whose welcome offers `Push.feature`. The host's signing key is kept with it.
  public func notifications() async throws -> NotificationsState {
    try await notificationsRequest("notifications.get", .null)
  }

  /// `notifications.set`: this device's push target and choices on the host, as `notifications()`.
  public func setNotifications(_ update: NotificationsUpdate) async throws -> NotificationsState {
    try await notificationsRequest("notifications.set", update.json)
  }

  private func notificationsRequest(_ method: String, _ params: JSONValue) async throws -> NotificationsState {
    let result: JSONValue
    do {
      result = try await request(method, params)
    } catch let error as HostRequestError where error.code == "unavailable" {
      throw PushError.unsupported
    }
    guard let state = NotificationsState(json: result) else { throw PushError.invalidState }
    // A host on the relay is known by the same key there, so its notifications name the same id.
    if let relay = host.relay, relay.id != state.hostId { throw PushError.invalidState }
    if host.signingKey != state.hostKey {
      host.signingKey = state.hostKey
      keep()
    }
    return state
  }

  private func keep() {
    do {
      try store?.save(host)
    } catch {
      Logger.remote.error("Could not keep the host: \(error.localizedDescription)")
    }
  }

  // MARK: State

  /// What a host reached by no route shows as: offline when the relay said so, else unreachable.
  private var missedState: ConnectionState {
    missed == .hostOffline ? .hostOffline(since: lastOnline) : .unreachable
  }

  /// Says how the channel reaches the host, once it changes, or `always`.
  private func say(_ next: HostReach, always: Bool = false) {
    guard always || next != reach else { return }
    reach = next
    continuation.yield(.reach(next))
  }

  private func setState(_ next: ConnectionState) {
    guard next != state else { return }
    state = next
    reconnectingTimer?.cancel()
    reconnectingTimer = nil
    if next == .reconnecting {
      reconnectingTimer = Task { [weak self, timing] in
        guard (try? await Task.sleep(for: timing.reconnecting)) != nil else { return }
        await self?.reconnectingTimedOut()
      }
    }
    switch next {
    case .unreachable, .hostOffline: failQueued()
    case .connecting, .connected, .reconnecting: break
    }
    continuation.yield(.state(next))
  }

  private func reconnectingTimedOut() {
    if state == .reconnecting { setState(missedState) }
  }

  /// Whether the app came back to the foreground a moment ago.
  private var isReturning: Bool {
    cameForwardAt.map { ContinuousClock.now - $0 < timing.returning } ?? false
  }

  /// Shows the quiet drop as reconnecting unless the session is back within `returning`.
  private func showQuietDrop() {
    quietTimer?.cancel()
    quietTimer = Task { [weak self, timing] in
      guard (try? await Task.sleep(for: timing.returning)) != nil else { return }
      await self?.endQuiet(showing: true)
    }
  }

  /// Ends a quiet drop: shown as reconnecting when it lasted, or gone once the session is back.
  private func endQuiet(showing: Bool) {
    quietTimer?.cancel()
    quietTimer = nil
    guard quiet else { return }
    quiet = false
    if showing && session == nil { setState(.reconnecting) }
  }

  /// Waits for `duration`, or until woken when nil; `wake()` ends it early.
  private func sleep(_ duration: Duration?) async {
    await withCheckedContinuation { continuation in
      sleeping = continuation
      if let duration {
        sleepTimer = Task { [weak self] in
          guard (try? await Task.sleep(for: duration)) != nil else { return }
          await self?.wake()
        }
      }
    }
  }

  private func wake() {
    sleepTimer?.cancel()
    sleepTimer = nil
    sleeping?.resume()
    sleeping = nil
  }

  // MARK: Errors

  private static func text(_ key: String.LocalizationValue) -> String { t(key) }

  private static var offline: HostRequestError {
    HostRequestError(code: "offline", message: text("The host is offline."))
  }

  private static var dropped: HostRequestError {
    HostRequestError(code: "host_restarted", message: text("The connection to the host dropped."))
  }

  private static func brokenStream(_ code: String) -> HostRequestError {
    broken(ReplyFailure(stage: .receive, code: code))
  }

  private static func broken(_ failure: ReplyFailure) -> HostRequestError {
    HostRequestError(code: "internal", message: text("The host sent bytes that do not add up."), reply: failure)
  }

  /// Also what the app says before it tries.
  public static var tooLarge: String { text("Larger than 20 MB, the most a computer takes.") }

  private static func hostError(_ error: JSONValue?) -> HostRequestError {
    HostRequestError.from(hostError: error, fallbackMessage: text("The host sent a malformed error."))
  }
}
