import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// The hosts' relay vectors, copied by tools/channel-fixtures/generate.mjs.
struct RelayVectors: Decodable {
  struct Key: Decodable {
    var publicKey: String
    var id: String
  }
  struct Paths: Decodable {
    var connect: String
  }
  struct Messages: Decodable {
    var valid: [String]
    var invalid: [String]
  }
  struct Drain: Decodable {
    var message: String
    var connect: String
  }
  var source: String
  var key: Key
  var paths: Paths
  var closes: [String: String]
  var deviceMessages: Messages
  var drain: Drain
  var ownRelay: OwnRelayVectors

  struct OwnRelayVectors: Decodable {
    struct Pairing: Decodable {
      var relay: HostRelay
      var addresses: [DirectAddress]
      var text: String
    }
    var accessKey: String
    var pin: String
    var info: JSONValue
    var invalidLinks: [String]
    var pairing: Pairing
  }

  static let file: RelayVectors? = try? JSONDecoder().decode(RelayVectors.self, from: resource("relay-vectors"))
}

private func base64URLDecoded(_ text: String) -> Data? {
  var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
  base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
  return Data(base64Encoded: base64)
}

@Suite struct RelayProtocol {
  @Test func readsTheVectors() throws {
    let file = try #require(RelayVectors.file)
    #expect(file.source.hasPrefix("KettuAI/Kettu "))
  }

  @Test func derivesAHostsIdAndReadsItsBytes() throws {
    let file = try #require(RelayVectors.file)
    let key = try #require(base64URLDecoded(file.key.publicKey))
    #expect(Relay.hostId(publicKey: key) == file.key.id)
    #expect(Relay.isHostId(file.key.id))
    #expect(Relay.base32(try #require(Relay.idBytes(file.key.id))) == file.key.id)
    #expect(Relay.idBytes("NOT-AN-ID") == nil)
    // A last character whose spare bits are set is no id the hosts make.
    #expect(Relay.idBytes(String(file.key.id.dropLast()) + "7") == nil)
  }

