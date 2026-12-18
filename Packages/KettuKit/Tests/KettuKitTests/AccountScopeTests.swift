import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// How often a test's channel dialed the host.
private final class Dials: Sendable {
  let count = Mutex(0)
  var value: Int { count.withLock { $0 } }
}

/// The account this device is signed in to, as a test changes it.
private final class SignedIn: Sendable {
  let value: Mutex<String?>
  init(_ account: String?) { value = Mutex(account) }
  func set(_ account: String?) { value.withLock { $0 = account } }
  var now: String? { value.withLock { $0 } }
  var read: @Sendable () -> String? { { [self] in self.now } }
}

extension Setup {
  fileprivate func channel(account: SignedIn, known: KnownHost? = nil, dials: Dials? = nil) -> RemoteChannel {
    let (host, device) = (host, device)
    return RemoteChannel(
      host: known ?? self.known, client: ClientInfo(version: "1.2.3", platform: "ios"), deviceKey: { device },
      store: store, account: account.read, timing: fastTiming,
      connect: { address in
        guard address.host == "127.0.0.1" else { throw TransportError.closed }
        dials?.count.withLock { $0 += 1 }
        return await host.connect()
      })
  }
}

/// The account in the hello and the welcome, and a host of another account, as
/// `src/shared/remote/protocol.ts` and `src/remote-host/server.ts` handle them.
@Suite struct AccountInHelloAndWelcome {
  @Test func namesTheSignedInAccountInTheHelloAndNoneWhileSignedOut() {
    let signedIn = helloMessage(ClientInfo(version: "1.0.0", platform: "ios", account: "acct_7f3a"))
    #expect(signedIn["account"] == "acct_7f3a")
    #expect(helloMessage(ClientInfo(version: "1.0.0", platform: "ios"))["account"] == nil)
    // An account the hosts would refuse voids the hello, so it is left out.
    for refused in ["", String(repeating: "a", count: 129), "acct\u{0}7", "acct\n7"] {
      #expect(helloMessage(ClientInfo(version: "1.0.0", platform: "ios", account: refused))["account"] == nil)
    }
    #expect(isAccountId(String(repeating: "a", count: 128)))
  }

  @Test func readsTheHostsAccountFromItsWelcome() {
    var welcome: JSONObject = [
      "type": "welcome", "protocol": 4, "host": ["name": "Studio", "platform": "darwin", "version": "0.3.0"],
    ]
    #expect(Welcome(json: .object(welcome))?.account == nil)
    welcome["account"] = "acct_7f3a"
    #expect(Welcome(json: .object(welcome))?.account == "acct_7f3a")
    for refused: JSONValue in ["", 7, .null, .string(String(repeating: "a", count: 129))] {
      welcome["account"] = refused
      #expect(Welcome(json: .object(welcome))?.account == nil)
    }
  }

  @Test func foldsOnlyTheHostsOfAnotherAccountThanTheOneSignedInNow() {
    var host = KnownHost(name: "Studio", publicKey: Data(repeating: 1, count: 32), addresses: [])
    #expect(!host.belongsElsewhere(signedIn: "a"))
    #expect(!host.belongsElsewhere(signedIn: nil))
    host.account = "a"
    #expect(!host.belongsElsewhere(signedIn: "a"))
    #expect(host.belongsElsewhere(signedIn: "b"))
    // Signed in to none, the device lists every host: a host takes it on its own network.
    #expect(!host.belongsElsewhere(signedIn: nil))
    // A host that closed the device as another account's stays folded for that account alone.
    host.account = nil
    host.refusedAccount = "b"
    #expect(host.belongsElsewhere(signedIn: "b"))
    #expect(!host.belongsElsewhere(signedIn: "a"))
  }

