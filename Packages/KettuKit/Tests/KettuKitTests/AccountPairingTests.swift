import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// The discovery handshake, the device's commit and the codes as the hosts' own
/// `src/shared/remote/discovery.ts` makes them, written by tools/channel-fixtures/generate.mjs.
struct DiscoveryVectors: Decodable {
  struct Code: Decodable {
    var handshakeHash: String
    var hostNonce: String
    var deviceNonce: String
    var code: String
  }

  var source: String
  var deviceStatic: String
  var deviceEphemeral: String
  var hostStatic: String
  var hostEphemeral: String
  var prologue: String
  var messages: [String]
  var handshakeHash: String
  var deviceNonce: String
  var commit: String
  var hostNonce: String
  var code: String
  var codes: [Code]

  static let file: DiscoveryVectors? = try? JSONDecoder().decode(
    DiscoveryVectors.self, from: resource("discovery-vectors"))
}

@Suite struct DiscoveryExchange {
  @Test func handshakesAsTheHostsDoWithTheDiscoveryPrologue() throws {
    let vectors = try #require(DiscoveryVectors.file)
    #expect(vectors.source.hasPrefix("KettuAI/Kettu "))
    #expect(Discovery.prologue == Data(vectors.prologue.utf8))
    let device = try NoiseKeyPair(rawPrivateKey: fromHex(vectors.deviceStatic))
    let host = try NoiseKeyPair(rawPrivateKey: fromHex(vectors.hostStatic))
    var initiator = try NoiseHandshake(
      pattern: .ik, role: .initiator(remoteStaticKey: host.publicKey), staticKey: device,
      prologue: Discovery.prologue, ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(vectors.deviceEphemeral)))
    #expect(toHex(try initiator.writeMessage()) == vectors.messages[0])
    _ = try initiator.readMessage(fromHex(vectors.messages[1]))
    #expect(toHex(try initiator.handshakeHash) == vectors.handshakeHash)

    // The channel's own prologue gives another hash, so a code is never one of a paired device's.
    var paired = try NoiseHandshake(
      pattern: .ik, role: .initiator(remoteStaticKey: host.publicKey), staticKey: device,
      ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(vectors.deviceEphemeral)))
    #expect(toHex(try paired.writeMessage()) != vectors.messages[0])
  }

  @Test func commitsAndWorksOutTheCodeAsTheHostsDo() throws {
    let vectors = try #require(DiscoveryVectors.file)
    #expect(Discovery.commit(fromHex(vectors.deviceNonce)) == vectors.commit)
    let code = Discovery.code(
      handshakeHash: fromHex(vectors.handshakeHash), hostNonce: fromHex(vectors.hostNonce),
      deviceNonce: fromHex(vectors.deviceNonce))
    #expect(code == vectors.code)
    #expect(vectors.codes.count == 8)
    for fixture in vectors.codes {
      let code = Discovery.code(
        handshakeHash: fromHex(fixture.handshakeHash), hostNonce: fromHex(fixture.hostNonce),
        deviceNonce: fromHex(fixture.deviceNonce))
      #expect(code == fixture.code)
      #expect(code.count == 6 && code.allSatisfy(\.isNumber))
    }
  }

  @Test func takesOnlyTheHostsNonceInItsExactShape() {
    let nonce = Data(repeating: 7, count: 32)
    let text = base64URL(nonce)
    #expect(Discovery.hostNonce(["type": "pair-nonce", "nonce": .string(text)]) == nonce)
    #expect(Discovery.hostNonce(["type": "pair-nonce", "nonce": .string(text), "extra": 1]) == nil)
    #expect(Discovery.hostNonce(["type": "pair-reveal", "nonce": .string(text)]) == nil)
    #expect(Discovery.hostNonce(["type": "pair-nonce", "nonce": .string(base64URL(Data(count: 31)))]) == nil)
    #expect(Discovery.hostNonce(["type": "pair-nonce", "nonce": .string(nonce.base64EncodedString())]) == nil)
    #expect(Discovery.hostNonce(["type": "pair-nonce"]) == nil)
  }

  @Test func sendsTheMessagesTheHostsRead() {
    let nonce = Data(repeating: 9, count: 32)
    #expect(Discovery.commitMessage(nonce) == ["type": "pair-commit", "commit": .string(Discovery.commit(nonce))])
    #expect(Discovery.revealMessage(nonce) == ["type": "pair-reveal", "nonce": .string(base64URL(nonce))])
    #expect(Discovery.confirmMessage == ["type": "pair-confirm"])
    #expect(Discovery.nonce().count == 32)
    #expect(Discovery.nonce() != Discovery.nonce())
  }
}

@Suite struct AccountHostListing {
  private static let key = Data((0..<32).map { UInt8($0) })
  private static let id = Relay.hostId(publicKey: Data(repeating: 1, count: 32))

  private static func body(_ hosts: [JSONValue]) -> Data {
    try! JSONEncoder().encode(JSONValue.object(["hosts": .array(hosts)]))
  }

  private static func host(
    id: String = id, key: Data = key, name: String = "Mac Studio", clientId: JSONValue? = nil
  ) -> JSONValue {
    var entry: JSONObject = [
      "id": .string(id), "key": .string(base64URL(key)), "name": .string(name), "platform": "darwin",
    ]
    if let clientId { entry["clientId"] = clientId }
    return .object(entry)
  }

  @Test func readsWhatTheRelayLists() throws {
    let listed = try #require(Discovery.listed(Self.body([Self.host()])))
    #expect(listed == [Discovery.ListedHost(id: Self.id, publicKey: Self.key, name: "Mac Studio", platform: "darwin")])
  }

  @Test func readsOptionalClientIdAndIgnoresMalformedValues() throws {
    let valid64 = String(repeating: "a", count: 64)
    let validListed = try #require(
      Discovery.listed(
        Self.body([
          Self.host(clientId: "fam-1"),
          Self.host(name: "Workstation", clientId: .string(valid64)),
          Self.host(name: "Legacy"),
        ])))
    #expect(validListed.map(\.clientId) == ["fam-1", valid64, nil])