  @Test func namesTheDevicesPathAndSocket() throws {
    let file = try #require(RelayVectors.file)
    #expect(Relay.connectPath(file.key.id) == file.paths.connect)
    #expect(
      Relay.socketURL("https://relay.kettu.sh", path: file.paths.connect)?.absoluteString
        == "wss://relay.kettu.sh\(file.paths.connect)")
    #expect(Relay.socketURL("http://localhost:8798", path: "/v1")?.absoluteString == "ws://localhost:8798/v1")
  }

  @Test func mapsEachCloseCodeToARefusal() throws {
    let file = try #require(RelayVectors.file)
    #expect(file.closes.count == RelayRefusal.allCases.count)
    for (code, reason) in file.closes {
      #expect(RelayRefusal(closeCode: try #require(Int(code)))?.rawValue == reason)
    }
    #expect(RelayRefusal(closeCode: 1000) == nil)
    #expect(RelayRefusal(closeCode: 1006) == nil)
  }

  @Test func writesTheConnectTheRelayReads() throws {
    let file = try #require(RelayVectors.file)
    #expect(Relay.connectMessage(token: "access-token") == file.drain.connect)
    #expect(file.deviceMessages.valid.contains(Relay.connectMessage(token: "access-token")))
    for text in file.deviceMessages.invalid { #expect(text != Relay.connectMessage(token: "access-token")) }
    // Quotes and backslashes in a token stay inside its string.
    let odd = Relay.connectMessage(token: #"a"b\c"#)
    let parsed = try JSONDecoder().decode(JSONValue.self, from: Data(odd.utf8))
    #expect(parsed == ["type": "connect", "token": .string(#"a"b\c"#), "features": ["drain"]])
    #expect(Relay.isJoined(#"{"type":"joined"}"#))
    #expect(!Relay.isJoined("pong"))
    #expect(!Relay.isJoined(#"{"type":"ready"}"#))
    #expect(Relay.isDrain(file.drain.message))
    #expect(!Relay.isDrain(#"{"type":"joined"}"#))
  }

  @Test func readsAnOriginAsTheHostsDo() {
    #expect(Relay.origin(of: "https://relay.kettu.sh") == "https://relay.kettu.sh")
    #expect(Relay.origin(of: "https://relay.kettu.sh/") == "https://relay.kettu.sh")
    #expect(Relay.origin(of: "https://Relay.Kettu.sh:443/v1") == "https://relay.kettu.sh")
    #expect(Relay.origin(of: "http://localhost:8798") == "http://localhost:8798")
    #expect(Relay.origin(of: "wss://relay.kettu.sh") == nil)
    #expect(Relay.origin(of: "https://user:pass@relay.kettu.sh") == nil)
    #expect(Relay.origin(of: "relay.kettu.sh") == nil)
  }

  @Test func sendsTheTokenOnlyToRelaysUnderTheMainOne() {
    let main = "https://relay.kettu.sh"
    #expect(Relay.isTrusted("https://relay.kettu.sh", main: main))
    #expect(Relay.isTrusted("https://hk.relay.kettu.sh", main: main))
    #expect(Relay.isTrusted("https://relay-hk.kettu.sh", main: main))
    #expect(!Relay.isTrusted("http://relay.kettu.sh", main: main))
    #expect(!Relay.isTrusted("https://kettu.sh.example.com", main: main))
    #expect(!Relay.isTrusted("https://evilkettu.sh", main: main))
    #expect(Relay.isTrusted("http://localhost:8798", main: "http://localhost:8798"))
    #expect(!Relay.isTrusted("http://localhost:8799", main: "http://localhost:8798"))
    #expect(!Relay.isTrusted("http://evil.localhost:8798", main: "http://localhost:8798"))
    #expect(!Relay.isTrusted("http://10.0.0.2:8798", main: "http://10.0.0.1:8798"))
  }

  @Test func asksTheLastRelayFirstThenTheHostsThenTheMainOne() {
    let main = "https://relay.kettu.sh"
    let host = HostRelay(id: "a", urls: ["https://hk.relay.kettu.sh", "https://evil.example.com", main])
    #expect(Relay.relays(for: host, main: main, last: nil) == ["https://hk.relay.kettu.sh", main])
    #expect(Relay.relays(for: host, main: main, last: main) == [main, "https://hk.relay.kettu.sh"])
    #expect(Relay.relays(for: HostRelay(id: "a", urls: []), main: main, last: "https://x.example") == [main])
    #expect(Relay.region(of: "https://hk.relay.kettu.sh", main: main) == "hk")
    #expect(Relay.region(of: main, main: main) == nil)
    // Bare IP origins must never leak an IP octet as a region code.
    #expect(Relay.region(of: "https://203.0.113.10:8443", main: main) == nil)
    #expect(Relay.region(of: "https://[2001:db8::1]:8443", main: main) == nil)
  }

  @Test func readsWhatTheMainRelayOffers() {
    let info = Data(#"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
    #expect(RelayInfo(json: info)?.features == ["hosts", "regions", "relay-tokens"])
    #expect(RelayInfo(json: Data(#"{"relay":"kettu","protocol":1,"regions":[]}"#.utf8))?.features == [])
    #expect(RelayInfo(json: Data(#"{"regions":[]}"#.utf8)) == nil)
    #expect(RelayInfo(json: Data("<html>".utf8)) == nil)
  }

  @Test func readsAWelcomesRelayAndOneFromAHostWithout() throws {
    let file = try #require(RelayVectors.file)
    let welcome: JSONObject = [
      "type": "welcome", "protocol": 3, "host": ["name": "Studio", "platform": "darwin", "version": "0.0.26"],
      "features": [], "role": "owner", "terminal": false, "addresses": [],
    ]
    var named = welcome
    named["relay"] = ["id": .string(file.key.id), "urls": ["https://relay.kettu.sh"]]
    #expect(Welcome(json: .object(named))?.relay == HostRelay(id: file.key.id, urls: ["https://relay.kettu.sh"]))
    #expect(Welcome(json: .object(welcome))?.relay == nil)
    named["relay"] = ["id": "NOT-AN-ID", "urls": []]
    #expect(Welcome(json: .object(named))?.relay == nil)
    named["relay"] = ["id": .string(file.key.id), "urls": ["https://relay.kettu.sh/x", 7]]
    #expect(Welcome(json: .object(named))?.relay == HostRelay(id: file.key.id, urls: []))
  }
}

@Suite struct OwnRelays {
  @Test func connectsWithNoTokenAsTheRelayReads() throws {
    let file = try #require(RelayVectors.file)
    #expect(file.deviceMessages.valid.contains(Relay.connectMessage(token: nil)))
    #expect(!Relay.connectMessage(token: nil).contains("token"))
  }

  @Test func readsWhatTheOwnersRelaySaysOfItself() throws {
    let file = try #require(RelayVectors.file)
    let info = try #require(RelayInfo(json: try JSONEncoder().encode(file.ownRelay.info)))
    #expect(info.features.contains(Relay.accessKeyFeature))
    #expect(info.version == "dev")
    #expect(RelayInfo(json: Data(#"{"relay":"kettu","protocol":1,"version":"0.1 0"}"#.utf8))?.version == nil)
  }

  @Test func tellsTheOwnersRelayFromTheKettuRelay() {
    let main = "https://relay.kettu.sh"
    #expect(HostRelay(id: "a", urls: ["https://relay.example.com"]).isOwn(main: main))
    #expect(HostRelay(id: "a", urls: ["https://203.0.113.7:7443"], pin: "p").isOwn(main: main))
    #expect(!HostRelay(id: "a", urls: [main, "https://hk.relay.kettu.sh"]).isOwn(main: main))
    #expect(!HostRelay(id: "a", urls: []).isOwn(main: main))
  }

  @Test func keepsAWelcomesPinOnlyForAnHttpsRelay() throws {
    let file = try #require(RelayVectors.file)
    let pin = file.ownRelay.pin
    let id = file.key.id
    #expect(
      HostRelay(json: ["id": .string(id), "urls": ["https://203.0.113.7:7443"], "pin": .string(pin)])?.pin == pin)
    #expect(HostRelay(json: ["id": .string(id), "urls": ["http://203.0.113.7:7443"], "pin": .string(pin)])?.pin == nil)
    #expect(HostRelay(json: ["id": .string(id), "urls": ["https://203.0.113.7"], "pin": "AAAA"])?.pin == nil)
  }

  @Test func readsTheHostsPinnedPairingCode() throws {
    let file = try #require(RelayVectors.file)
    let code = try #require(PairingCode(fragment: file.ownRelay.pairing.text))
    #expect(code.version == PairingCode.pinnedVersion)
    #expect(code.relay == file.ownRelay.pairing.relay)
    #expect(code.addresses == file.ownRelay.pairing.addresses)
    #expect(!code.needsAccount(main: Relay.main))
  }

  @Test func readsTheLinkARelayPrints() throws {
    let file = try #require(RelayVectors.file)
    let key = file.ownRelay.accessKey
    let pin = file.ownRelay.pin
    #expect(OwnRelay.parse("https://relay.example.com#key=\(key)") == .init(url: "https://relay.example.com", key: key))
    #expect(
      OwnRelay.parse(" https://203.0.113.7:7443/#key=\(key)&pin=\(pin)\n")
        == .init(url: "https://203.0.113.7:7443", key: key, pin: pin))
    #expect(OwnRelay.parse("https://Relay.Example.com") == .init(url: "https://relay.example.com"))
    for text in file.ownRelay.invalidLinks { #expect(OwnRelay.parse(text) == nil, "\(text)") }
  }

  @Test func sanitizesNewlinesAndWhitespaceInRelayLinksAndKeysWithoutCrashing() throws {
    let file = try #require(RelayVectors.file)
    let key = file.ownRelay.accessKey
    let pin = file.ownRelay.pin
    let keySplit = key.index(key.startIndex, offsetBy: 12)
    let pinSplit = pin.index(pin.startIndex, offsetBy: 14)

    // Exact issue #378 reproduction structure: embedded LF inside `#key=...` from terminal wrap.
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key\n_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key\r\n_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key\r_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("  https://server.relay-example.ts.net:8443#key=example_\n  key\r\n\t _newline \n")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key _newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key\u{2028}_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))

    // Line wraps in host, before `#`, and inside `&pin=...` also parse cleanly.
    #expect(
      OwnRelay.parse("https://server.relay-\nexample.ts.net:8443#key=example_key\n_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse("https://server.relay-example.ts.net:8443\r\n#key=example_key\r\n_newline")
        == .init(url: "https://server.relay-example.ts.net:8443", key: "example_key_newline"))
    #expect(
      OwnRelay.parse(
        "https://203.0.113.7:7443/#key=\(key[..<keySplit])\n\(key[keySplit...])&\r\npin=\(pin[..<pinSplit])\n\(pin[pinSplit...])"
      ) == .init(url: "https://203.0.113.7:7443", key: key, pin: pin))

    // Valid percent-encoded printable ASCII in key decodes normally; empty fragment keeps nil key/pin.
    #expect(
      OwnRelay.parse("https://relay.example.com#key=krk_foo%2Bbar%3Dbaz%251234")
        == .init(url: "https://relay.example.com", key: "krk_foo+bar=baz%1234"))
    #expect(OwnRelay.parse("https://relay.example.com#") == .init(url: "https://relay.example.com"))
    #expect(OwnRelay.parse("https://relay.example.com#\n") == .init(url: "https://relay.example.com"))

    // Direct access-key sanitization strips whitespace/newlines while keeping `isAccessKey` strict.
    #expect(OwnRelay.sanitizeAccessKey("  example_key\r\n\t _newline  ") == "example_key_newline")
    #expect(OwnRelay.isAccessKey("example_key_newline"))
    #expect(!OwnRelay.isAccessKey("example_key\n_newline"))
    #expect(!OwnRelay.isAccessKey("example_key _newline"))
  }

  @Test func rejectsMalformedFragmentsAndKeysGracefullyWithoutCrashing() throws {
    let file = try #require(RelayVectors.file)
    let key = file.ownRelay.accessKey

    // Malformed keys, invalid percent escapes, non-ASCII, control chars, and overlong keys must never throw/crash.
    let invalidKeyLinks = [
      "https://server.relay-example.ts.net:8443#key=",
      "https://server.relay-example.ts.net:8443#key=\n",
      "https://server.relay-example.ts.net:8443#key=   \r\n\t  ",
      "https://server.relay-example.ts.net:8443#key=short\n_bad",
      "https://server.relay-example.ts.net:8443#key=example_key%ZZ_newline",
      "https://server.relay-example.ts.net:8443#key=example_key_1234%2",
      "https://server.relay-example.ts.net:8443#key=example_key_1234%",
      "https://server.relay-example.ts.net:8443#key=example_key%0A_newline",
      "https://server.relay-example.ts.net:8443#key=example_key%20_newline",
      "https://server.relay-example.ts.net:8443#key=example_key\u{0000}_newline",
      "https://server.relay-example.ts.net:8443#key=example_key\u{0007}_newline",
      "https://server.relay-example.ts.net:8443#key=中文密钥测试1234567890",
      "https://server.relay-example.ts.net:8443#key=example_key_🔑_123456",
      "https://server.relay-example.ts.net:8443#key=\(String(repeating: "a", count: 513))",
    ]
    for link in invalidKeyLinks {
      #expect(OwnRelay.parseLink(link) == .failure(.invalidKey), "\(link)")
      #expect(OwnRelay.parse(link) == nil, "\(link)")
    }

    // Malformed pins return `.invalidPin` without crashing.
    for link in [
      "https://203.0.113.7:7443#key=\(key)&pin=",
      "https://203.0.113.7:7443#key=\(key)&pin=bad%ZZpin",
      "https://203.0.113.7:7443#key=\(key)&pin=short\npin",
      "https://203.0.113.7:7443#key=\(key)&pin=中文指纹",
    ] {
      #expect(OwnRelay.parseLink(link) == .failure(.invalidPin), "\(link)")
      #expect(OwnRelay.parse(link) == nil, "\(link)")
    }

    // Intra-line prose after address or malformed fragment parameter names return `.invalidAddress`.
    for link in [
      "",
      "   \r\n\t ",
      "https://relay.example.com extra text",
      "https://relay.example.com extra#key=\(key)",
      "https://relay.example.com#%ZZ=value",
      "https://relay.example.com#key=\(key)&other=%ZZ",
    ] {
      #expect(OwnRelay.parseLink(link) == .failure(.invalidAddress), "\(link)")
      #expect(OwnRelay.parse(link) == nil, "\(link)")
    }

    // Characters rejected by `URLComponents.percentEncodedQuery` (`#`, `<`, `>`, `{`, `}`, `|`, `\`, `^`, `` ` ``)
    // must never trigger an NSInvalidArgumentException.
    #expect(
      OwnRelay.parse("https://relay.example.com#key=krk_valid#12345678")
        == .init(url: "https://relay.example.com", key: "krk_valid#12345678"))
    #expect(
      OwnRelay.parse("https://relay.example.com#key=krk_valid<>{}|\\^`123")
        == .init(url: "https://relay.example.com", key: "krk_valid<>{}|\\^`123"))
  }

  @Test func refusesAddressesTheHostRefuses() {
    #expect(OwnRelay.problem("https://relay.example.com") == nil)
    #expect(OwnRelay.problem("http://127.0.0.1:7080") == nil)
    #expect(OwnRelay.problem("http://relay.localhost:7080") == nil)
    #expect(OwnRelay.problem("http://relay.example.com") == .http)
    #expect(OwnRelay.problem("https://relay.kettu.sh") == .kettu)
    #expect(OwnRelay.problem("https://x.kettu.page") == .kettu)
    #expect(OwnRelay.problem("https://relay.example.com/v1") == .address)
    #expect(OwnRelay.problem("relay.example.com") == .address)
  }
}

// MARK: A relay in the same process