  @Test func keepsTheAccountAndTheRefusalAcrossLaunches() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var host = KnownHost(name: "Studio", publicKey: Data(repeating: 1, count: 32), addresses: [])
    host.account = "a"
    host.refusedAccount = "b"
    try KnownHostStore(file: file).save(host)
    let read = try #require(KnownHostStore(file: file).hosts.first)
    #expect(read.account == "a")
    #expect(read.refusedAccount == "b")
  }

  @Test func keepsTheAccountTheHostsWelcomeNames() async throws {
    let setup = await Setup()
    await setup.host.signIn("acct-a")
    let channel = setup.channel(account: SignedIn("acct-a"))
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(await setup.host.hellos.first?["account"] == "acct-a")
    #expect(recorder.hosts.last?.account == "acct-a")
    #expect(KnownHostStore(file: setup.storeFile).hosts.first?.account == "acct-a")
    await channel.stop()
  }

  @Test func marksAHostThatClosesItAsAnotherAccountsAndDialsAgainOnlyOnceTheAccountChanges() async throws {
    let setup = await Setup()
    await setup.host.signIn("acct-a")
    let account = SignedIn("acct-b")
    let channel = setup.channel(account: account)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.closings == [.otherAccount] }
    try await recorder.until { $0.states.last == .unreachable }
    #expect(KnownHostStore(file: setup.storeFile).hosts.first?.refusedAccount == "acct-b")
    #expect(recorder.hosts.last?.refusedAccount == "acct-b")
    // Coming back to the front does not dial a host of another account.
    await channel.setForeground(false)
    await channel.setForeground(true)
    try await Task.sleep(for: .milliseconds(150))
    #expect(await setup.host.connections == 1)

    account.set("acct-a")
    await channel.accountChanged()
    try await recorder.until { $0.states.last == .connected }
    let kept = try #require(KnownHostStore(file: setup.storeFile).hosts.first)
    #expect(kept.refusedAccount == nil)
    #expect(kept.account == "acct-a")
    await channel.stop()
  }

  @Test func triesAHostThatOnlyTurnedThisAccountAwayAgainAtStart() async throws {
    let setup = await Setup()
    await setup.host.signIn("acct-a")
    var known = setup.known
    known.account = "acct-a"
    known.refusedAccount = "acct-a"
    #expect(known.belongsElsewhere(signedIn: "acct-a") && known.onlyRefused(signedIn: "acct-a"))
    let dials = Dials()
    let channel = setup.channel(account: SignedIn("acct-a"), known: known, dials: dials)
    let recorder = Recorder(channel.messages())
    // It signed back in to this account since, so it comes back by itself.
    try await recorder.until { $0.states.last == .connected }
    #expect(dials.value == 1)
    #expect(recorder.hosts.last?.refusedAccount == nil)
    await channel.stop()
    // One whose welcome named another account waits for the account to change.
    known.account = "acct-c"
    #expect(!known.onlyRefused(signedIn: "acct-a"))
  }

  @Test func leavesAHostOfAnotherAccountAloneAndEndsItsConnectionOnSwitching() async throws {
    let setup = await Setup()
    await setup.host.signIn("acct-a")
    var known = setup.known
    known.account = "acct-a"
    let account = SignedIn("acct-b")
    let dials = Dials()
    let channel = setup.channel(account: account, known: known, dials: dials)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }
    try await Task.sleep(for: .milliseconds(150))
    #expect(dials.value == 0)

    account.set("acct-a")
    await channel.accountChanged()
    try await recorder.until { $0.states.last == .connected }
    #expect(dials.value == 1)

    // Signed in to another account, the connection ends and the host waits.
    account.set("acct-c")
    await channel.accountChanged()
    try await recorder.until { $0.states.last == .unreachable }
    try await Task.sleep(for: .milliseconds(150))
    #expect(dials.value == 1)
    // Signed out, the host takes the device again.
    account.set(nil)
    await channel.accountChanged()
    try await recorder.until { $0.states.last == .connected }
    #expect(await setup.host.hellos.last?["account"] == nil)
    await channel.stop()
  }
}

/// Every computer of the account once, with its state, as each client lists them.
@Suite struct AccountComputerList {
  private static let now = Date(timeIntervalSince1970: 1_800_000_000)

  private static func listed(
    _ name: String, key: UInt8, platform: String = "darwin", clientId: String? = nil
  ) -> AccountHost {
    AccountHost(
      relayId: Relay.hostId(publicKey: Data(repeating: key, count: 32)), publicKey: Data(repeating: key, count: 32),
      name: name, platform: platform, relays: ["https://relay.kettu.sh"], clientId: clientId)
  }

