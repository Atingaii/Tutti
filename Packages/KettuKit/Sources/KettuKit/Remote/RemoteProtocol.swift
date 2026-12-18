import Darwin
import Foundation

// What a device and the host say on the channel around the host protocol: the device's hello, the
// host's welcome, the device's name, and why the host ends a connection. After the welcome, the
// channel's other JSON messages are the host protocol's requests, responses and events, as a
// window's port carries them.

/// The newest protocol version this side speaks; one number covers every change on the channel.
/// Version 4 added this device's notifications (`Push`).
let protocolVersion = 4
/// The oldest version this side still speaks.
let minProtocolVersion = 1
/// The first version whose device sessions outlive their connection: the hello may resume one,
/// the device acknowledges what it receives and asks for a pace, and the host may ask it to resync.
let resumeVersion = 2
/// The pace a device in the background asks for: a batch of patches a second.
let backgroundPaceMs = 1000
/// The first version whose sides keep each connection alive: a side that hears nothing for a
/// while sends `ping`, the other answers `pong`, and silence after a ping ends the connection.
/// Both belong to the connection, so neither is counted, kept for resuming or acknowledged.
let keepaliveVersion = 3

/// A direct address of a host: a host name or an IP address, and a TCP port.
public struct DirectAddress: Codable, Hashable, Sendable {
  public var host: String
  public var port: Int

  public init(host: String, port: Int) {
    self.host = host
    self.port = port
  }

  /// The address in a message, or nil when it is not one.
  init?(json: JSONValue) {
    guard let host = json["host"]?.stringValue, !host.isEmpty, host.count <= 253,
      let port = json["port"]?.intValue, (1...65535).contains(port)
    else { return nil }
    self.init(host: host, port: port)
  }

  /// One key per address, the same for a host name in another case.
  var key: String { "\(host.lowercased()) \(port)" }

  /// 判断地址是否为仅在局域网或本机可达的私有地址（RFC 1918 私有 IPv4、链路本地、回环、IPv6 ULA/链路本地以及 `.local` 域名）。
  /// 在仅蜂窝网络下应跳过此类地址，直接尝试中继或公网直连地址。
  public var isPrivateLAN: Bool {
    Self.isPrivateLANHost(host)
  }

  /// 纯函数：判断给定主机名或 IP 字符串是否为局域网/私有地址。
  public static func isPrivateLANHost(_ rawHost: String) -> Bool {
    var candidate = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !candidate.isEmpty else { return false }
    // 去掉方括号（如 `[fd00::1]`）与 IPv6 zone identifier（如 `fe80::1%en0`）
    if candidate.hasPrefix("["), candidate.hasSuffix("]"), candidate.count >= 2 {
      candidate = String(candidate.dropFirst().dropLast())
    }
    if let percent = candidate.firstIndex(of: "%") {
      candidate = String(candidate[..<percent])
    }
    let lowered = candidate.lowercased()
    let withoutTrailingDot = lowered.hasSuffix(".") ? String(lowered.dropLast()) : lowered
    if withoutTrailingDot == "localhost" || withoutTrailingDot.hasSuffix(".local") {
      return true
    }

    // 检查 IPv4
    var ipv4 = in_addr()
    if inet_pton(AF_INET, candidate, &ipv4) == 1 {
      return isPrivateIPv4(ipv4.s_addr)
    }

    // 检查 IPv6（含 IPv4-mapped IPv6 如 `::ffff:192.168.1.1`）
    var ipv6 = in6_addr()
    if inet_pton(AF_INET6, candidate, &ipv6) == 1 {
      let bytes = withUnsafeBytes(of: &ipv6) { Array($0) }
      guard bytes.count == 16 else { return false }
      // 回环 `::1` 或未指定 `::`
      if bytes.prefix(15).allSatisfy({ $0 == 0 }) && (bytes[15] == 1 || bytes[15] == 0) {
        return true
      }
      // ULA `fc00::/7`（含 `fd00::/8`）
      if (bytes[0] & 0xfe) == 0xfc {
        return true
      }
      // 链路本地 `fe80::/10`
      if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 {
        return true
      }
      // IPv4-mapped IPv6 `::ffff:a.b.c.d`
      if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
        let mapped =
          UInt32(bytes[12]) | (UInt32(bytes[13]) << 8) | (UInt32(bytes[14]) << 16) | (UInt32(bytes[15]) << 24)
        return isPrivateIPv4(mapped)
      }
      return false
    }