let mainRelay = "https://relay.kettu.test"
let regionRelay = "https://hk.relay.kettu.test"
/// A relay the host's owner runs at an address, and the pin of its certificate.
let ownRelay = "https://203.0.113.7:7443"
let ownPin = "AAcOFRwjKjE4P0ZNVFtiaXB3foWMk5qhqK-2vcTL0tk"

/// Relays in the same process, as the hosts' `fake-relay.ts`: each joins a device signed in to a
/// host's account to that host, a `TestHost` behind it, and refuses the rest with the relay's
/// close codes.
final class FakeRelays: Sendable {
  enum Mode: Sendable {
    case up
    /// Takes the socket and never answers.
    case silent
    /// Cannot be reached.
    case down
    /// Closes every device's socket with this code.
    case refusing(Int)
  }

  private struct State {
    var modes: [String: Mode] = [:]
    /// Each access token's account.
    var accounts: [String: String] = ["token-a": "account-a", "token-b": "account-b"]
    /// The hosts signed in, by relay id.
    var hosts: [String: (account: String, host: TestHost)] = [:]
    var opened: [URL] = []
    /// The pin each socket was opened with, by its URL.
    var pins: [URL: String] = [:]
    var sockets: [FakeRelaySocket] = []
    /// The relays the host's owner runs, which join devices with no token.
    var own: Set<String> = []
    /// Tokens that the relay rejects with 4401 (unauthorized) instead of 4403 (forbidden).
    var unauthorizedTokens: Set<String> = []
    /// Each `connect`, by the relay's origin, with the token it carried.
    var connects: [(origin: String, token: String?)] = []
  }

  private let state = Mutex(State())
  /// How long what the host sends takes to reach the device, so a path through a relay is slower.
  let latency = Mutex<Duration>(.zero)

  func set(_ mode: Mode, for origin: String) { state.withLock { $0.modes[origin] = mode } }
  func online(_ id: String, account: String = "account-a", host: TestHost) {
    state.withLock { $0.hosts[id] = (account, host) }
  }
  func offline(_ id: String) { state.withLock { $0.hosts[id] = nil } }
  /// Makes `origin` a relay the host's owner runs.
  func own(_ origin: String) { state.withLock { _ = $0.own.insert(origin) } }
  var connects: [(origin: String, token: String?)] { state.withLock { $0.connects } }
  /// Takes `token` as a device of `account`, as a relay token.
  func accept(_ token: String, account: String = "account-a") { state.withLock { $0.accounts[token] = account } }
  /// Rejects `token` with close code 4401 (unauthorized).
  func rejectUnauthorized(_ token: String) { state.withLock { _ = $0.unauthorizedTokens.insert(token) } }

  /// The sockets devices opened, in order.
  var opened: [URL] { state.withLock { $0.opened } }
  var pins: [URL: String] { state.withLock { $0.pins } }
  var sockets: [FakeRelaySocket] { state.withLock { $0.sockets } }

  var open: @Sendable (URL, String?) throws -> any RelaySocket {
    { [self] url, pin in
      state.withLock { state in
        state.opened.append(url)
        state.pins[url] = pin
        let origin = "https://" + (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "")
        let socket = FakeRelaySocket(url: url, mode: state.modes[origin] ?? .up, relays: self)
        state.sockets.append(socket)
        return socket
      }
    }
  }

  /// Where a device's `connect` with `token` for host `id` goes: the host, or the refusal. A relay
  /// the owner runs joins any device, with no token; the Kettu relay refuses one without.
  func route(_ id: String, token: String?, origin: String) -> Result<TestHost, RelaySocketClosed> {
    state.withLock { state in
      state.connects.append((origin, token))
      if state.own.contains(origin) {
        guard let host = state.hosts[id] else { return .failure(RelaySocketClosed(code: 4404)) }
        return .success(host.host)
      }
      if let token, state.unauthorizedTokens.contains(token) { return .failure(RelaySocketClosed(code: 4401)) }
      guard let token, let account = state.accounts[token] else { return .failure(RelaySocketClosed(code: 4403)) }
      guard let host = state.hosts[id] else { return .failure(RelaySocketClosed(code: 4404)) }
      guard host.account == account else { return .failure(RelaySocketClosed(code: 4403)) }
      return .success(host.host)
    }
  }
}

final class FakeRelaySocket: RelaySocket {
  private struct State {
    var inbox: [RelaySocketMessage] = []
    var waiting: CheckedContinuation<RelaySocketMessage, any Error>?
    /// Set once closed, to the code it closed with.
    var closed: Int?? = nil
    var peer: (any Transport)?
  }

  let url: URL
  private let mode: FakeRelays.Mode
  private let relays: FakeRelays
  private let state = Mutex(State())

  init(url: URL, mode: FakeRelays.Mode, relays: FakeRelays) {
    self.url = url
    self.mode = mode
    self.relays = relays
  }

  var isClosed: Bool { state.withLock { $0.closed != nil } }

  func open() async throws {
    if case .down = mode { throw URLError(.cannotConnectToHost) }
  }