    let ignored: [JSONValue] = [
      "", "   ", " fam-1 ", "bad id", "fam/1", "fam\n1", .string(String(repeating: "a", count: 65)), "fam-é", .null,
      42, true,
    ]
    for malformed in ignored {
      let parsed = try #require(Discovery.listed(Self.body([Self.host(clientId: malformed)])))
      #expect(parsed.count == 1)
      #expect(parsed[0].clientId == nil)
    }
  }

  @Test func refusesAListWithAnythingAmiss() {
    let bad: [JSONValue] = [
      ["id": "not an id", "key": .string(base64URL(Self.key)), "name": "Mac", "platform": "darwin"],
      ["id": .string(Self.id), "key": .string(base64URL(Data(count: 31))), "name": "Mac", "platform": "darwin"],
      ["id": .string(Self.id), "key": .string(base64URL(Self.key)), "name": "", "platform": "darwin"],
      ["id": .string(Self.id), "key": .string(base64URL(Self.key)), "name": "Mac\u{7}", "platform": "darwin"],
      ["id": .string(Self.id), "key": .string(base64URL(Self.key)), "name": "Mac", "platform": "Darwin OS"],
      [
        "id": .string(Self.id), "key": .string(base64URL(Self.key)), "name": .string(String(repeating: "a", count: 65)),
        "platform": "darwin",
      ],
    ]
    for entry in bad { #expect(Discovery.listed(Self.body([Self.host(), entry])) == nil) }
    #expect(Discovery.listed(Self.body(Array(repeating: Self.host(), count: 65))) == nil)
    #expect(Discovery.listed(Data("{}".utf8)) == nil)
  }

  @Test func asksEachRelayWithTheTokenAndKeepsEachHostOnce() async {
    let other = Data(repeating: 2, count: 32)
    let otherId = Relay.hostId(publicKey: other)
    let asked = Mutex<[String]>([])
    let result = await Discovery.accountHosts(
      relays: ["https://relay.kettu.sh", "https://hk.relay.kettu.sh"], token: "t0ken",
      paired: [Data(repeating: 9, count: 32)]
    ) { url, token in
      asked.withLock { $0.append("\(url.absoluteString) \(token)") }
      if url.host() == "hk.relay.kettu.sh" {
        return (200, Self.body([Self.host(), Self.host(id: otherId, key: other, name: "dev-box")]))
      }
      return (
        200,
        Self.body([
          Self.host(),
          Self.host(
            id: Relay.hostId(publicKey: Data(repeating: 9, count: 32)), key: Data(repeating: 9, count: 32),
            name: "Paired"),
        ])
      )
    }
    #expect(
      Set(asked.withLock { $0 })
        == ["https://relay.kettu.sh/v1/hosts t0ken", "https://hk.relay.kettu.sh/v1/hosts t0ken"])
    guard case .listed(let hosts) = result else { return #expect(Bool(false)) }
    #expect(hosts.map(\.name) == ["Mac Studio", "dev-box"])
    #expect(hosts[0].relays == ["https://relay.kettu.sh", "https://hk.relay.kettu.sh"])
    #expect(hosts[1].relays == ["https://hk.relay.kettu.sh"])
  }

  @Test func keepsNonNilClientIdWhenMergingDuplicatesAcrossRelays() async {
    let secondKey = Data(repeating: 4, count: 32)
    let secondId = Relay.hostId(publicKey: secondKey)
    let result = await Discovery.accountHosts(
      relays: ["https://relay.kettu.sh", "https://hk.relay.kettu.sh"], token: "t0ken", paired: []
    ) { url, _ in
      if url.host() == "hk.relay.kettu.sh" {
        return (
          200,
          Self.body([
            Self.host(clientId: "fam-1"),
            Self.host(id: secondId, key: secondKey, name: "Office PC"),
          ])
        )
      }
      return (
        200,
        Self.body([
          Self.host(),
          Self.host(id: secondId, key: secondKey, name: "Office PC", clientId: "fam-2"),
        ])
      )
    }
    guard case .listed(let hosts) = result else { return #expect(Bool(false)) }
    #expect(hosts.map(\.name) == ["Mac Studio", "Office PC"])
    #expect(hosts.map(\.clientId) == ["fam-1", "fam-2"])
    #expect(hosts[0].relays == ["https://relay.kettu.sh", "https://hk.relay.kettu.sh"])
    #expect(hosts[1].relays == ["https://relay.kettu.sh", "https://hk.relay.kettu.sh"])
  }

  @Test func saysWhyWhenNoRelayLists() async {
    #expect(
      await Discovery.accountHosts(relays: ["https://relay.kettu.sh"], token: nil, paired: []) { _, _ in (200, Data()) }
        == .signedOut)
    #expect(
      await Discovery.accountHosts(relays: ["https://relay.kettu.sh"], token: "t", paired: []) { _, _ in (401, Data()) }
        == .signedOut)
    #expect(
      await Discovery.accountHosts(relays: ["https://relay.kettu.sh"], token: "t", paired: []) { _, _ in (503, Data()) }
        == .unavailable)
    #expect(
      await Discovery.accountHosts(relays: ["https://relay.kettu.sh"], token: "t", paired: []) { _, _ in
        throw URLError(.notConnectedToInternet)
      } == .unavailable)
  }

  @Test func queriesPinnedRegionalEndpointsAndPreservesPinsAcrossMergedHosts() async {
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let shOrigin = "https://203.0.113.7:7443"
    let mainOrigin = "https://relay.kettu.sh"
    let secondKey = Data(repeating: 6, count: 32)
    let secondId = Relay.hostId(publicKey: secondKey)

    let queried = Mutex<[(origin: String, pin: String?, path: String)]>([])
    let result = await Discovery.accountHosts(
      endpoints: [
        RelayEndpoint(origin: shOrigin, pin: pin),
        RelayEndpoint(origin: mainOrigin),
      ],
      token: "relay-tok",
      paired: []
    ) { endpoint, url, token in
      #expect(token == "relay-tok")
      queried.withLock { $0.append((endpoint.origin, endpoint.pin, url.path)) }
      if endpoint.origin == shOrigin {
        return (
          200,
          Self.body([
            Self.host(name: "Studio"),
            Self.host(id: secondId, key: secondKey, name: "CN Box"),
          ])
        )
      }
      // Main relay is unreachable, simulating blocked main while pinned regional node succeeds.
      throw URLError(.timedOut)
    }

    let seen = queried.withLock { $0 }
    #expect(seen.contains { $0.origin == shOrigin && $0.pin == pin && $0.path == "/v1/hosts" })
    #expect(seen.contains { $0.origin == mainOrigin && $0.pin == nil && $0.path == "/v1/hosts" })

    guard case .listed(let hosts) = result else { return #expect(Bool(false)) }
    #expect(hosts.map(\.name) == ["Studio", "CN Box"])
    #expect(hosts[0].relayEndpoints == [RelayEndpoint(origin: shOrigin, pin: pin)])
    #expect(hosts[1].relayEndpoints == [RelayEndpoint(origin: shOrigin, pin: pin)])
    #expect(!hosts[0].isOwnRelayOnly)
    #expect(hosts[0].ownRelayOrigin == nil)
  }

  @Test func ownRelayHostsListsUnpairedHostsWithPinAndNoTokenFlag() async {
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let origin = "https://203.0.113.9:7443"
    let accessKey = "krk_own_discovery_secret_9876"
    let pairedKey = Data(repeating: 9, count: 32)
    let secondKey = Data(repeating: 5, count: 32)
    let secondId = Relay.hostId(publicKey: secondKey)

    let seen = Mutex<[(endpoint: RelayEndpoint, url: String, key: String)]>([])
    let result = await Discovery.ownRelayHosts(
      link: OwnRelay.Link(url: origin, key: accessKey, pin: pin),
      paired: [pairedKey]
    ) { endpoint, url, token in
      seen.withLock { $0.append((endpoint, url.absoluteString, token)) }
      return (
        200,
        Self.body([
          Self.host(name: "Studio"),
          Self.host(name: "Studio Dup"),
          Self.host(id: Relay.hostId(publicKey: pairedKey), key: pairedKey, name: "Already Paired"),
          Self.host(id: secondId, key: secondKey, name: "Linux Box"),
        ])
      )
    }

    let requests = seen.withLock { $0 }
    #expect(requests.count == 1)
    #expect(requests[0].endpoint == RelayEndpoint(origin: origin, pin: pin, sendsToken: false))
    #expect(requests[0].url == "\(origin)/v1/hosts")
    #expect(requests[0].key == accessKey)

    guard case .listed(let hosts) = result else { return #expect(Bool(false)) }
    #expect(hosts.map(\.name) == ["Studio", "Linux Box"])
    for host in hosts {
      #expect(host.isOwnRelayOnly)
      #expect(host.ownRelayOrigin == origin)
      #expect(host.relays == [origin])
      #expect(host.relayEndpoints == [RelayEndpoint(origin: origin, pin: pin, sendsToken: false)])
    }
  }

  @Test func ownRelayHostsMapsAuthUnsupportedAndUnreachableStatuses() async {
    let link = OwnRelay.Link(url: "https://relay.example.com", key: "krk_valid_access_key_1234")
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (401, Data()) } == .keyRefused)
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (403, Data()) } == .keyRefused)
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (404, Data()) } == .unsupported)
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (501, Data()) } == .unsupported)
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (302, Data()) } == .unreachable)
    #expect(await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (503, Data()) } == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in (200, Data("not-json".utf8)) } == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(link: link, paired: []) { _, _, _ in throw URLError(.timedOut) } == .unreachable)
  }

  @Test func ownRelayHostsRejectsOfficialDomainsPlainHttpMissingKeyAndInvalidPinWithoutFetching() async {
    let fetchCount = Mutex(0)
    let spy: Discovery.EndpointFetch = { _, _, _ in
      fetchCount.withLock { $0 += 1 }
      return (200, Self.body([]))
    }
    let validKey = "krk_valid_access_key_1234"
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"

    // 严禁把自建中继访问密钥发往 Kettu 官方域名或公网明文 HTTP。
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "https://relay.kettu.sh", key: validKey), paired: [], fetch: spy)
        == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "https://hk.relay.kettu.sh", key: validKey), paired: [], fetch: spy)
        == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "http://relay.example.com", key: validKey), paired: [], fetch: spy)
        == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "http://127.0.0.1:8080", key: validKey, pin: pin), paired: [], fetch: spy)
        == .unreachable)
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "https://relay.example.com", key: nil), paired: [], fetch: spy)
        == .keyRefused)
    #expect(
      await Discovery.ownRelayHosts(
        link: OwnRelay.Link(url: "https://relay.example.com", key: "short"), paired: [], fetch: spy)
        == .keyRefused)
    #expect(fetchCount.withLock { $0 } == 0)

    // 回环地址允许明文 HTTP（无 pin）。
    let loopback = await Discovery.ownRelayHosts(
      link: OwnRelay.Link(url: "http://127.0.0.1:8080", key: validKey), paired: [], fetch: spy)
    #expect(loopback == .listed([]))
    #expect(fetchCount.withLock { $0 } == 1)
  }
}