    return false
  }

  /// 检查网络字节序 IPv4 是否属于私有/局域网或回环地址段。
  private static func isPrivateIPv4(_ networkOrderAddr: UInt32) -> Bool {
    let b0 = UInt8(networkOrderAddr & 0xff)
    let b1 = UInt8((networkOrderAddr >> 8) & 0xff)
    // 10.0.0.0/8（RFC 1918）
    if b0 == 10 { return true }
    // 172.16.0.0/12（RFC 1918）
    if b0 == 172 && (b1 & 0xf0) == 16 { return true }
    // 192.168.0.0/16（RFC 1918）
    if b0 == 192 && b1 == 168 { return true }
    // 169.254.0.0/16（链路本地）
    if b0 == 169 && b1 == 254 { return true }
    // 127.0.0.0/8（回环）或 0.0.0.0/8
    if b0 == 127 || b0 == 0 { return true }
    return false
  }
}

/// Whether a host's name is one its welcome may carry: 1 to 256 UTF-16 code units, as the hosts
/// count them.
func isHostName(_ name: String) -> Bool { (1...256).contains(name.utf16.count) }

/// What the device says it is in its hello.
public struct ClientInfo: Sendable, Hashable {
  /// `ios`, `android`, `web`, or `desktop`.
  public var kind: String
  public var version: String
  /// Human-readable OS name with version when known (e.g. `"iOS 27.3"`, `"iPadOS 27.3"`, `"macOS 27.0.1"`).
  public var platform: String
  /// The id of the Kettu account the device is signed in to; nil while signed out.
  public var account: String?

  public init(kind: String = "ios", version: String, platform: String, account: String? = nil) {
    self.kind = kind
    self.version = version
    self.platform = platform
    self.account = account
  }
}

/// Whether a text is an account id the hosts take in a hello or a welcome: 1 to 128 UTF-16 code
/// units without control characters.
public func isAccountId(_ text: String) -> Bool {
  (1...128).contains(text.utf16.count)
    && !text.unicodeScalars.contains { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) }
}

/// Why the host ends a connection, from its last message on it.
public enum ClosingReason: String, Sendable, Hashable, CaseIterable {
  /// The device speaks only versions older than the host's oldest: update the app.
  case updateClient = "update_client"
  /// The device speaks only versions newer than the host's newest: update Kettu on the host.
  case updateHost = "update_host"
  /// The device broke the protocol, as with a malformed hello.
  case invalid
  /// The device was removed from the host.
  case removed
  /// The owner did not add the device that paired with the code, which is void now.
  case rejected
  /// The owner turned remote access off.
  case remoteOff = "remote_off"
  /// Kettu on the host is quitting or restarting.
  case stopping
  /// The host cannot run sessions now, as while its agent host restarts.
  case unavailable
  /// The host is signed in to another Kettu account than the one the hello named.
  case otherAccount = "other_account"

  /// Whether connecting again can work without the user doing anything.
  public var reconnects: Bool {
    switch self {
    case .remoteOff, .stopping, .unavailable: true
    case .updateClient, .updateHost, .invalid, .removed, .rejected, .otherAccount: false
    }
  }

  /// The host removed this device or did not add it, so nothing the device kept of the host stays.
  public var forgetsDevice: Bool { self == .removed || self == .rejected }
}

/// 协议扩展能力标识：表示对端 daemon 支持通过 `account.attach` 挂载代签发账号凭证。
public let accountAttachFeature = "account-attach"

/// daemon 在 `welcome` 中附带的运行模式与客户端元数据。
public struct WelcomeDaemon: Sendable, Hashable {
  /// 当对端仅启用自建中继且关闭官方中继时为 true（豁免强制登录与官方额度计数）。
  public var ownRelayOnly: Bool
  public var clientInfo: DaemonClientInfo

  public init(ownRelayOnly: Bool, clientInfo: DaemonClientInfo) {
    self.ownRelayOnly = ownRelayOnly
    self.clientInfo = clientInfo
  }

  init?(json: JSONValue?) {
    guard let json, let ownRelayOnly = json["ownRelayOnly"]?.boolValue,
      let info = json["clientInfo"], info["kind"]?.stringValue == "daemon",
      let name = info["name"]?.stringValue, !name.isEmpty,
      let os = info["os"]?.stringValue, !os.isEmpty,
      let arch = info["arch"]?.stringValue, !arch.isEmpty,
      let version = info["version"]?.stringValue, !version.isEmpty
    else { return nil }
    let user = info["user"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    self.ownRelayOnly = ownRelayOnly
    self.clientInfo = DaemonClientInfo(name: name, os: os, arch: arch, version: version, user: user)
  }
}

/// 通道最近一次 `welcome` 中与 daemon 账号挂载相关的状态快照。
public struct DaemonAttachSnapshot: Sendable, Hashable {
  public var account: String?
  public var deviceId: String?
  public var features: Set<String>
  public var daemon: WelcomeDaemon?