  func send(_ message: RelaySocketMessage) {
    switch message {
    case .data(let data):
      try? state.withLock { $0.peer }?.send(data)
    case .text(let text):
      if case .silent = mode { return }
      if case .refusing(let code) = mode { return end(code) }
      guard let connect = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)),
        connect["type"] == "connect"
      else { return end(4400) }
      let id = url.pathComponents.dropLast().last ?? ""
      let origin = "https://" + (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "")
      switch relays.route(id, token: connect["token"]?.stringValue, origin: origin) {
      case .failure(let refusal): end(refusal.code)
      case .success(let host): Task { await join(host) }
      }
    }
  }

  private func join(_ host: TestHost) async {
    let peer = await host.connect()
    guard
      (state.withLock { state -> Bool in
        guard state.closed == nil else { return false }
        state.peer = peer
        return true
      })
    else { return peer.close() }
    deliver(.text(#"{"type":"joined"}"#))
    while let data = try? await peer.receive() {
      let latency = relays.latency.withLock { $0 }
      if latency > .zero { try? await Task.sleep(for: latency) }
      deliver(.data(data))
    }
    end(1000)
  }

  func receive() async throws -> RelaySocketMessage {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let ready: Result<RelaySocketMessage, any Error>? = state.withLock { state in
          if !state.inbox.isEmpty { return .success(state.inbox.removeFirst()) }
          if let closed = state.closed { return .failure(RelaySocketClosed(code: closed)) }
          state.waiting = continuation
          return nil
        }
        if let ready { continuation.resume(with: ready) }
      }
    } onCancel: {
      close()
    }
  }

  func drained(below limit: Int) async {}

  /// The relay says its region drains, among the host's messages.
  func drain() { deliver(.text(#"{"type":"drain"}"#)) }

  func close() { end(nil) }

  private func deliver(_ message: RelaySocketMessage) {
    let waiting = state.withLock { state -> CheckedContinuation<RelaySocketMessage, any Error>? in
      guard state.closed == nil else { return nil }
      if let waiting = state.waiting {
        state.waiting = nil
        return waiting
      }
      state.inbox.append(message)
      return nil
    }
    waiting?.resume(returning: message)
  }

  private func end(_ code: Int?) {
    let (waiting, peer) = state.withLock { state in
      if state.closed == nil { state.closed = .some(code) }
      defer {
        state.waiting = nil
        state.peer = nil
      }
      return (state.waiting, state.peer)
    }
    peer?.close()
    waiting?.resume(throwing: RelaySocketClosed(code: code))
  }
}

private let relayId = Relay.hostId(publicKey: Data(repeating: 1, count: 32))

private func dial(
  _ relays: FakeRelays, token: String = "token-a", stagger: Duration = .seconds(2), timeout: Duration = .seconds(3)
) async throws -> RelayDialResult {
  try await Relay.dial(
    relays: [RelayEndpoint(origin: mainRelay), RelayEndpoint(origin: regionRelay)], id: relayId, token: token,
    timeout: timeout, stagger: stagger,
    open: relays.open)
}

@Suite struct RelayDials {
  @Test func joinsThroughTheFirstRelay() async throws {
    let relays = FakeRelays()
    relays.online(relayId, host: TestHost())
    guard case .joined(_, let relay) = try await dial(relays) else { Issue.record("Not joined"); return }
    #expect(relay == mainRelay)
    #expect(relays.opened.map(\.absoluteString) == ["wss://relay.kettu.test/v1/hosts/\(relayId)/connect"])
  }

  @Test func asksTheNextRelayWhenTheFirstIsSilentAndKeepsTheOneThatJoins() async throws {
    let relays = FakeRelays()
    relays.online(relayId, host: TestHost())
    relays.set(.silent, for: mainRelay)
    let started = ContinuousClock.now
    guard case .joined(let socket, let relay) = try await dial(relays, stagger: .milliseconds(100)) else {
      Issue.record("Not joined"); return
    }
    #expect(relay == regionRelay)
    #expect(ContinuousClock.now - started >= .milliseconds(90))
    #expect(relays.sockets.first?.isClosed == true)
    #expect((socket as? FakeRelaySocket)?.isClosed == false)
  }

  @Test func asksTheNextAtOnceWhenOneFails() async throws {
    let relays = FakeRelays()
    relays.online(relayId, host: TestHost())
    relays.set(.down, for: mainRelay)
    let started = ContinuousClock.now
    guard case .joined(_, let relay) = try await dial(relays) else { Issue.record("Not joined"); return }
    #expect(relay == regionRelay)
    #expect(ContinuousClock.now - started < .seconds(1))
  }

  @Test func saysTheHostIsOfflineWhenEveryRelaySaysSoAndUnreachableWhenNoneAnswers() async throws {
    let relays = FakeRelays()
    guard case .offline = try await dial(relays) else { Issue.record("Not offline"); return }
    relays.set(.down, for: mainRelay)
    relays.set(.down, for: regionRelay)
    guard case .unreachable = try await dial(relays) else { Issue.record("Not unreachable"); return }
    relays.set(.up, for: regionRelay)
    guard case .offline = try await dial(relays) else { Issue.record("Not offline"); return }
    relays.set(.silent, for: regionRelay)
    guard case .unreachable = try await dial(relays, timeout: .milliseconds(300)) else {
      Issue.record("Not unreachable"); return
    }
  }

  @Test func isRefusedWithAnotherAccountThanTheHosts() async throws {
    let relays = FakeRelays()
    relays.online(relayId, host: TestHost())
    guard case .forbidden = try await dial(relays, token: "token-b") else { Issue.record("Not forbidden"); return }
    guard case .forbidden = try await dial(relays, token: "not-a-token") else { Issue.record("Not forbidden"); return }
  }

  @Test func passesOnAnotherRefusal() async throws {
    let relays = FakeRelays()
    relays.set(.refusing(4429), for: mainRelay)
    relays.set(.refusing(4429), for: regionRelay)
    guard case .refused(.tooMany) = try await dial(relays) else { Issue.record("Not refused"); return }
  }

  @Test func givesUpWhenCancelled() async throws {
    let relays = FakeRelays()
    relays.set(.silent, for: mainRelay)
    relays.set(.silent, for: regionRelay)
    let dialing = Task { try await dial(relays, stagger: .milliseconds(20)) }
    try await waitFor { relays.sockets.count == 2 }
    dialing.cancel()
    await #expect(throws: CancellationError.self) { try await dialing.value }
    #expect(relays.sockets.allSatisfy { $0.isClosed })
  }

  @Test func separatesOfficialAuthRefusalsFromOwnRelayRefusalsAndPreservesOfficialOffline() async throws {
    // Official 4401 yields .unauthorized; official 4403 yields .forbidden.
    let official4401 = FakeRelays()
    official4401.set(.refusing(4401), for: mainRelay)
    let res4401 = try await Relay.dial(
      relays: [RelayEndpoint(origin: mainRelay)], id: relayId, token: "expired",
      timeout: .seconds(2), stagger: .milliseconds(20), open: official4401.open)
    guard case .unauthorized = res4401 else { Issue.record("Expected .unauthorized"); return }

    // Own-relay 4401/4403 yields .refused(...) rather than top-level .unauthorized/.forbidden.
    for code in [4401, 4403] {
      let ownOnly = FakeRelays()
      ownOnly.set(.refusing(code), for: ownRelay)
      let res = try await Relay.dial(
        relays: [RelayEndpoint(origin: ownRelay, pin: ownPin, sendsToken: false)],
        id: relayId, token: "token-a", timeout: .seconds(2), stagger: .milliseconds(20), open: ownOnly.open)
      let expected: RelayRefusal = code == 4401 ? .unauthorized : .forbidden
      guard case .refused(expected) = res else { Issue.record("Expected .refused(\(expected))"); return }
    }

    // In a mixed dial, own-relay 4401/4403 must never mask official .offline or trigger official auth refusal.
    for code in [4401, 4403] {
      let mixed = FakeRelays()
      mixed.set(.refusing(code), for: ownRelay)
      // mainRelay is up with host offline (4404).
      let res = try await Relay.dial(
        relays: [
          RelayEndpoint(origin: ownRelay, pin: ownPin, sendsToken: false),
          RelayEndpoint(origin: mainRelay, sendsToken: true),
        ],
        id: relayId, token: "token-a", timeout: .seconds(2), stagger: .milliseconds(20), open: mixed.open)
      guard case .offline = res else { Issue.record("Expected .offline in mixed dial with own \(code)"); return }
    }
  }
}

// MARK: Channels through the relay

/// A host on the relay as the channel tests reach it: its relay id, the relays, and the account
/// token the device holds.
private final class RelaySetup: Sendable {
  let base: Setup
  let relays = FakeRelays()
  let tokens = Mutex<[String?]>(["token-a"])
  let refusedTokens = Mutex<[String?]>([])
  let directUp = Mutex(true)
  /// Whether the relay is turned on on this device.
  let relayOn = Mutex(true)
  /// The direct connections the device tried, answered or not.
  let dials = Mutex(0)
  let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 2, count: 32)), urls: [mainRelay])

  init(addresses: [DirectAddress] = []) async {
    base = await Setup(addresses: addresses)
    relays.online(hostRelay.id, host: base.host)
  }

  /// The token the device holds now; a token a relay refused is followed by the next one listed.
  var access: RemoteChannel.RelayAccess {
    var access = RemoteChannel.RelayAccess(
      main: mainRelay,
      token: { [self] refused in
        refusedTokens.withLock { $0.append(refused) }
        return tokens.withLock { list in
          if refused != nil && list.count > 1 { list.removeFirst() }
          return list.first ?? nil
        }
      }, allowed: { [self] in relayOn.withLock { $0 } }, open: relays.open)
    access.stagger = .milliseconds(50)
    return access
  }

  func channel(
    known: KnownHost? = nil, timing: RemoteChannel.Timing = fastTiming,
    account: @escaping @Sendable () -> String? = { nil }
  ) -> RemoteChannel {
    var host = known ?? base.known
    if known == nil { host.relay = hostRelay }
    let testHost = base.host
    return RemoteChannel(
      host: host, client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [device = base.device] in device },
      store: base.store, relay: access, account: account, timing: timing,
      connect: { [self] address in
        dials.withLock { $0 += 1 }
        guard address.host == "127.0.0.1", directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await testHost.connect()
      })
  }
}