  private static func client(
    _ name: String, id: String? = nil, kind: AccountClient.Kind = .desktop, ago: TimeInterval?
  ) -> AccountClient {
    AccountClient(
      id: id ?? "c-\(name)", kind: kind, name: name, os: "macOS 27.1", version: "0.3.0",
      lastUsedAt: ago.map { now - $0 }, current: false)
  }

  @Test func givesEachComputerItsStateAndNextStep() {
    let studio = Self.listed("Mac Studio", key: 1)
    let mini = Self.listed("Mac mini", key: 2)
    let known = [KnownHost(name: "Mac mini", publicKey: mini.publicKey, addresses: [])]
    let laptop = KnownHost(name: "MacBook Air", publicKey: Data(repeating: 9, count: 32), addresses: [])
    let clients = [
      Self.client("Mac Studio", ago: 10), Self.client("Build box", kind: .daemon, ago: 60),
      Self.client("Old PC", ago: 3 * 86_400), Self.client("Never", ago: nil), Self.client("MacBook Air", ago: 10),
      Self.client("mac mini", ago: 10),
      AccountClient(
        id: "me", kind: .ios, name: "iPhone", os: "iOS 26", version: nil, lastUsedAt: Self.now, current: true),
      AccountClient(id: "web", kind: .web, name: "Chrome", os: "", version: nil, lastUsedAt: Self.now, current: false),
    ]
    var server = KnownHost(name: "Server", publicKey: Data(repeating: 8, count: 32), addresses: [])
    server.account = "acct-a"
    var elsewhere = KnownHost(name: "Lab", publicKey: Data(repeating: 7, count: 32), addresses: [])
    elsewhere.account = "acct-b"
    let rows = AccountComputer.merge(
      listed: [studio, mini], clients: clients, known: known + [laptop, server, elsewhere], account: "acct-a",
      now: Self.now)
    #expect(rows.map(\.name) == ["Mac Studio", "Mac mini", "MacBook Air", "Server", "Build box", "Old PC", "Never"])
    #expect(rows[0].state == .connect(studio))
    #expect(rows[0].client?.id == "c-Mac Studio")
    #expect(rows[1].state == .added(hostId: known[0].id))
    // The account's client of a listed computer is matched by name, in any case, and listed once.
    #expect(rows[1].client?.id == "c-mac mini")
    #expect(rows[2].state == .added(hostId: laptop.id))
    // A known host of this account is added though neither the relay nor the account lists it.
    #expect(rows[3].state == .added(hostId: server.id))
    #expect(rows[4].state == .remoteOff)
    #expect(rows[5].state == .offline(lastSeen: Self.now - 3 * 86_400))
    #expect(rows[6].state == .offline(lastSeen: nil))
  }

  @Test func tellsNoComputerRemoteAccessIsOffWhenTheRelayWasNotAsked() {
    let rows = AccountComputer.merge(
      listed: nil, clients: [Self.client("Mac Studio", ago: 10)], known: [], now: Self.now)
    #expect(rows.map(\.state) == [.offline(lastSeen: Self.now - 10)])
  }

  @Test func deduplicatesRenamedUnpairedComputerByClientId() {
    let renamed = Self.listed("company-windows", key: 1, platform: "win32", clientId: "fam-1")
    let rows = AccountComputer.merge(
      listed: [renamed], clients: [Self.client("DESKTOP-0N667TT", id: "fam-1", ago: 10)], known: [], now: Self.now)
    #expect(rows.count == 1)
    #expect(rows[0].name == "company-windows")
    #expect(rows[0].state == .connect(renamed))
    #expect(rows[0].client?.id == "fam-1")
  }

  @Test func keepsDistinctComputerWithOldHostnameWhenRenamedHostMatchesByClientId() {
    let renamed = Self.listed("company-windows", key: 1, platform: "win32", clientId: "fam-1")
    let clients = [
      Self.client("DESKTOP-0N667TT", id: "fam-1", ago: 10),
      Self.client("DESKTOP-0N667TT", id: "fam-2", ago: 10),
    ]
    let rows = AccountComputer.merge(listed: [renamed], clients: clients, known: [], now: Self.now)
    #expect(rows.map(\.name) == ["company-windows", "DESKTOP-0N667TT"])
    #expect(rows[0].state == .connect(renamed))
    #expect(rows[0].client?.id == "fam-1")
    #expect(rows[1].state == .remoteOff)
    #expect(rows[1].client?.id == "fam-2")
  }