  public init(account: String?, deviceId: String?, features: Set<String>, daemon: WelcomeDaemon?) {
    self.account = account
    self.deviceId = deviceId
    self.features = features
    self.daemon = daemon
  }
}

/// The host's answer to a hello it can serve.
struct Welcome: Sendable, Hashable {
  var version: Int
  var name: String
  var platform: String
  var hostVersion: String
  /// What the host offers beyond the base protocol.
  var features: Set<String>
  var terminal: Bool
  var addresses: [DirectAddress]
  /// The host's id on the Kettu relay and the relays it signs in to, while it uses the relay; a
  /// host that does not, or is older than the relay, sends none.
  var relay: HostRelay?
  /// 本设备在主机上的唯一设备标识（用于新配对失败回滚时自清理）。
  var deviceId: String?
  /// This device's name on the host.
  var deviceName: String?
  /// The id of the Kettu account the host is signed in to; nil while it is signed out or in Local
  /// mode, and from hosts before accounts were named.
  var account: String?
  /// 对端为 daemon 时携带的运行模式与客户端信息；非 daemon 或旧版主机为 nil。
  var daemon: WelcomeDaemon?
  /// From version 2, the token the next hello names to resume this session, once.
  var resume: String?
  /// From version 2, when the hello's session went on: the id of the last request the host read.
  var resumed: Int?

  init?(json: JSONValue) {
    guard json["type"]?.stringValue == "welcome", let version = json["protocol"]?.intValue,
      (minProtocolVersion...protocolVersion).contains(version), let host = json["host"],
      let name = host["name"]?.stringValue, let platform = host["platform"]?.stringValue,
      let hostVersion = host["version"]?.stringValue
    else { return nil }
    self.version = version
    self.name = name
    self.platform = platform
    self.hostVersion = hostVersion
    if case .array(let features) = json["features"] {
      self.features = Set(features.compactMap(\.stringValue))
    } else {
      features = []
    }
    if case .bool(let terminal) = json["terminal"] { self.terminal = terminal } else { terminal = false }
    addresses = Self.addresses(json["addresses"])
    relay = HostRelay(json: json["relay"])
    deviceId = json["device"]?["id"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    deviceName = json["device"]?["name"]?.stringValue
    account = json["account"]?.stringValue.flatMap { isAccountId($0) ? $0 : nil }
    daemon = WelcomeDaemon(json: json["daemon"])
    guard version >= resumeVersion else { return }
    resume = json["resume"]?.stringValue.flatMap { Self.isToken($0) ? $0 : nil }
    resumed = json["resumed"]?["request"]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
  }

  /// A resume token: base64url, no longer than 64 characters.
  static func isToken(_ text: String) -> Bool {
    (1...64).contains(text.utf8.count)
      && text.utf8.allSatisfy {
        $0 == 0x2d || $0 == 0x5f || (0x30...0x39).contains($0) || (0x41...0x5a).contains($0)
          || (0x61...0x7a).contains($0)
      }
  }

  /// The valid addresses in a list, each once; anything else in it is dropped.
  static func addresses(_ json: JSONValue?) -> [DirectAddress] {
    guard case .array(let items) = json else { return [] }
    var seen = Set<String>()
    return items.compactMap(DirectAddress.init(json:)).filter { seen.insert($0.key).inserted }
  }
}

/// What a device says of itself while pairing, for the owner to see before adding it.
public struct PairingDevice: Sendable, Hashable {
  /// The name it suggests for itself, which the owner may change.
  public var name: String
  /// Its model, as "iPhone".
  public var model: String