@Suite struct RelayChannels {
  @Test func reachesAHostThroughTheRelayWhileSignedIn() async throws {
    let setup = await RelaySetup()
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: mainRelay, region: nil, own: false)])
    #expect(try await channel.request("echo", "through the relay") == "through the relay")
    #expect(setup.base.store.hosts.first?.lastRelay == mainRelay)
    // The welcome named no relay, so the host is reached directly alone from now on.
    #expect(setup.base.store.hosts.first?.relay == nil)
    await channel.stop()
  }

  @Test func keepsTheRelaysTheWelcomeNamesAndAsksTheLastOneFirst() async throws {
    let setup = await RelaySetup()
    let named = HostRelay(id: setup.hostRelay.id, urls: [mainRelay, regionRelay])
    await setup.base.host.useRelay(HostRelay(id: named.id, urls: [regionRelay]))
    var known = setup.base.known
    known.relay = named
    known.lastRelay = regionRelay
    let channel = setup.channel(known: known)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(setup.relays.opened.first?.host() == "hk.relay.kettu.test")
    #expect(recorder.reaches == [.relay(origin: regionRelay, region: "hk", own: false)])
    #expect(setup.base.store.hosts.first?.relay == HostRelay(id: named.id, urls: [regionRelay]))
    await channel.stop()
  }

  @Test func saysWhyTheRelayDidNotReachTheHost() async throws {
    let signedOut = await RelaySetup()
    signedOut.tokens.withLock { $0 = [nil] }
    var channel = signedOut.channel()
    var recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }
    #expect(recorder.reaches.first == .missed(relay: .signedOut))
    #expect(signedOut.relays.opened.isEmpty)
    await #expect(throws: HostRequestError.self) { try await channel.request("echo", .null) }
    await channel.stop()

    let offline = await RelaySetup()
    offline.relays.offline(offline.hostRelay.id)
    channel = offline.channel()
    recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .hostOffline(since: nil) }
    #expect(recorder.reaches.first == .missed(relay: .hostOffline))
    await channel.stop()

    let other = await RelaySetup()
    other.tokens.withLock { $0 = ["token-b"] }
    channel = other.channel()
    recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }
    #expect(recorder.reaches.first == .missed(relay: .wrongAccount))
    // The token the relay refused was asked to be replaced once.
    #expect(other.refusedTokens.withLock { $0 }.prefix(2) == [nil, "token-b"])
    await channel.stop()
  }

  @Test func leavesTheRelayAloneWhileItIsTurnedOffAndUsesItOnceOn() async throws {
    let setup = await RelaySetup()
    setup.relayOn.withLock { $0 = false }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }
    #expect(setup.relays.opened.isEmpty)
    #expect(setup.refusedTokens.withLock { $0 }.isEmpty)

    setup.relayOn.withLock { $0 = true }
    await channel.relayChanged()
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: mainRelay, region: nil, own: false))
    await channel.stop()
  }

  @Test func triesANewTokenWhenTheRelayRefusedTheOldOne() async throws {
    let setup = await RelaySetup()
    setup.tokens.withLock { $0 = ["revoked", "token-a"] }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.states == [.connecting, .connected])
    #expect(setup.refusedTokens.withLock { $0 } == [nil, "revoked"])
    await channel.stop()
  }

  @Test func triesDirectAndRelayAtOnceAndGoesBackToTheRelayWhenDirectDrops() async throws {
    let setup = await RelaySetup(addresses: [DirectAddress(host: "127.0.0.1", port: 47123)])
    await setup.base.host.useRelay(setup.hostRelay)
    // The relay joins a moment later than the address answers.
    setup.relays.set(.silent, for: mainRelay)
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.direct(DirectAddress(host: "127.0.0.1", port: 47123))])

    setup.relays.set(.up, for: mainRelay)
    setup.directUp.withLock { $0 = false }
    await setup.base.host.drop()
    try await recorder.until { $0.states.count == 4 }
    #expect(recorder.states == [.connecting, .connected, .reconnecting, .connected])
    #expect(recorder.reaches.last == .relay(origin: mainRelay, region: nil, own: false))
    #expect(try await channel.request("echo", 1) == 1)
    #expect(setup.base.store.hosts.first?.relay == setup.hostRelay)
    await channel.stop()
  }

  @Test func refreshesOfficialTokenOnceOn4401AndNeverRefreshesForOwnRelayRefusals() async throws {
    // Official 4401 refreshes the token once and succeeds on retry.
    let officialSetup = await RelaySetup()
    officialSetup.relays.rejectUnauthorized("expired-4401")
    officialSetup.tokens.withLock { $0 = ["expired-4401", "token-a"] }
    let officialChannel = officialSetup.channel()
    let officialRecorder = Recorder(officialChannel.messages())
    try await officialRecorder.until { $0.states.last == .connected }
    #expect(officialSetup.refusedTokens.withLock { $0 } == [nil, "expired-4401"])
    await officialChannel.stop()

    // Own-relay 4401/4403 must never trigger an official token refresh.
    for code in [4401, 4403] {
      let ownSetup = await RelaySetup()
      ownSetup.tokens.withLock { $0 = ["token-a", "token-next"] }
      let own = HostRelay(id: ownSetup.hostRelay.id, urls: [ownRelay], pin: ownPin)
      ownSetup.relays.set(.refusing(code), for: ownRelay)
      var known = ownSetup.base.known
      known.relay = own
      let channel = ownSetup.channel(known: known)
      let recorder = Recorder(channel.messages())
      try await recorder.until { $0.states.last == .unreachable }
      #expect(ownSetup.refusedTokens.withLock { $0 }.isEmpty)
      #expect(recorder.reaches.first == .missed(relay: .unreachable))
      await channel.stop()
    }
  }

  @Test func accountChangedClosesOfficialSessionsAndStandbysButKeepsDirectAndOwnConnections() async throws {
    // Part A: Official relay session closes immediately on sign-out and on account switch.
    let currentAccount = Mutex<String?>("acct-a")
    let officialSetup = await RelaySetup()
    await officialSetup.base.host.useRelay(officialSetup.hostRelay)
    let officialChannel = officialSetup.channel(account: { currentAccount.withLock { $0 } })
    let officialRecorder = Recorder(officialChannel.messages())
    try await officialRecorder.until { $0.states.last == .connected }
    #expect(officialRecorder.reaches.last == .relay(origin: mainRelay, region: nil, own: false))

    // Sign out -> official socket closed immediately and next attempt sees signedOut.
    officialSetup.tokens.withLock { $0 = [nil] }
    currentAccount.withLock { $0 = nil }
    await officialChannel.accountChanged()
    try await officialRecorder.until { $0.reaches.last == .missed(relay: .signedOut) }
    #expect(officialSetup.relays.sockets.allSatisfy { $0.isClosed })
    await officialChannel.stop()

    // Part B: Account switch also closes an official relay session even when host.account is nil.
    let switchAccount = Mutex<String?>("acct-a")
    let switchSetup = await RelaySetup()
    await switchSetup.base.host.useRelay(switchSetup.hostRelay)
    let switchChannel = switchSetup.channel(account: { switchAccount.withLock { $0 } })
    let switchRecorder = Recorder(switchChannel.messages())
    try await switchRecorder.until { $0.states.last == .connected }
    let firstSocket = try #require(switchSetup.relays.sockets.first)
    switchSetup.tokens.withLock { $0 = ["token-b"] }
    switchAccount.withLock { $0 = "acct-b" }
    await switchChannel.accountChanged()
    try await waitFor { firstSocket.isClosed }
    await switchChannel.stop()

    // Part C: Direct session with an official standby -> sign-out closes official standby while keeping direct up.
    let directAccount = Mutex<String?>("acct-a")
    let directSetup = await RelaySetup(addresses: [MoveSetup.loopback])
    directSetup.relays.latency.withLock { $0 = .milliseconds(30) }
    await directSetup.base.host.useRelay(directSetup.hostRelay)
    await directSetup.base.host.listen(at: [MoveSetup.loopback])
    await directSetup.base.host.speak(3)
    await directSetup.base.host.offer(features: [standbyFeature])
    let directChannel = directSetup.channel(account: { directAccount.withLock { $0 } })
    let directRecorder = Recorder(directChannel.messages())
    try await directRecorder.until { $0.states.last == .connected }
    #expect(directRecorder.reaches.last == .direct(MoveSetup.loopback))
    try await waitFor { await directChannel.hasStandby }
    let standbySocket = try #require(directSetup.relays.sockets.first)

    directSetup.tokens.withLock { $0 = [nil] }
    directAccount.withLock { $0 = nil }
    await directChannel.accountChanged()
    try await waitFor { standbySocket.isClosed }
    #expect(await !directChannel.hasStandby)
    #expect(try await directChannel.request("echo", "direct-alive") == "direct-alive")
    await directChannel.stop()

    // Part D: Own-relay session stays connected across sign-out.
    let ownAccount = Mutex<String?>("acct-a")
    let ownSetup = await RelaySetup()
    let own = HostRelay(id: ownSetup.hostRelay.id, urls: [ownRelay], pin: ownPin)
    ownSetup.relays.own(ownRelay)
    await ownSetup.base.host.useRelay(own)
    var ownKnown = ownSetup.base.known
    ownKnown.relay = own
    let ownChannel = ownSetup.channel(known: ownKnown, account: { ownAccount.withLock { $0 } })
    let ownRecorder = Recorder(ownChannel.messages())
    try await ownRecorder.until { $0.states.last == .connected }
    #expect(ownRecorder.reaches.last == .relay(origin: ownRelay, region: nil, own: true))
    let ownSocket = try #require(ownSetup.relays.sockets.first)

    ownAccount.withLock { $0 = nil }
    await ownChannel.accountChanged()
    #expect(!ownSocket.isClosed)
    #expect(try await ownChannel.request("echo", "own-alive") == "own-alive")
    await ownChannel.stop()
  }

  @Test func hostRelayRespectsKnownOfficialOriginsForBareIPNodes() {
    let bareIP = "https://203.0.113.7:7443"
    let bareHost = HostRelay(id: relayId, urls: [bareIP], pin: ownPin)
    // Without known official origins, a bare IP looks like a legacy own-only relay.
    #expect(bareHost.isOwn(main: mainRelay))
    #expect(bareHost.ownEndpoint(main: mainRelay) == OwnRelayEndpoint(url: bareIP, pin: ownPin))
    #expect(!bareHost.usesOfficialRelay(main: mainRelay))

    // With verified officialOrigins, the bare IP is classified strictly as official, never own.
    let official: Set<String> = [mainRelay, bareIP]
    #expect(!bareHost.isOwn(main: mainRelay, officialOrigins: official))
    #expect(bareHost.ownEndpoint(main: mainRelay, officialOrigins: official) == nil)
    #expect(bareHost.officialURLs(main: mainRelay, officialOrigins: official) == [bareIP])
    #expect(bareHost.usesOfficialRelay(main: mainRelay, officialOrigins: official))

    // Even if `own` accidentally contains a verified official bare IP, ownEndpoint filters it out.
    let taintedDual = HostRelay(id: relayId, urls: [mainRelay], own: OwnRelayEndpoint(url: bareIP, pin: ownPin))
    #expect(taintedDual.ownEndpoint(main: mainRelay, officialOrigins: official) == nil)

    // RelayOwnMessage rejects verified official bare-IP origins.
    let ownMsgJSON: JSONValue = ["type": "relay.own", "own": ["url": .string(bareIP), "pin": .string(ownPin)]]
    #expect(RelayOwnMessage(json: ownMsgJSON, main: mainRelay, officialOrigins: official) == nil)
  }
}

/// A channel to a host on the relay that keeps device sessions, connected through the relay alone
/// while the host's direct address does not answer. The relay is slower, as a path through one is.
private struct MoveSetup: Sendable {
  static let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
  static let relayed = HostReach.relay(origin: mainRelay, region: nil, own: false)