/// The host's side of a discovery connection, as `src/remote-host/server.ts` runs it: the
/// handshake, the nonce for the commit, the code once the device reveals, then the hello; it adds
/// the device once its owner says add and the device has confirmed the code.
private final class DiscoveringHost: Sendable {
  enum Owner {
    case add, reject, otherAccount, vanish, prematureWelcome, prematureMalformedWelcome, prematureWelcomeAfterClosing
  }

  let key = NoiseKeyPair()
  let received = Mutex<[JSONValue]>([])
  let code = Mutex<String?>(nil)
  let transcript = Mutex<DiscoveryTranscript?>(nil)
  /// The account its welcome names.
  let account: String?

  init(account: String? = nil) { self.account = account }

  func serve(_ transport: MemoryTransport, owner: Owner) async throws {
    var handshake = try NoiseHandshake(
      pattern: .ik, role: .responder(accept: { _ in true }), staticKey: key, prologue: Discovery.prologue)
    _ = try handshake.readMessage(try await transport.receive())
    try transport.send(try handshake.writeMessage())
    let hash = try handshake.handshakeHash
    var channel = NoiseChannel(ciphers: try handshake.split())
    func next() async throws -> JSONValue {
      while true {
        if case .json(let value)? = try channel.open(try await transport.receive()) {
          received.withLock { $0.append(value) }
          return value
        }
      }
    }
    func send(_ value: JSONValue) throws {
      for frame in try channel.seal(.json(value)) { try transport.send(frame) }
    }
    let commit = try await next()
    let hostNonce = Data(repeating: 0x5e, count: 32)
    try send(["type": "pair-nonce", "nonce": .string(base64URL(hostNonce))])
    let reveal = try await next()
    let deviceNonce = try #require(Discovery.fromBase64URL(reveal["nonce"]?.stringValue ?? ""))
    #expect(Discovery.commit(deviceNonce) == commit["commit"]?.stringValue)
    code.withLock { $0 = Discovery.code(handshakeHash: hash, hostNonce: hostNonce, deviceNonce: deviceNonce) }
    transcript.withLock {
      $0 = DiscoveryTranscript(handshakeHash: hash, hostNonce: hostNonce, deviceNonce: deviceNonce)
    }
    let hello = try await next()
    #expect(hello["type"]?.stringValue == "hello")
    if owner == .vanish {
      transport.close()
      return
    }
    var welcome: JSONObject = [
      "type": "welcome", "protocol": 3, "host": ["name": "Mac Studio", "platform": "darwin", "version": "0.2.1"],
      "features": [], "terminal": false, "addresses": [["host": "192.168.1.20", "port": 47123]],
      "device": ["id": "0f6e1ad3b8e2c47d95a6b1f0c3d2e4a5", "name": "Amigoer's iPhone"],
    ]
    if let account { welcome["account"] = .string(account) }
    switch owner {
    case .prematureWelcome:
      // Sends a valid welcome immediately without waiting for pair-confirm.
      try send(.object(welcome))
      return
    case .prematureMalformedWelcome:
      try send(["type": "welcome"])
      return
    case .prematureWelcomeAfterClosing:
      try send(["type": "closing", "reason": "rejected"])
      try send(.object(welcome))
      return
    case .reject, .otherAccount:
      try send(["type": "closing", "reason": owner == .reject ? "rejected" : "other_account"])
      transport.close()
      return
    case .add:
      let confirm = try await next()
      #expect(confirm == ["type": "pair-confirm"])
      try send(.object(welcome))
    case .vanish:
      return
    }
  }
}