  @Test func matchesClientIdBeforeNameFallbackToPreventStealing() {
    let legacy = Self.listed("DESKTOP-0N667TT", key: 1, platform: "win32")
    let renamed = Self.listed("company-windows", key: 2, platform: "win32", clientId: "fam-1")
    let rows = AccountComputer.merge(
      listed: [legacy, renamed], clients: [Self.client("DESKTOP-0N667TT", id: "fam-1", ago: 10)], known: [],
      now: Self.now)
    #expect(rows.map(\.name) == ["DESKTOP-0N667TT", "company-windows"])
    #expect(rows[0].client == nil)
    #expect(rows[1].client?.id == "fam-1")

    // A listed host carrying a client id does not bind a same-named client with a different id.
    let mismatch = Self.listed("Mac Studio", key: 3, clientId: "fam-new")
    let mismatchRows = AccountComputer.merge(
      listed: [mismatch], clients: [Self.client("Mac Studio", id: "fam-other", ago: 10)], known: [], now: Self.now)
    #expect(mismatchRows.count == 1)
    #expect(mismatchRows[0].client == nil)
  }

  @Test func matchesByCaseInsensitiveNameWhenListedOmitsClientId() {
    let studio = Self.listed("Mac Studio", key: 1)
    let rows = AccountComputer.merge(
      listed: [studio], clients: [Self.client("mac studio", id: "fam-legacy", ago: 10)], known: [], now: Self.now)
    #expect(rows.count == 1)
    #expect(rows[0].state == .connect(studio))
    #expect(rows[0].client?.id == "fam-legacy")
  }
}

/// A same-account request and a joined device as every device of the host hears of them
/// (`src/shared/remote/host-admin.ts`), and the group of computers one code connects.
@Suite struct SameAccountRequests {
  private static let device: JSONValue = [
    "name": "Sam's iPad", "model": "iPad", "kind": "ios", "platform": "iPadOS 26.1", "known": false,
  ]
  private static let hash = Data(repeating: 0x11, count: 32)
  private static let hostNonce = Data(repeating: 0x22, count: 32)
  private static let deviceNonce = Data(repeating: 0x33, count: 32)
  private static let hosts = ["aaaaaaaaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbbbbbbbbbbbb"]

  @Test func readsAWaitingRequestWithItsTranscriptAndGroup() throws {
    let event: JSONValue = [
      "type": "remote.discovery",
      "event": [
        "requestId": 4,
        "request": [
          "state": "confirm", "device": Self.device, "code": "048213", "startedAt": 1_800_000_000_000,
          "expiresAt": 1_800_000_120_000, "deviceConfirmed": false,
          "transcript": [
            "hash": .string(base64URL(Self.hash)), "hostNonce": .string(base64URL(Self.hostNonce)),
            "deviceNonce": .string(base64URL(Self.deviceNonce)),
          ],
          "group": [
            "id": .string(base64URL(Data(repeating: 9, count: 16))), "hosts": .array(Self.hosts.map(JSONValue.string)),
          ],
        ],
      ],
    ]
    guard case .discovery(let request)? = HostAdminEvent(json: event) else { return #expect(Bool(false)) }
    #expect(request.requestId == 4)
    let confirm = try #require(request.confirm)
    #expect(confirm.device.name == "Sam's iPad")
    #expect(confirm.code == "048213")
    #expect(!confirm.deviceConfirmed)
    #expect(confirm.expiresAt == 1_800_000_120_000)
    #expect(
      confirm.transcript
        == DiscoveryTranscript(handshakeHash: Self.hash, hostNonce: Self.hostNonce, deviceNonce: Self.deviceNonce))
    #expect(confirm.group?.hosts == Self.hosts)
  }