  let setup: RelaySetup
  let channel: RemoteChannel
  let recorder: Recorder

  /// - Parameters:
  ///   - listening: whether the host's welcome lists its direct address.
  ///   - standby: whether the host keeps a standby connection for a session.
  static func onTheRelay(
    listening: Bool = true, standby: Bool = false, timing: RemoteChannel.Timing = fastTiming
  ) async throws -> MoveSetup {
    let setup = await RelaySetup(addresses: [loopback])
    // Slow enough that the direct path still wins when the machine stalls for over 100 ms.
    setup.relays.latency.withLock { $0 = .milliseconds(200) }
    await setup.base.host.useRelay(setup.hostRelay)
    await setup.base.host.listen(at: listening ? [loopback] : [])
    await setup.base.host.speak(3)
    if standby { await setup.base.host.offer(features: [standbyFeature]) }
    setup.directUp.withLock { $0 = false }
    let channel = setup.channel(timing: timing)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [relayed])
    return MoveSetup(setup: setup, channel: channel, recorder: recorder)
  }

  var host: TestHost { setup.base.host }

  func direct(_ up: Bool) { setup.directUp.withLock { $0 = up } }
}

@Suite struct DirectMoves {
  @Test func movesTheSessionToADirectConnectionAndBackToTheRelayWhenItDrops() async throws {
    var timing = fastTiming
    // However long the way back to the relay takes, the host does not count as offline meanwhile.
    timing.reconnecting = patience
    let t = try await MoveSetup.onTheRelay(timing: timing)
    // A request the host read and answered, its answer still on its way when the device moves.
    await t.host.mute(true)
    let pending = Task { try await t.channel.request("echo", "kept") }
    try await waitFor { await t.host.requests.count == 1 }
    await t.host.mute(false)
    // An event the host sends on the relay after the device's hello on the direct connection.
    await t.host.sendLate(["type": "event", "event": ["type": "test"]])

    t.direct(true)
    await t.channel.comparePaths()
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(try await pending.value == "kept")
    try await t.recorder.until { $0.events.count == 1 }
    #expect(await t.host.hellos.last?["resume"] == ["token": "token-1", "received": 0])
    // A host that keeps no standby gets none asked for.
    #expect(await t.host.hellos.last?["standby"] == nil)
    // The screens saw no drop, and the relay connection ended.
    #expect(t.recorder.states == [.connecting, .connected])
    #expect(t.recorder.resumes == 0)
    #expect(t.setup.relays.sockets.allSatisfy { $0.isClosed })
    #expect(try await t.channel.request("echo", 2) == 2)
    #expect(await t.host.requests.map { $0["id"] } == [1, 2])
    // The event came once, from the direct connection.
    #expect(t.recorder.events.count == 1)

    t.direct(false)
    await t.host.drop()
    try await t.recorder.until { $0.states.count == 4 }
    #expect(t.recorder.states == [.connecting, .connected, .reconnecting, .connected])
    #expect(t.recorder.reaches.last == MoveSetup.relayed)
    // Each of the host's messages was counted once, so the session went on again.
    #expect(t.recorder.resumes == 1)
    #expect(await t.host.hellos.last?["resume"]?["received"] == 3)
    #expect(try await t.channel.request("echo", 3) == 3)
    await t.channel.stop()
  }

  @Test func leavesTheRelayConnectionAsItWasWhenNoDirectAddressAnswers() async throws {
    let t = try await MoveSetup.onTheRelay()
    let dialed = t.setup.dials.withLock { $0 }
    await t.channel.comparePaths()
    #expect(t.setup.dials.withLock { $0 } > dialed)
    #expect(t.recorder.states == [.connecting, .connected])
    #expect(t.recorder.reaches == [MoveSetup.relayed])
    #expect(t.setup.relays.sockets.map(\.isClosed) == [false])
    #expect(await t.host.hellos.count == 1)
    #expect(try await t.channel.request("echo", 1) == 1)

    // A later try may still move it.
    t.direct(true)
    await t.channel.comparePaths()
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    await t.channel.stop()
  }

  @Test func startsANewSessionOnTheDirectConnectionWhenTheHostKeptNone() async throws {
    let t = try await MoveSetup.onTheRelay()
    await t.host.mute(true)
    let pending = Task { try await t.channel.request("echo", "lost") }
    try await waitFor { await t.host.requests.count == 1 }
    await t.host.forgetSessions()
    await t.host.mute(false)

    t.direct(true)
    await t.channel.comparePaths()
    await #expect(throws: HostRequestError(code: "host_restarted", message: "The connection to the host dropped.")) {
      try await pending.value
    }
    // The screens read everything again.
    try await t.recorder.until { $0.states.count == 4 }
    #expect(t.recorder.states == [.connecting, .connected, .reconnecting, .connected])
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(t.recorder.resumes == 0)
    #expect(try await t.channel.request("echo", 1) == 1)
    await t.channel.stop()
  }

  @Test func triesDirectlyOnceTheHostListensDirectly() async throws {
    var timing = fastTiming
    timing.compareAfter = .milliseconds(20)
    let t = try await MoveSetup.onTheRelay(listening: false, timing: timing)
    #expect(await t.channel.host.addresses.isEmpty)
    t.direct(true)
    await t.host.listen(at: [MoveSetup.loopback])
    try await t.host.send(["type": "addresses", "addresses": [["host": "127.0.0.1", "port": 47123]]])
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(t.recorder.states == [.connecting, .connected])
    await t.channel.stop()
  }

  @Test func triesDirectlyOnlyInTheForegroundAndOnComingBack() async throws {
    let t = try await MoveSetup.onTheRelay()
    t.direct(true)
    await t.channel.setForeground(false)
    let dialed = t.setup.dials.withLock { $0 }
    await t.channel.comparePaths()
    #expect(t.setup.dials.withLock { $0 } == dialed)
    #expect(t.recorder.reaches == [MoveSetup.relayed])

    await t.channel.setForeground(true)
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(t.recorder.states == [.connecting, .connected])
    await t.channel.stop()
  }

  @Test func pingsAndComparesOnANetworkChange() async throws {
    let t = try await MoveSetup.onTheRelay()
    t.direct(true)
    await t.channel.networkChanged()
    try await waitFor { await t.host.pings == 1 }
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    await t.channel.stop()
  }
}

@Suite struct RelayTurnedOff {
  @Test func endsTheSessionOnTheRelayAndReachesTheHostDirectly() async throws {
    let t = try await MoveSetup.onTheRelay()
    t.direct(true)
    t.setup.relayOn.withLock { $0 = false }
    await t.channel.relayChanged()
    try await t.recorder.until { $0.states.last == .connected && $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(t.setup.relays.sockets.allSatisfy { $0.isClosed })
    #expect(try await t.channel.request("echo", 1) == 1)
    // Comparing the paths later never takes it back to the relay, nor keeps one as standby.
    let opened = t.setup.relays.opened.count
    await t.channel.comparePaths()
    #expect(t.setup.relays.opened.count == opened)
    await t.channel.stop()
  }

  @Test func dropsARelayStandbyAndJoinsNoneWhileOff() async throws {
    let t = try await MoveSetup.onTheRelay(standby: true)
    t.direct(true)
    await t.channel.comparePaths()
    try await t.recorder.until { $0.reaches.count == 2 }
    try await waitFor { await t.host.hasStandby }
    t.setup.relayOn.withLock { $0 = false }
    await t.channel.relayChanged()
    try await waitFor { t.setup.relays.sockets.allSatisfy { $0.isClosed } }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(try await t.channel.request("echo", 2) == 2)
    await t.channel.stop()
  }
}

@Suite struct StandbyMoves {
  @Test func keepsTheRelayAsStandbyAndPromotesItWhenTheDirectPathDrops() async throws {
    let t = try await MoveSetup.onTheRelay(standby: true)
    t.direct(true)
    await t.channel.comparePaths()
    try await t.recorder.until { $0.reaches.count == 2 }
    #expect(t.recorder.reaches.last == .direct(MoveSetup.loopback))
    #expect(await t.host.hellos.last?["standby"] == "keep")
    try await waitFor { await t.host.hasStandby }
    // The relay connection stays open beside the direct one.
    #expect(t.setup.relays.sockets.map(\.isClosed) == [false])
    #expect(try await t.channel.request("echo", 1) == 1)

    // An event the host sends just before the direct path goes, which the device never reads there.
    await t.host.mute(true)
    try await t.host.send(["type": "event", "event": ["type": "test"]])
    await t.host.mute(false)
    t.direct(false)
    await t.host.drop()
    try await t.recorder.until { $0.reaches.count == 3 }
    #expect(t.recorder.reaches.last == MoveSetup.relayed)
    // The standby took the session over with nothing shown and nothing dialed.
    #expect(await t.host.promotes.count == 1)
    #expect(t.recorder.states == [.connecting, .connected])
    #expect(t.setup.relays.sockets.count == 1)
    try await t.recorder.until { $0.events.count == 1 }
    #expect(try await t.channel.request("echo", 2) == 2)
    await t.channel.stop()
  }