@Suite struct AccountPairingFlow {
  private static let listedId = Relay.hostId(publicKey: Data(repeating: 3, count: 32))

  private static func pairing(
    _ host: DiscoveringHost, owner: DiscoveringHost.Owner, store: KnownHostStore?, account: String? = nil,
    group: PairGroup? = nil, ends: (MemoryTransport, MemoryTransport) = MemoryTransport.pair()
  ) -> (AccountPairing, Task<Void, any Error>) {
    let (device, hostEnd) = ends
    let serving = Task { try await host.serve(hostEnd, owner: owner) }
    let listed = AccountHost(
      relayId: listedId, publicKey: host.key.publicKey,
      name: "Mac Studio", platform: "darwin", relays: ["https://relay.kettu.sh"])
    let key = NoiseKeyPair()
    let pairing = AccountPairing(
      host: listed, group: group, device: PairingDevice(name: "Amigoer's iPhone", model: "iPhone"),
      client: ClientInfo(version: "0.0.9", platform: "ios", account: account), deviceKey: { key }, store: store
    ) { (device, "https://relay.kettu.sh") }
    return (pairing, serving)
  }

  @Test func showsTheHostsCodeConfirmsItAndKeepsTheHostOnceAdded() async throws {
    let host = DiscoveringHost()
    let file = FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let (pairing, serving) = Self.pairing(host, owner: .add, store: KnownHostStore(file: file))
    var steps: [AccountPairing.Step] = []
    for await step in pairing.steps() {
      steps.append(step)
      if case .compare(_, false) = step { await pairing.match(true) }
    }
    try await serving.value
    let code = try #require(host.code.withLock { $0 })
    #expect(steps.first == .connecting)
    #expect(steps.contains(.compare(code: code, matched: false)))
    #expect(steps.contains(.compare(code: code, matched: true)))
    guard case .added(let known)? = steps.last else { return #expect(Bool(false)) }
    #expect(known.publicKey == host.key.publicKey)
    #expect(known.name == "Mac Studio")
    #expect(known.deviceName == "Amigoer's iPhone")
    #expect(known.relay?.urls == ["https://relay.kettu.sh"])
    #expect(KnownHostStore(file: file).hosts.map(\.publicKey) == [host.key.publicKey])
    let hello = try #require(host.received.withLock { $0 }.first { $0["type"]?.stringValue == "hello" })
    #expect(hello["device"] == ["name": "Amigoer's iPhone", "model": "iPhone"])
  }

  @Test func rejectsPrematureWelcomeBeforeCodeConfirmationAndSavesNothing() async throws {
    let host = DiscoveringHost()
    let file = FileManager.default.temporaryDirectory.appending(path: "kettu-premature-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let ends = MemoryTransport.pair()
    let (pairing, serving) = Self.pairing(
      host, owner: .prematureWelcome, store: KnownHostStore(file: file), ends: ends)
    var steps: [AccountPairing.Step] = []
    for await step in pairing.steps() {
      // Intentionally never call pairing.match(true).
      steps.append(step)
    }
    try await serving.value
    let code = try #require(host.code.withLock { $0 })
    #expect(steps == [.connecting, .compare(code: code, matched: false), .failed(.void)])
    #expect(KnownHostStore(file: file).hosts.isEmpty)
    #expect(!host.received.withLock { $0 }.contains(["type": "pair-confirm"]))
    #expect(ends.0.isClosed)
    // Late confirmation after premature-welcome failure stays a no-op and persists nothing.
    await pairing.match(true)
    #expect(KnownHostStore(file: file).hosts.isEmpty)
  }

  @Test func rejectsPrematureMalformedWelcomeAndClosingThenWelcomeBeforeCodeConfirmation() async throws {
    for owner in [DiscoveringHost.Owner.prematureMalformedWelcome, .prematureWelcomeAfterClosing] {
      let host = DiscoveringHost()
      let file = FileManager.default.temporaryDirectory.appending(path: "kettu-premature-\(UUID()).json")
      defer { try? FileManager.default.removeItem(at: file) }
      let (pairing, serving) = Self.pairing(host, owner: owner, store: KnownHostStore(file: file))
      var steps: [AccountPairing.Step] = []
      for await step in pairing.steps() { steps.append(step) }
      try await serving.value
      #expect(steps.last == .failed(.void))
      #expect(!steps.contains { if case .added = $0 { true } else { false } })
      #expect(KnownHostStore(file: file).hosts.isEmpty)
    }
  }

  @Test func endsWithTheOwnersNoAndKeepsNothing() async throws {
    let host = DiscoveringHost()
    let file = FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let (pairing, serving) = Self.pairing(host, owner: .reject, store: KnownHostStore(file: file))
    var last: AccountPairing.Step?
    for await step in pairing.steps() { last = step }
    try await serving.value
    #expect(last == .failed(.rejected))
    #expect(KnownHostStore(file: file).hosts.isEmpty)
  }

  @Test func namesTheAccountAndTheGroupAndKeepsTheHostsAccount() async throws {
    let host = DiscoveringHost(account: "acct-1")
    let other = Relay.hostId(publicKey: Data(repeating: 4, count: 32))
    let group = try #require(PairGroup(hosts: [Self.listedId, other]))
    let (pairing, serving) = Self.pairing(host, owner: .add, store: nil, account: "acct-1", group: group)
    var last: AccountPairing.Step?
    for await step in pairing.steps() {
      last = step
      if case .compare(_, false) = step { await pairing.match(true) }
    }
    try await serving.value
    guard case .added(let known)? = last else { return #expect(Bool(false)) }
    #expect(known.account == "acct-1")
    let received = host.received.withLock { $0 }
    #expect(received.first { $0["type"]?.stringValue == "hello" }?["account"] == "acct-1")
    #expect(received.first { $0["type"]?.stringValue == "pair-commit" }?["group"] == group.json)
    #expect(await pairing.transcript == host.transcript.withLock { $0 })
  }

  @Test func saysAHostOfAnotherAccountTurnedItAway() async throws {
    let host = DiscoveringHost()
    let file = FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let (pairing, serving) = Self.pairing(
      host, owner: .otherAccount, store: KnownHostStore(file: file), account: "acct-2")
    var last: AccountPairing.Step?
    for await step in pairing.steps() { last = step }
    try await serving.value
    #expect(last == .failed(.otherAccount))
    #expect(KnownHostStore(file: file).hosts.isEmpty)
  }

  @Test func saysCodesThatDifferEndIt() async throws {
    let host = DiscoveringHost()
    let (pairing, serving) = Self.pairing(host, owner: .add, store: nil)
    var last: AccountPairing.Step?
    for await step in pairing.steps() {
      last = step
      if case .compare = step { await pairing.match(false) }
    }
    serving.cancel()
    #expect(last == .failed(.void))
    #expect(!host.received.withLock { $0 }.contains(["type": "pair-confirm"]))
  }

  @Test func closesTheConnectionOnceItsStepsAreNoLongerRead() async throws {
    let ends = MemoryTransport.pair()
    let (pairing, serving) = Self.pairing(DiscoveringHost(), owner: .add, store: nil, ends: ends)
    defer { serving.cancel() }
    let (compared, comparing) = AsyncStream.makeStream(of: Void.self)
    let reading = Task {
      for await step in pairing.steps() {
        if case .compare = step { comparing.yield() }
      }
    }
    var shown = compared.makeAsyncIterator()
    await shown.next()
    #expect(!ends.0.isClosed)

    reading.cancel()

    let deadline = ContinuousClock.now + .seconds(5)
    while !ends.0.isClosed, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(ends.0.isClosed)
  }

  @Test func saysVoidWhenTheHostLeavesWithoutAReason() async throws {
    let host = DiscoveringHost()
    let (pairing, serving) = Self.pairing(host, owner: .vanish, store: nil)
    var last: AccountPairing.Step?
    for await step in pairing.steps() { last = step }
    try await serving.value
    #expect(last == .failed(.void))
  }

  @Test func wordsTheHostsClosingReasons() {
    #expect(AccountPairing.failure("busy") == .busy)
    #expect(AccountPairing.failure("cooling_down") == .coolingDown)
    #expect(AccountPairing.failure("rejected") == .rejected)
    #expect(AccountPairing.failure("remote_off") == .hostOffline)
    #expect(AccountPairing.failure("invalid") == .void)
  }

  @Test func dialsDiscoveredPinnedRegionalNodeWithItsSPKIPin() async throws {
    let shOrigin = "https://203.0.113.7:7443"
    let shPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let hostKey = NoiseKeyPair()
    let relayId = Relay.hostId(publicKey: hostKey.publicKey)
    let opened = Mutex<[(url: String, pin: String?)]>([])
    let access = RemoteChannel.RelayAccess(
      main: "https://relay.kettu.sh",
      token: { _ in "kr1.tok" },
      open: { url, pin in
        opened.withLock { $0.append((url.absoluteString, pin)) }
        throw URLError(.cannotConnectToHost)
      })
    let accountHost = AccountHost(
      relayId: relayId,
      publicKey: hostKey.publicKey,
      name: "CN Studio",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    let deviceKey = NoiseKeyPair()
    let pairing = AccountPairing(
      host: accountHost,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.0.0", platform: "ios"),
      deviceKey: { deviceKey },
      store: nil,
      relay: access,
      timeout: .milliseconds(300))

    var last: AccountPairing.Step?
    for await step in pairing.steps() { last = step }
    #expect(last == .failed(.unreachable))
    let dial = try #require(opened.withLock { $0.first })
    #expect(dial.url == "wss://203.0.113.7:7443/v1/hosts/\(relayId)/connect")
    #expect(dial.pin == shPin)
  }

  @Test func refreshesTokenOnceOn4401AndUsesAccessMainForFallbackRelay() async throws {
    let customMain = "https://relay.kettu.custom"
    let shOrigin = "https://203.0.113.7:7443"
    let shPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let host = DiscoveringHost()
    let relayId = Relay.hostId(publicKey: host.key.publicKey)

    let tokens = Mutex<[String]>(["stale-4401", "fresh-ok"])
    let askedRefused = Mutex<[String?]>([])
    let served = Mutex<Task<Void, any Error>?>(nil)

    final class OneShotPairingSocket: RelaySocket {
      let accept: Bool
      let onJoin: @Sendable () -> MemoryTransport
      private let state = Mutex<
        (
          inbox: [RelaySocketMessage], waiting: CheckedContinuation<RelaySocketMessage, any Error>?, closed: Int??,
          peer: MemoryTransport?
        )
      >(([], nil, nil, nil))

      init(accept: Bool, onJoin: @escaping @Sendable () -> MemoryTransport) {
        self.accept = accept
        self.onJoin = onJoin
      }

      func open() async throws {}
      func drained(below limit: Int) async {}

      func send(_ message: RelaySocketMessage) {
        switch message {
        case .data(let data):
          try? state.withLock { $0.peer }?.send(data)
        case .text(let text):
          guard text.contains("\"connect\"") else { return }
          if !accept {
            end(4401)
            return
          }
          let peer = onJoin()
          state.withLock { $0.peer = peer }
          deliver(.text(#"{"type":"joined"}"#))
          Task {
            while let data = try? await peer.receive() {
              deliver(.data(data))
            }
            end(1000)
          }
        }
      }

      func receive() async throws -> RelaySocketMessage {
        try await withCheckedThrowingContinuation { cont in
          let ready: Result<RelaySocketMessage, any Error>? = state.withLock { s in
            if !s.inbox.isEmpty { return .success(s.inbox.removeFirst()) }
            if let closed = s.closed { return .failure(RelaySocketClosed(code: closed)) }
            s.waiting = cont
            return nil
          }
          if let ready { cont.resume(with: ready) }
        }
      }

      func close() { end(nil) }

      private func deliver(_ msg: RelaySocketMessage) {
        let waiting = state.withLock { s -> CheckedContinuation<RelaySocketMessage, any Error>? in
          guard s.closed == nil else { return nil }
          if let w = s.waiting { s.waiting = nil; return w }
          s.inbox.append(msg)
          return nil
        }
        waiting?.resume(returning: msg)
      }

      private func end(_ code: Int?) {
        let (waiting, peer) = state.withLock { s in
          if s.closed == nil { s.closed = .some(code) }
          defer { s.waiting = nil; s.peer = nil }
          return (s.waiting, s.peer)
        }
        peer?.close()
        waiting?.resume(throwing: RelaySocketClosed(code: code))
      }
    }

    let attemptCount = Mutex(0)
    let access = RemoteChannel.RelayAccess(
      main: customMain,
      token: { refused in
        askedRefused.withLock { $0.append(refused) }
        return tokens.withLock { list in
          if refused != nil && list.count > 1 { list.removeFirst() }
          return list.first
        }
      },
      open: { _, _ in
        let n = attemptCount.withLock {
          $0 += 1; return $0
        }
        return OneShotPairingSocket(accept: n >= 2) {
          let (deviceEnd, hostEnd) = MemoryTransport.pair()
          served.withLock { $0 = Task { try await host.serve(hostEnd, owner: .add) } }
          return deviceEnd
        }
      })

    let accountHost = AccountHost(
      relayId: relayId,
      publicKey: host.key.publicKey,
      name: "CN Studio",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    let deviceKey = NoiseKeyPair()
    let pairing = AccountPairing(
      host: accountHost,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.0.0", platform: "ios"),
      deviceKey: { deviceKey },
      store: nil,
      relay: access,
      timeout: .seconds(3))

    var addedHost: KnownHost?
    for await step in pairing.steps() {
      if case .compare(_, false) = step { await pairing.match(true) }
      if case .added(let known) = step { addedHost = known }
    }
    try await served.withLock { $0 }?.value
    #expect(askedRefused.withLock { $0 } == [nil, "stale-4401"])
    // Because welcome.relay == nil and the only endpoint was pinned, fallback must use access.main (not Relay.main).
    #expect(addedHost?.relay?.urls == [customMain])
  }

  @Test func dialsOwnRelayWithoutAccountOrOfficialAllowedAndKeepsOwnFallbackWithPin() async throws {
    let ownOrigin = "https://203.0.113.9:7443"
    let ownPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let host = DiscoveringHost()
    let relayId = Relay.hostId(publicKey: host.key.publicKey)

    final class OwnRelayPairingSocket: RelaySocket {
      let onConnectText: @Sendable (String) -> Void
      let onJoin: @Sendable () -> MemoryTransport
      private let state = Mutex<
        (
          inbox: [RelaySocketMessage], waiting: CheckedContinuation<RelaySocketMessage, any Error>?, closed: Int??,
          peer: MemoryTransport?
        )
      >(([], nil, nil, nil))

      init(onConnectText: @escaping @Sendable (String) -> Void, onJoin: @escaping @Sendable () -> MemoryTransport) {
        self.onConnectText = onConnectText
        self.onJoin = onJoin
      }

      func open() async throws {}
      func drained(below limit: Int) async {}

      func send(_ message: RelaySocketMessage) {
        switch message {
        case .data(let data):
          try? state.withLock { $0.peer }?.send(data)
        case .text(let text):
          onConnectText(text)
          guard text.contains("\"connect\"") else { return }
          let peer = onJoin()
          state.withLock { $0.peer = peer }
          deliver(.text(#"{"type":"joined"}"#))
          Task {
            while let data = try? await peer.receive() {
              deliver(.data(data))
            }
            end(1000)
          }
        }
      }

      func receive() async throws -> RelaySocketMessage {
        try await withCheckedThrowingContinuation { cont in
          let ready: Result<RelaySocketMessage, any Error>? = state.withLock { s in
            if !s.inbox.isEmpty { return .success(s.inbox.removeFirst()) }
            if let closed = s.closed { return .failure(RelaySocketClosed(code: closed)) }
            s.waiting = cont
            return nil
          }
          if let ready { cont.resume(with: ready) }
        }
      }

      func close() { end(nil) }

      private func deliver(_ msg: RelaySocketMessage) {
        let waiting = state.withLock { s -> CheckedContinuation<RelaySocketMessage, any Error>? in
          guard s.closed == nil else { return nil }
          if let w = s.waiting { s.waiting = nil; return w }
          s.inbox.append(msg)
          return nil
        }
        waiting?.resume(returning: msg)
      }

      private func end(_ code: Int?) {
        let (waiting, peer) = state.withLock { s in
          if s.closed == nil { s.closed = .some(code) }
          defer { s.waiting = nil; s.peer = nil }
          return (s.waiting, s.peer)
        }
        peer?.close()
        waiting?.resume(throwing: RelaySocketClosed(code: code))
      }
    }

    let tokenCalls = Mutex(0)
    let opened = Mutex<[(url: String, pin: String?)]>([])
    let connectFrames = Mutex<[String]>([])
    let served = Mutex<Task<Void, any Error>?>(nil)

    let access = RemoteChannel.RelayAccess(
      main: "https://relay.kettu.sh",
      token: { _ in
        tokenCalls.withLock { $0 += 1 }
        return nil
      },
      allowed: { false },
      open: { url, pin in
        opened.withLock { $0.append((url.absoluteString, pin)) }
        return OwnRelayPairingSocket(
          onConnectText: { text in connectFrames.withLock { $0.append(text) } },
          onJoin: {
            let (deviceEnd, hostEnd) = MemoryTransport.pair()
            served.withLock { $0 = Task { try await host.serve(hostEnd, owner: .add) } }
            return deviceEnd
          })
      })

    let ownHost = AccountHost(
      relayId: relayId,
      publicKey: host.key.publicKey,
      name: "Home Server",
      platform: "linux",
      relays: [ownOrigin],
      relayEndpoints: [RelayEndpoint(origin: ownOrigin, pin: ownPin, sendsToken: false)])
    #expect(ownHost.isOwnRelayOnly)
    #expect(ownHost.ownRelayOrigin == ownOrigin)

    let deviceKey = NoiseKeyPair()
    let pairing = AccountPairing(
      host: ownHost,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.0.0", platform: "ios", account: nil),
      deviceKey: { deviceKey },
      store: nil,
      relay: access,
      timeout: .seconds(3))

    var addedHost: KnownHost?
    for await step in pairing.steps() {
      if case .compare(_, false) = step { await pairing.match(true) }
      if case .added(let known) = step { addedHost = known }
    }
    try await served.withLock { $0 }?.value

    // 自建中继免账号拨号绝不能索取官方令牌，且 connect 帧不含 token。
    #expect(tokenCalls.withLock { $0 } == 0)
    let dial = try #require(opened.withLock { $0.first })
    #expect(dial.url == "wss://203.0.113.9:7443/v1/hosts/\(relayId)/connect")
    #expect(dial.pin == ownPin)
    let firstFrame = try #require(connectFrames.withLock { $0.first })
    #expect(!firstFrame.contains("\"token\""))

    // welcome 未返回 relay 时，兜底 HostRelay 必须保留 own + pin 且 urls 为空（绝不混入官方 mainRelay）。
    let known = try #require(addedHost)
    #expect(
      known.relay == HostRelay(id: relayId, urls: [], pin: nil, own: OwnRelayEndpoint(url: ownOrigin, pin: ownPin)))
    #expect(known.lastRelay == ownOrigin)
    let hello = try #require(host.received.withLock { $0 }.first { $0["type"]?.stringValue == "hello" })
    #expect(hello["account"] == nil)
  }

  @Test func ownRelayRefusalCodesNeverMapToSignedOutOrWrongAccount() async {
    final class ClosingSocket: RelaySocket {
      let code: Int
      init(code: Int) { self.code = code }
      func open() async throws {}
      func send(_ message: RelaySocketMessage) {}
      func receive() async throws -> RelaySocketMessage { throw RelaySocketClosed(code: code) }
      func drained(below limit: Int) async {}
      func close() {}
    }

    let hostKey = NoiseKeyPair()
    let relayId = Relay.hostId(publicKey: hostKey.publicKey)
    let ownHost = AccountHost(
      relayId: relayId,
      publicKey: hostKey.publicKey,
      name: "Lab Mac",
      platform: "darwin",
      relays: ["https://relay.example.com"],
      relayEndpoints: [RelayEndpoint(origin: "https://relay.example.com", pin: nil, sendsToken: false)])

    let expectations: [(Int, AccountPairingFailure)] = [
      (4401, .unreachable),
      (4403, .unreachable),
      (4429, .unreachable),
      (4404, .hostOffline),
    ]
    for (closeCode, expected) in expectations {
      let tokenCalls = Mutex(0)
      let access = RemoteChannel.RelayAccess(
        main: "https://relay.kettu.sh",
        token: { _ in
          tokenCalls.withLock { $0 += 1 }
          return nil
        },
        allowed: { false },
        open: { _, _ in ClosingSocket(code: closeCode) })
      let deviceKey = NoiseKeyPair()
      let pairing = AccountPairing(
        host: ownHost,
        device: PairingDevice(name: "iPhone", model: "iPhone"),
        client: ClientInfo(version: "1.0.0", platform: "ios"),
        deviceKey: { deviceKey },
        store: nil,
        relay: access,
        timeout: .seconds(2))
      var last: AccountPairing.Step?
      for await step in pairing.steps() { last = step }
      #expect(last == .failed(expected))
      #expect(tokenCalls.withLock { $0 } == 0)
    }
  }
}

@Suite struct OwnRelayDiscoveryStoreTests {
  @Test func savesReadsSummarizesAndClearsInSecretStore() throws {
    let secrets = MemorySecrets()
    let store = OwnRelayDiscoveryStore(store: secrets)
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let link = OwnRelay.Link(url: "https://203.0.113.9:7443", key: "krk_secret_token_abcd", pin: pin)

    #expect(try store.read() == nil)
    #expect(try store.summary() == nil)

    let saved = try store.save(link)
    #expect(
      saved
        == OwnRelayDiscoverySummary(
          url: "https://203.0.113.9:7443", pin: pin, keyEnd: "abcd", maskedKey: "krk_••••abcd"))
    #expect(saved.isPinned)
    #expect(saved.name == "203.0.113.9:7443")
    #expect(try store.read() == link)
    #expect(try store.summary() == saved)

    // 覆盖为无 krk_ 前缀且无 pin 的域名中继。
    let updated = OwnRelay.Link(url: "https://relay.example.com", key: "custom_access_key_9999", pin: nil)
    let updatedSummary = try store.save(updated)
    #expect(updatedSummary.maskedKey == "••••9999")
    #expect(!updatedSummary.isPinned)
    #expect(try store.read() == updated)

    try store.clear()
    #expect(try store.read() == nil)
    #expect(try store.summary() == nil)
  }

  @Test func rejectsInvalidOwnRelayLinksBeforeWriting() throws {
    let secrets = MemorySecrets()
    let store = OwnRelayDiscoveryStore(store: secrets)
    let validKey = "krk_valid_access_key_1234"
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"

    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidAddress(.kettu)) {
      try store.save(OwnRelay.Link(url: "https://relay.kettu.sh", key: validKey))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidAddress(.http)) {
      try store.save(OwnRelay.Link(url: "http://relay.example.com", key: validKey))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidAddress(.address)) {
      try store.save(OwnRelay.Link(url: "https://relay.example.com/path", key: validKey))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidKey) {
      try store.save(OwnRelay.Link(url: "https://relay.example.com", key: nil))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidKey) {
      try store.save(OwnRelay.Link(url: "https://relay.example.com", key: "short"))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidKey) {
      try store.save(OwnRelay.Link(url: "https://relay.example.com", key: "example_key\n_newline"))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidPin) {
      try store.save(OwnRelay.Link(url: "http://127.0.0.1:8080", key: validKey, pin: pin))
    }
    #expect(throws: OwnRelayDiscoveryStore.SaveError.invalidPin) {
      try store.save(OwnRelay.Link(url: "https://relay.example.com", key: validKey, pin: "not-a-pin"))
    }
    #expect(secrets.secrets.withLock { $0.isEmpty })

    // A relay link with an embedded newline parses cleanly and can be saved without error.
    let parsed = try #require(
      OwnRelay.parse("https://server.relay-example.ts.net:8443#key=example_key\n_newline"))
    let saved = try store.save(parsed)
    #expect(saved.url == "https://server.relay-example.ts.net:8443")
    #expect(try store.read()?.key == "example_key_newline")
  }
}

private final class AskedChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

/// The Overview's session facts, the GitHub star and the artifact runtime as the agent host
/// answers and validates them (`src/shared/agent-host.ts`, `src/remote-host/server.ts`).
@Suite struct PagesRequests {
  @Test func readsASessionsOutputs() async throws {
    let channel = AskedChannel([
      "sessions.outputs": [
        "artifacts": [["id": "a-1", "title": "Midnight test plan"]],
        "references": ["https://github.com/acme/app/pull/214"], "reply": "Streaks now reset at **midnight**.",
        "turnMs": 4200, "turnStartedAt": nil,
        "plan": [
          ["content": "Reproduce", "priority": "high", "status": "completed"],
          ["content": "Fix", "priority": "medium", "status": "in_progress"],
        ],
      ]
    ])
    let outputs = try await HostClient(channel: channel).sessionOutputs("s-1")
    #expect(channel.requests.first?.method == "sessions.outputs")
    #expect(channel.requests.first?.params == ["sessionId": "s-1"])
    #expect(outputs.artifacts.map(\.title) == ["Midnight test plan"])
    #expect(outputs.plan?.map(\.status) == [.completed, .inProgress])
    #expect(outputs.turnMs == 4200)
    #expect(outputs.turnStartedAt == nil)
  }

  @Test func readsOutputsOfAnOlderHostWithoutAPlan() throws {
    let outputs = try JSONValue.object(["artifacts": [], "references": [], "reply": nil, "turnMs": nil])
      .decode(as: SessionOutputs.self)
    #expect(outputs.plan == nil)
    #expect(outputs.reply == nil)
  }

  @Test func starsThroughTheHostsGitHubCLI() async throws {
    let channel = AskedChannel([
      "star.state": ["gh": nil, "starred": false, "card": true, "line": true], "star.add": true,
    ])
    let client = HostClient(channel: channel)
    let state = try await client.starState()
    #expect(state == GitHubStarState(gh: nil, starred: false))
    #expect(try await client.star())
    #expect(channel.requests.map(\.method) == ["star.state", "star.add"])
    #expect(channel.requests.allSatisfy { $0.params == .null })
    #expect(
      GitHubStarState(event: [
        "type": "star.changed", "state": ["gh": true, "starred": true, "card": false, "line": false],
      ])
        == GitHubStarState(gh: true, starred: true))
    #expect(GitHubStarState(event: ["type": "session.summary"]) == nil)
  }

  @Test func relaysAPagesMessageThroughItsFrame() async throws {
    let channel = AskedChannel([
      "artifacts.openFrame": ["path": "/_kettu/frames/abc123/"],
      "artifacts.frameRuntime": ["v": 1, "id": "k1", "ok": true, "value": ["db", "files"]],
    ])
    let client = HostClient(channel: channel)
    let path = try await client.openFrame("art_01")
    let message: JSONValue = ["v": 1, "id": "k1", "kind": "use", "cap": "files"]
    _ = try await client.frameRuntime(path: path, message: message)
    _ = try await client.frameRuntime(path: path, message: message, stream: "1:k2")
    try await client.answerConsent("r-1", allow: true)
    try await client.closeFrame(path)
    #expect(
      channel.requests.map(\.method) == [
        "artifacts.openFrame", "artifacts.frameRuntime", "artifacts.frameRuntime", "artifacts.consent",
        "artifacts.closeFrame",
      ])
    #expect(channel.requests[0].params == ["id": "art_01"])
    #expect(channel.requests[1].params == ["path": "/_kettu/frames/abc123/", "message": message])
    #expect(channel.requests[2].params == ["path": "/_kettu/frames/abc123/", "message": message, "stream": "1:k2"])
    #expect(channel.requests[3].params == ["requestId": "r-1", "allow": true])
    #expect(channel.requests[4].params == ["path": "/_kettu/frames/abc123/"])
  }

  @Test func answersThePageWithItsOwnHeader() {
    let message: JSONValue = ["v": 1, "id": "k7", "kind": "use", "cap": "files"]
    #expect(ArtifactRuntime.unavailable(message) == ["v": 1, "id": "k7", "ok": true, "value": nil])
    #expect(
      ArtifactRuntime.stamped(["v": 9, "id": "other", "ok": true, "value": 3], for: message)
        == ["v": 1, "id": "k7", "ok": true, "value": 3])
    #expect(ArtifactRuntime.error(message, code: "failed", "No")["error"]?["code"] == "failed")
    #expect(ArtifactRuntime.isLast(["v": 1, "id": "k", "done": true]))
    #expect(!ArtifactRuntime.isLast(["v": 1, "id": "k", "event": ["text": "a"]]))
    #expect(ArtifactRuntime.isLast(["v": 1, "id": "k", "ok": false, "error": ["code": "failed", "message": "x"]]))
  }

  @Test func readsTheConsentTheHostAsks() {
    let ask = ArtifactConsentAsk(event: [
      "type": "artifacts.consentAsked",
      "ask": [
        "requestId": "r-1", "artifactId": "art_01", "title": "Streak explorer", "project": "/Users/me/habit-tracker",
        "capability": "files", "agent": nil,
      ],
    ])
    #expect(ask?.title == "Streak explorer")
    #expect(ask?.capability == "files")
    #expect(ask?.agent == nil)
  }

  @Test func letsDevicesOfTheAccountFindTheHostAndHoldsDirectConnections() throws {
    let patch = HostSettingsPatch().discoverable(false).directEnabled(true)
    #expect(patch.json["remote"]?["discoverable"] == false)
    #expect(patch.json["remote"]?["direct"]?["enabled"] == true)
  }
}