  @Test func readsAClosedRequestAndWhereItWasAnswered() {
    let closed = DiscoveryRequest(json: [
      "requestId": 4, "request": ["state": "closed", "reason": "added", "answeredOn": "Sam's iPhone"],
    ])
    #expect(closed?.state == .closed(reason: "added", answeredOn: "Sam's iPhone"))
    #expect(
      DiscoveryRequest(json: ["requestId": 4, "request": ["state": "closed", "reason": "expired"]])?.state
        == .closed(reason: "expired", answeredOn: nil))
    for refused: JSONValue in [
      ["requestId": 0, "request": ["state": "closed", "reason": "added"]],
      [
        "requestId": 4,
        "request": ["state": "confirm", "device": Self.device, "code": "48213", "startedAt": 1, "expiresAt": 2],
      ],
      ["requestId": 4, "request": ["state": "confirm", "code": "048213", "startedAt": 1, "expiresAt": 2]],
      ["requestId": 4, "request": ["state": "asked"]],
    ] {
      #expect(DiscoveryRequest(json: refused) == nil)
    }
  }

  @Test func leavesOutATranscriptOrGroupThatIsNotOne() {
    #expect(
      DiscoveryTranscript(json: ["hash": .string(base64URL(Data(count: 31))), "hostNonce": "", "deviceNonce": ""])
        == nil)
    #expect(PairGroup(id: base64URL(Data(count: 16)), hosts: [Self.hosts[0]]) == nil)
    #expect(PairGroup(id: base64URL(Data(count: 15)), hosts: Self.hosts) == nil)
    #expect(PairGroup(id: base64URL(Data(count: 16)), hosts: [Self.hosts[0], Self.hosts[0]]) == nil)
    #expect(PairGroup(id: base64URL(Data(count: 16)), hosts: Array(repeating: "x", count: 2)) == nil)
    // Sorted, as each host checks it.
    #expect(PairGroup(id: base64URL(Data(count: 16)), hosts: Self.hosts.reversed())?.hosts == Self.hosts)
    let made = PairGroup(hosts: Self.hosts)
    #expect(made.map { Discovery.fromBase64URL($0.id)?.count } == 16)
    #expect(PairGroup(hosts: Self.hosts)?.id != made?.id)
  }

  /// `src/shared/remote/pair-code-vectors.json`, as the hosts work the codes out.
  @Test func worksOutTheCodesOfTheHostsVectors() throws {
    struct Exchange: Decodable {
      var relayId: String?
      var hash: String
      var hostNonce: String
      var deviceNonce: String
      var transcript: DiscoveryTranscript {
        DiscoveryTranscript(
          handshakeHash: Discovery.fromBase64URL(hash) ?? Data(),
          hostNonce: Discovery.fromBase64URL(hostNonce) ?? Data(),
          deviceNonce: Discovery.fromBase64URL(deviceNonce) ?? Data())
      }
    }
    struct Single: Decodable {
      var hash: String
      var hostNonce: String
      var deviceNonce: String
      var code: String
    }
    struct Group: Decodable {
      var hosts: [Exchange]
      var code: String
    }
    struct Vectors: Decodable {
      var single: [Single]
      var group: [Group]
    }
    let vectors = try JSONDecoder().decode(Vectors.self, from: resource("pair-code-vectors"))
    #expect(!vectors.single.isEmpty && !vectors.group.isEmpty)
    for vector in vectors.single {
      let exchange = Exchange(hash: vector.hash, hostNonce: vector.hostNonce, deviceNonce: vector.deviceNonce)
      #expect(exchange.transcript.isWhole)
      #expect(exchange.transcript.code == vector.code)
    }
    for vector in vectors.group {
      let parts = vector.hosts.map { (relayId: $0.relayId ?? "", transcript: $0.transcript) }
      #expect(Discovery.groupCode(parts) == vector.code)
    }
  }

  /// Worked out apart from this code from the definition both sides follow.
  @Test func worksOutTheCodesAsTheHostsDo() {
    func bytes(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }
    func part(_ relayId: String, _ first: UInt8) -> (relayId: String, transcript: DiscoveryTranscript) {
      (
        relayId,
        DiscoveryTranscript(handshakeHash: bytes(first), hostNonce: bytes(first + 1), deviceNonce: bytes(first + 2))
      )
    }
    #expect(Discovery.code(handshakeHash: bytes(1), hostNonce: bytes(2), deviceNonce: bytes(3)) == "001133")
    let parts = [
      part("aaaaaaaaaaaaaaaaaaaaaaaaaa", 0x11), part("bbbbbbbbbbbbbbbbbbbbbbbbbb", 0x21),
      part("cccccccccccccccccccccccccc", 0x31),
    ]
    #expect(Discovery.groupCode(Array(parts.prefix(2))) == "007192")
    #expect(Discovery.groupCode(parts) == "392150")
    var short = parts
    short[1].transcript.hostNonce = Data(count: 31)
    #expect(Discovery.groupCode(short) == nil)
  }

  @Test func namesTheGroupInTheCommit() throws {
    let nonce = Data(repeating: 5, count: 32)
    let group = try #require(PairGroup(id: base64URL(Data(repeating: 9, count: 16)), hosts: Self.hosts))
    #expect(
      Discovery.commitMessage(nonce, group: group)
        == [
          "type": "pair-commit", "commit": .string(Discovery.commit(nonce)),
          "group": ["id": .string(group.id), "hosts": .array(Self.hosts.map(JSONValue.string))],
        ])
    #expect(Discovery.commitMessage(nonce) == ["type": "pair-commit", "commit": .string(Discovery.commit(nonce))])
  }

  @Test func readsAJoinedDevice() {
    let event: JSONValue = [
      "type": "remote.deviceJoined", "device": ["id": "0f6e1ad3", "name": "Sam's iPad", "platform": "iPadOS 26.1"],
      "via": "account",
    ]
    #expect(
      HostAdminEvent(json: event)
        == .deviceJoined(JoinedDevice(id: "0f6e1ad3", name: "Sam's iPad", platform: "iPadOS 26.1", via: .account)))
    #expect(
      HostAdminEvent(json: ["type": "remote.deviceJoined", "device": ["id": "", "name": "x"], "via": "code"]) == nil)
  }

  @Test func asksForTheRequestThatWaitsNow() async throws {
    let waiting = """
      {"requestId":4,"request":{"state":"confirm","device":{"name":"Sam's iPad","model":"iPad","kind":"ios",\
      "platform":"iPadOS 26.1","known":false},"code":"048213","startedAt":1,"expiresAt":2,"deviceConfirmed":true,\
      "transcript":{"hash":"\(base64URL(Self.hash))","hostNonce":"\(base64URL(Self.hostNonce))",\
      "deviceNonce":"\(base64URL(Self.deviceNonce))"}}}
      """
    let channel = Answering([waiting, "null"])
    let client = HostClient(channel: channel)
    let request = try #require(try await client.pendingDiscovery())
    #expect(request.requestId == 4 && request.confirm?.deviceConfirmed == true)
    #expect(try await client.pendingDiscovery() == nil)
    #expect(channel.asked.withLock { $0 }.map(\.0) == ["remote.pendingDiscovery", "remote.pendingDiscovery"])
  }

  @Test func answersARequestAndHearsWhenItWasGone() async throws {
    let channel = Answering(["null", "\"gone\""])
    let client = HostClient(channel: channel)
    #expect(try await client.answerDiscovery(4, add: true, name: "Sam's iPad"))
    #expect(try await !client.answerDiscovery(4, add: false, name: "Sam's iPad"))
    let first = try #require(channel.asked.withLock { $0 }.first)
    #expect(first.0 == "remote.answerDiscovery")
    #expect(first.1 == ["requestId": 4, "add": true, "name": "Sam's iPad"])
  }

  @Test func wordsAnotherAccountsClosingForPairingWithinTheAccount() {
    #expect(AccountPairing.failure("other_account") == .otherAccount)
  }
}

/// Answers each request with the next of its results, as JSON text.
private final class Answering: HostChannel {
  let asked = Mutex<[(String, JSONValue)]>([])
  private let results: Mutex<[String]>

  init(_ results: [String]) { self.results = Mutex(results) }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    let text = results.withLock { $0.isEmpty ? "null" : $0.removeFirst() }
    return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}