  @Test func joinsARelayStandbyWhenItConnectsDirectlyFirst() async throws {
    let setup = await RelaySetup(addresses: [MoveSetup.loopback])
    setup.relays.latency.withLock { $0 = .milliseconds(30) }
    await setup.base.host.useRelay(setup.hostRelay)
    await setup.base.host.listen(at: [MoveSetup.loopback])
    await setup.base.host.speak(3)
    await setup.base.host.offer(features: [standbyFeature])
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.direct(MoveSetup.loopback)])
    try await waitFor { await channel.hasStandby }
    let hello = await setup.base.host.hellos.last
    #expect(hello?["standby"] == "join")
    // The join named the session without spending its token.
    #expect(hello?["resume"]?["token"] == "token-1")
    #expect(try await channel.request("echo", 1) == 1)

    setup.directUp.withLock { $0 = false }
    await setup.base.host.drop()
    try await recorder.until { $0.reaches.count == 2 }
    #expect(recorder.reaches.last == .relay(origin: mainRelay, region: nil, own: false))
    #expect(recorder.states == [.connecting, .connected])
    #expect(try await channel.request("echo", 2) == 2)
    await channel.stop()
  }

  @Test func joinsAnotherStandbyAfterOneEnds() async throws {
    var timing = fastTiming
    timing.rejoin = .milliseconds(50)
    let t = try await MoveSetup.onTheRelay(standby: true, timing: timing)
    t.direct(true)
    await t.channel.comparePaths()
    try await waitFor { await t.host.hasStandby }
    await t.host.dropStandby()
    try await waitFor { await t.host.hasStandby }
    #expect(await t.host.hellos.last?["standby"] == "join")
    #expect(t.setup.relays.sockets.count == 2)
    await t.channel.stop()
  }

  @Test func takesTheSessionBackWhenTheNewPathGetsNoWelcome() async throws {
    let t = try await MoveSetup.onTheRelay(standby: true)
    await t.host.loseNextWelcome()
    t.direct(true)
    await t.channel.comparePaths()
    // The host moved the session to the direct connection, whose welcome never came; the relay
    // connection, now its standby, takes it back.
    try await waitFor { await t.host.promotes.count == 1 }
    #expect(try await t.channel.request("echo", 1) == 1)
    #expect(t.recorder.reaches.allSatisfy { $0 == MoveSetup.relayed })
    #expect(t.recorder.states == [.connecting, .connected])
    try await t.host.send(["type": "event", "event": ["type": "test"]])
    try await t.recorder.until { $0.events.count == 1 }
    await t.channel.stop()
  }
}

@Suite struct RelayPairings {
  private func pairing(_ setup: RelaySetup, code: PairingCode, timing: RemoteChannel.Timing = fastTiming)
    -> RemoteChannel
  {
    let host = setup.base.host
    return RemoteChannel(
      pairing: code, device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.2.3", platform: "ios"), deviceKey: { [device = setup.base.device] in device },
      store: setup.base.store, relay: setup.access, timing: timing,
      connect: { address in
        guard address.host == "127.0.0.1" else { throw TransportError.closed }
        return await host.connect()
      })
  }

  private func code(_ setup: RelaySetup, secret: Data, addresses: [DirectAddress] = []) -> PairingCode {
    PairingCode(hostKey: setup.base.host.key.publicKey, secret: secret, addresses: addresses, relay: setup.hostRelay)
  }

  @Test func pairsThroughTheRelayFromACodeWithRelaysAlone() async throws {
    let setup = await RelaySetup()
    let secret = Data(repeating: 9, count: 32)
    await setup.base.host.open(code: secret)
    let channel = pairing(setup, code: code(setup, secret: secret))
    let host = try await channel.pair()
    #expect(host.name == "Studio")
    // The welcome named no relay; the code's stands in.
    #expect(host.relay == setup.hostRelay)
    #expect(host.lastRelay == mainRelay)
    #expect(setup.base.store.hosts == [host])
    await channel.stop()
  }

  @Test func saysACodeWithRelaysAloneNeedsTheHostOwnersAccount() async throws {
    let setup = await RelaySetup()
    let secret = Data(repeating: 9, count: 32)
    await setup.base.host.open(code: secret)
    setup.tokens.withLock { $0 = [nil] }
    let started = ContinuousClock.now
    await #expect(throws: PairingError.signedOut) { try await pairing(setup, code: code(setup, secret: secret)).pair() }
    #expect(ContinuousClock.now - started < fastTiming.pairing / 3)

    setup.tokens.withLock { $0 = ["token-b"] }
    await #expect(throws: PairingError.wrongAccount) {
      try await pairing(setup, code: code(setup, secret: secret)).pair()
    }
    #expect(setup.base.store.hosts.isEmpty)
  }

  @Test func reachesAHostOnItsOwnRelayWithNoTokenSignedOutAndWithTheKettuRelayOff() async throws {
    let setup = await RelaySetup()
    setup.tokens.withLock { $0 = [nil] }
    setup.relayOn.withLock { $0 = false }
    let own = HostRelay(id: setup.hostRelay.id, urls: [ownRelay], pin: ownPin)
    setup.relays.own(ownRelay)
    await setup.base.host.useRelay(own)
    var known = setup.base.known
    known.relay = own
    let channel = setup.channel(known: known)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: ownRelay, region: nil, own: true)])
    #expect(setup.relays.connects.map(\.origin) == [ownRelay])
    #expect(setup.relays.connects.allSatisfy { $0.token == nil })
    #expect(setup.relays.pins.values.allSatisfy { $0 == ownPin })
    // The account was never asked for a token to give it.
    #expect(setup.refusedTokens.withLock { $0 }.isEmpty)
    // Turning the Kettu relay off again leaves the owner's relay alone.
    await channel.relayChanged()
    #expect(try await channel.request("echo", "still here") == "still here")
    await channel.stop()
  }

  @Test func saysWhetherTheOwnersRelayOrTheHostIsUnreachable() async throws {
    let setup = await RelaySetup()
    let own = HostRelay(id: setup.hostRelay.id, urls: [ownRelay], pin: ownPin)
    setup.relays.own(ownRelay)
    setup.relays.offline(own.id)
    var known = setup.base.known
    known.relay = own
    var channel = setup.channel(known: known)
    var recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .hostOffline(since: nil) }
    #expect(recorder.reaches.first == .missed(relay: .hostOffline))
    await channel.stop()

    setup.relays.set(.down, for: ownRelay)
    channel = setup.channel(known: known)
    recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }
    #expect(recorder.reaches.first == .missed(relay: .unreachable))
    await channel.stop()
  }

  @Test func pairsThroughTheOwnersRelayWhileSignedOut() async throws {
    let setup = await RelaySetup()
    setup.tokens.withLock { $0 = [nil] }
    setup.relays.own(ownRelay)
    let secret = Data(repeating: 9, count: 32)
    await setup.base.host.open(code: secret)
    let own = HostRelay(id: setup.hostRelay.id, urls: [ownRelay], pin: ownPin)
    let code = PairingCode(hostKey: setup.base.host.key.publicKey, secret: secret, addresses: [], relay: own)
    #expect(code.version == PairingCode.pinnedVersion)
    #expect(!code.needsAccount(main: mainRelay))
    let host = try await pairing(setup, code: code).pair()
    #expect(host.relay == own)
    #expect(setup.relays.connects.allSatisfy { $0.token == nil })
  }

  @Test func followsTheHostToTheRelayItMovesTo() async throws {
    let setup = await RelaySetup()
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    let own = HostRelay(id: setup.hostRelay.id, urls: [ownRelay], pin: ownPin)
    try await setup.base.host.send([
      "type": "relay", "relay": ["id": .string(own.id), "urls": [.string(ownRelay)], "pin": .string(ownPin)],
    ])
    try await waitFor { setup.base.store.hosts.first?.relay == own }
    try await setup.base.host.send(["type": "relay", "relay": ["id": "NOT-AN-ID", "urls": []]])
    // Messages arrive in order, so the echo comes after the relay this side cannot read.
    #expect(try await channel.request("echo", "after") == "after")
    #expect(setup.base.store.hosts.first?.relay == own)
    try await setup.base.host.send(["type": "relay", "relay": .null])
    try await waitFor { setup.base.store.hosts.first?.relay == nil }
    await channel.stop()
  }

  @Test func pairsDirectlyWithACodeThatAlsoHasAddressesWhileSignedOut() async throws {
    let setup = await RelaySetup()
    let secret = Data(repeating: 9, count: 32)
    await setup.base.host.open(code: secret)
    setup.tokens.withLock { $0 = [nil] }
    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let host = try await pairing(setup, code: code(setup, secret: secret, addresses: [loopback])).pair()
    #expect(host.name == "Studio")
    #expect(setup.relays.opened.isEmpty)
  }

  @Test func isolatesTokensAcrossMixedEndpointsAndFollowsRelayOwnUpdates() async throws {
    let setup = await RelaySetup()
    let ownEndpoint = OwnRelayEndpoint(url: ownRelay, pin: ownPin)
    let dual = HostRelay(id: setup.hostRelay.id, urls: [mainRelay, regionRelay], own: ownEndpoint)
    #expect(!dual.isOwn(main: mainRelay))
    #expect(dual.ownEndpoint(main: mainRelay) == ownEndpoint)
    #expect(dual.officialURLs(main: mainRelay) == [mainRelay, regionRelay])

    // Dialing mixed endpoints never leaks the account token to owner-hosted endpoints.
    let relays = FakeRelays()
    relays.own(ownRelay)
    relays.online(relayId, host: TestHost())
    relays.set(.down, for: regionRelay)
    let dialResult = try await Relay.dial(
      relays: [RelayEndpoint(origin: regionRelay), RelayEndpoint(origin: ownRelay, pin: ownPin, sendsToken: false)],
      id: relayId, token: "token-a", timeout: .seconds(2), stagger: .milliseconds(20), open: relays.open)
    guard case .joined(_, let origin) = dialResult else { Issue.record("Expected own join"); return }
    #expect(origin == ownRelay)
    #expect(relays.connects.first { $0.origin == ownRelay }?.token == nil)

    // Channel over dual-relay reaches host via own relay even when signed out / official is down,
    // and updates own endpoint metadata upon receiving `relay.own`.
    setup.tokens.withLock { $0 = [nil] }
    setup.relays.own(ownRelay)
    await setup.base.host.useRelay(dual)
    var known = setup.base.known
    known.relay = dual
    let channel = setup.channel(known: known)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: ownRelay, region: nil, own: true))
    #expect(setup.relays.connects.allSatisfy { $0.token == nil })

    let nextOwn = "https://other-own.example.com"
    try await setup.base.host.send([
      "type": "relay.own",
      "own": ["url": .string(nextOwn), "rtt": 12],
    ])
    try await waitFor { setup.base.store.hosts.first?.relay?.own == OwnRelayEndpoint(url: nextOwn, pin: nil) }
    await channel.stop()
  }
}