  public init(name: String, model: String) {
    self.name = name
    self.model = model
  }
}

/// The session a hello asks to take over: the token of its last welcome, and how many of the
/// host's messages the device received on it.
struct ResumeRequest: Sendable, Hashable {
  var token: String
  var received: Int
}

/// The hello's feature of a device that reads the images a thread keeps by hash through
/// `sessions.blob`, so the host leaves their bytes out of snapshots and pages.
let imageRefsFeature = "image-refs"

/// The hello's feature of a device that reads a step's whole entry through `sessions.entry` when
/// it is opened, so the host sends long tool outputs and inputs in snapshots and pages as digests.
let toolDigestsFeature = "tool-digests"

/// 设备在 hello 中声明支持 `entry.appendOutput` 增量工具输出补丁协议，避免每次输出重传整段 64 KiB。
public let toolOutputAppendFeature = "tool-output-append"

/// 设备在 hello 中声明支持接收超过 64 KiB 的流式分块 JSON 响应（`response.stream` + `bytes` + `stream.end`）。
public let responseStreamFeature = "response-stream"

/// 主机在 welcome 中声明支持 `sessions.list` 增量同步（携带 `since` 修订号返回 `SessionListDelta`）。
public let sessionListDeltaFeature = "session-list-delta"

/// Feature declared in `hello.features` when the client opts into explicit `devices.watchList` /
/// `devices.unwatchList` polling while the device list is on screen.
public let deviceListWatchFeature = "device-list-watch"

/// Welcome feature advertised by a host that accepts independent binary Data Lanes (`role: "data"`).
public let dataLaneFeature = "data-lane"

/// Role declared in `hello.role`: defaults to `"control"`; `"data"` opens an independent Data Lane.
public enum HelloRole: String, Sendable, Hashable {
  case control
  case data
}

/// The welcome's feature of a host that keeps one standby connection per session: a device that
/// moves its session off the relay keeps that connection open, carrying only pings, and promotes it
/// at once when the path it moved to fails.
let standbyFeature = "standby"

/// What a resuming hello asks of a host that keeps a standby.
enum StandbyRequest: String, Sendable {
  /// The session moves here, and the connection it was on becomes its standby.
  case keep
  /// This connection becomes the session's standby; the session stays where it is.
  case join
}

/// The hello, with the device's name and model only while pairing; `regions` when the device
/// reads the host's relay regions, and `standby` only with `resume`, to a host that keeps one. The
/// client's account goes only when it is one the hosts take, since any other voids the hello.
func helloMessage(
  _ client: ClientInfo, pairing device: PairingDevice? = nil, resume: ResumeRequest? = nil, regions: Bool = false,
  standby: StandbyRequest? = nil, deviceListWatch: Bool = false, role: HelloRole = .control, p2p: Bool = false
) -> JSONValue {
  var features: [JSONValue] = [
    .string(imageRefsFeature), .string(toolDigestsFeature), .string(toolOutputAppendFeature),
    .string(responseStreamFeature),
  ]
  if deviceListWatch { features.append(.string(deviceListWatchFeature)) }
  if regions { features.append(.string(RelayRegions.channelFeature)) }
  if p2p {
    features.append(.string(P2PConstants.feature))
    features.append(.string(P2PConstants.dataFeature))
  }
  var hello: JSONObject = [
    "type": "hello",
    "protocol": ["min": .int(minProtocolVersion), "max": .int(protocolVersion)],
    "client": ["kind": .string(client.kind), "version": .string(client.version), "platform": .string(client.platform)],
    "features": .array(features),
  ]
  if role == .data { hello["role"] = .string(role.rawValue) }
  if let account = client.account, isAccountId(account) { hello["account"] = .string(account) }
  if let device { hello["device"] = ["name": .string(device.name), "model": .string(device.model)] }
  if let resume {
    hello["resume"] = ["token": .string(resume.token), "received": .int(resume.received)]
    if let standby { hello["standby"] = .string(standby.rawValue) }
  }
  return .object(hello)
}

/// The longest name a device may have on a host, in Unicode scalars.
public let maxDeviceName = 64

/// 智能体自定义名称最大长度（按 Unicode 标量计数，与宿主 `AGENT_NAME_CHARS` 一致）。
public let maxAgentName = 40

/// A name the user typed, made one the hosts keep, as their own check does: control characters
/// dropped, the ends trimmed and cut to `maxDeviceName`; nil when nothing is left.
public func normalizedDeviceName(_ text: String) -> String? {
  // The hosts refuse longer input outright, counted in UTF-16 code units.
  guard text.utf16.count <= 1024 else { return nil }
  let kept = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }
  let trimmed = trimmingJavaScriptSpace(Array(kept))
  let cut = trimmingJavaScriptSpace(Array(trimmed.prefix(maxDeviceName)))
  guard !cut.isEmpty else { return nil }
  var name = String.UnicodeScalarView()
  name.append(contentsOf: cut)
  return String(name)
}

/// 校验并规整智能体名称：剔除控制字符并去除首尾空白；为空或超过上限时返回 nil（不做静默截断）。
public func normalizedAgentName(_ text: String, maxLength: Int = maxAgentName) -> String? {
  let kept = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }
  let trimmed = trimmingJavaScriptSpace(Array(kept))
  guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
  var name = String.UnicodeScalarView()
  name.append(contentsOf: trimmed)
  return String(name)
}

/// 判断智能体名称去除控制字符与首尾空白后是否超出允许的最大字符数。
public func isAgentNameTooLong(_ text: String, maxLength: Int = maxAgentName) -> Bool {
  let kept = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }
  return trimmingJavaScriptSpace(Array(kept)).count > maxLength
}

/// What JavaScript's `trim()` removes: its white space and line terminators.
private func trimmingJavaScriptSpace(_ scalars: [Unicode.Scalar]) -> ArraySlice<Unicode.Scalar> {
  func isSpace(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09...0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: true
    default: false
    }
  }
  guard let first = scalars.firstIndex(where: { !isSpace($0) }),
    let last = scalars.lastIndex(where: { !isSpace($0) })
  else { return [] }
  return scalars[first...last]
}