@Suite struct RelayStabilityAndKeepalive {
  @Test func verifiesDefaultDirectAndRelayKeepaliveTimings() {
    let timing = RemoteChannel.Timing()
    #expect(timing.quiet == .seconds(10))
    #expect(timing.answer == .seconds(5))
    #expect(timing.waitingQuiet == .seconds(2))
    #expect(timing.waitingAnswer == .seconds(3))
    #expect(timing.relayWaitingQuiet == .seconds(3))
    #expect(timing.relayWaitingEarlyCompare == .seconds(2))
    #expect(timing.relayWaitingAnswer == .seconds(6))
  }

  @Test func triggersEarlyCompareOnStalledRelayRequestAndRescuesSessionWithoutDrop() async throws {
    let setup = await RelaySetup()
    let named = HostRelay(id: setup.hostRelay.id, urls: [regionRelay, mainRelay])
    await setup.base.host.useRelay(named)
    await setup.base.host.speak(3)

    var known = setup.base.known
    known.relay = named
    known.lastRelay = regionRelay

    var timing = fastTiming
    timing.quiet = .seconds(60)
    timing.answer = .seconds(60)
    timing.compareAfter = .seconds(60)
    timing.relayWaitingQuiet = .milliseconds(60)
    timing.relayWaitingEarlyCompare = .milliseconds(50)
    timing.relayWaitingAnswer = .milliseconds(1500)

    let channel = setup.channel(known: known, timing: timing)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: regionRelay, region: "hk", own: false)])

    // Silence the active regionRelay connection; early compare fires at 60+50=110ms (well before
    // the 1560ms hard disconnect), seamlessly switches to mainRelay, and answers the request.
    await setup.base.host.silence()
    let started = ContinuousClock.now
    let answer = try await channel.request("echo", "rescued")
    let elapsed = ContinuousClock.now - started
    #expect(answer == "rescued")
    #expect(elapsed < .milliseconds(1200))
    try await recorder.until { $0.reaches.last == .relay(origin: mainRelay, region: nil, own: false) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  @Test func cancelsRelayHardDropWhenTrafficArrivesBetweenEarlyCompareAndAnswerDeadline() async throws {
    let setup = await RelaySetup()
    await setup.base.host.useRelay(setup.hostRelay)
    await setup.base.host.speak(3)

    var timing = fastTiming
    timing.quiet = .seconds(60)
    timing.answer = .seconds(60)
    timing.compareAfter = .seconds(60)
    timing.relayWaitingQuiet = .milliseconds(60)
    timing.relayWaitingEarlyCompare = .milliseconds(50)
    timing.relayWaitingAnswer = .milliseconds(500)

    let channel = setup.channel(timing: timing)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    // Mute host replies and delay pong until 180ms after the ping (past early compare at 50ms,
    // before hard drop at 500ms); traffic arriving cancels the hard drop on the same socket.
    await setup.base.host.delayPong(.milliseconds(180))
    await setup.base.host.mute(true)
    let pending = Task { try await channel.request("echo", "delayed") }
    try await waitFor { await setup.base.host.pings >= 1 }
    try await Task.sleep(for: .milliseconds(250))
    await setup.base.host.mute(false)
    // Release response by sending a follow-up or letting the pong clear the timer; verify no drop.
    #expect(await setup.base.host.connections == 1)
    #expect(recorder.states == [.connecting, .connected])
    try await Task.sleep(for: .milliseconds(350))
    #expect(await setup.base.host.connections == 1)
    pending.cancel()
    await channel.stop()
  }

  @Test func hardDisconnectsStalledRelayRequestAfterRelayWaitingAnswer() async throws {
    let setup = await RelaySetup()
    await setup.base.host.useRelay(setup.hostRelay)
    await setup.base.host.speak(3)

    var timing = fastTiming
    timing.quiet = .seconds(60)
    timing.answer = .seconds(60)
    timing.compareAfter = .seconds(60)
    // Keep direct timings much shorter so this proves relay sessions use relayWaiting* timings.
    timing.waitingQuiet = .milliseconds(20)
    timing.waitingAnswer = .milliseconds(20)
    timing.relayWaitingQuiet = .milliseconds(60)
    timing.relayWaitingEarlyCompare = .milliseconds(50)
    timing.relayWaitingAnswer = .milliseconds(220)

    let channel = setup.channel(timing: timing)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    await setup.base.host.silence()
    let started = ContinuousClock.now
    let pending = Task { try await channel.request("echo", "stalled-relay") }
    try await waitFor { await setup.base.host.connections == 2 }
    let elapsed = ContinuousClock.now - started
    // Hard disconnect must occur after relayWaitingQuiet + relayWaitingAnswer (280ms), not 40ms or 110ms.
    #expect(elapsed >= .milliseconds(240))
    #expect(elapsed < .seconds(2))
    pending.cancel()
    await channel.stop()
  }

  @Test func avoidsDroppedRelayOnReconnectWithoutRegionService() async throws {
    let setup = await RelaySetup()
    let named = HostRelay(id: setup.hostRelay.id, urls: [mainRelay, regionRelay])
    await setup.base.host.useRelay(named)
    await setup.base.host.speak(3)

    var known = setup.base.known
    known.relay = named
    known.lastRelay = regionRelay

    let channel = setup.channel(known: known)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: regionRelay, region: "hk", own: false)])

    // Dropping regionRelay puts it into 90s cooldown; reconnect must try healthy mainRelay first.
    let openedBeforeDrop = setup.relays.opened.count
    await setup.base.host.drop()
    try await recorder.until { $0.reaches.last == .relay(origin: mainRelay, region: nil, own: false) }
    #expect(setup.relays.opened.dropFirst(openedBeforeDrop).first?.host() == URL(string: mainRelay)?.host())
    await channel.stop()
  }

  @Test func reconnectClosesStandbyInsteadOfResumingSilently() async throws {
    let setup = await RelaySetup(addresses: [MoveSetup.loopback])
    setup.relays.latency.withLock { $0 = .milliseconds(30) }
    await setup.base.host.useRelay(setup.hostRelay)
    await setup.base.host.listen(at: [MoveSetup.loopback])
    await setup.base.host.speak(3)
    await setup.base.host.offer(features: [standbyFeature])

    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .direct(MoveSetup.loopback))
    try await waitFor { await channel.hasStandby }
    let standbySocket = try #require(setup.relays.sockets.first)

    // Explicit `reconnect()` must close the standby and establish a brand-new non-resumed session
    // instead of silently promoting the standby while keeping `.connected`.
    await channel.reconnect()
    try await waitFor { standbySocket.isClosed }
    try await recorder.until { $0.states.count == 4 }
    #expect(recorder.states == [.connecting, .connected, .reconnecting, .connected])
    #expect(recorder.resumes == 0)
    #expect(await setup.base.host.promotes.isEmpty)
    #expect(try await channel.request("echo", "fresh-after-standby") == "fresh-after-standby")
    await channel.stop()
  }
}

extension TestHost {
  func useRelay(_ relay: HostRelay?) { self.relay = relay }
  /// The direct addresses its welcomes list.
  func listen(at addresses: [DirectAddress]) { self.addresses = addresses }
}
