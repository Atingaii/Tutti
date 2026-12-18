import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import KettuKit

// MARK: - Region Groups, MAX_LISTED_REGIONS = 48, kr1. Token Scopes & Multi-Entry Relay Messages

@Suite struct MultiRelayProtocolTests {
  private static func signedList(regions: [[String: JSONValue]], serial: Int = 1) throws -> (
    signed: SignedRegionList, keys: [String: String]
  ) {
    let keyPair = Curve25519.Signing.PrivateKey()
    let payloadObj: JSONValue = [
      "v": 1,
      "serial": .int(serial),
      "issuedAt": 1_700_000_000,
      "regions": .array(regions.map(JSONValue.object)),
    ]
    let payloadBytes = try JSONEncoder().encode(payloadObj)
    let payloadB64 = payloadBytes.base64URL
    let sig = try keyPair.signature(for: Data((RelayRegions.context + payloadB64).utf8))
    let signed = SignedRegionList(key: "r1", payload: payloadB64, signature: Data(sig).base64URL)
    return (signed, ["r1": keyPair.publicKey.rawRepresentation.base64URL])
  }

  @Test func verifiesUpTo48ListedRegionsAndClassifiesOfficialCommunityAndMainGroups() throws {
    #expect(RelayRegions.maxListed == 48)
    let main = "https://relay.kettu.sh"
    var rawRegions: [[String: JSONValue]] = [
      [
        "id": "main",
        "name": "Main",
        "state": "active",
        "url": .string(main),
        "group": "official",
      ],
      [
        "id": "sg-pro",
        "name": "Singapore Pro",
        "state": "active",
        "url": "https://sg-pro.relay.kettu.sh",
        "group": "official",
        "bulk": true,
      ],
      [
        "id": "hk-free",
        "name": "Hong Kong Community",
        "state": "active",
        "url": "https://hk-free.relay.kettu.sh",
        "group": "community",
      ],
      [
        "id": "legacy-jp",
        "name": "Tokyo",
        "state": "active",
        "url": "https://jp.relay.kettu.sh",
      ],
      [
        "id": "future-tier",
        "name": "Future",
        "state": "active",
        "url": "https://future.relay.kettu.sh",
        "group": "enterprise",
      ],
      [
        "id": "bad-group",
        "name": "Bad Group",
        "state": "active",
        "url": "https://bad.relay.kettu.sh",
        "group": 123,
      ],
    ]
    // Fill up to 50 valid regions total to verify cap at 48.
    for i in 1...46 {
      rawRegions.append([
        "id": .string("n\(i)"),
        "name": .string("Node \(i)"),
        "state": "active",
        "url": .string("https://n\(i).relay.kettu.sh"),
        "group": "community",
      ])
    }
    let (signed, keys) = try Self.signedList(regions: rawRegions)
    let verified = try #require(RelayRegions.verify(signed, main: main, keys: keys))
    // One entry ("bad-group") is dropped inside the first 48 entries; entries past 48 are truncated.
    #expect(verified.regions.count == 47)
    #expect(verified.region(id: "bad-group") == nil)
    #expect(verified.region(id: "main")?.effectiveGroup == .main)
    #expect(verified.region(id: "sg-pro")?.group == .official)
    #expect(verified.region(id: "sg-pro")?.effectiveGroup == .official)
    #expect(verified.region(id: "sg-pro")?.bulk == true)
    #expect(verified.region(id: "hk-free")?.group == .community)
    #expect(verified.region(id: "hk-free")?.effectiveGroup == .community)
    #expect(verified.region(id: "legacy-jp")?.group == nil)
    #expect(verified.region(id: "legacy-jp")?.effectiveGroup == .community)
    #expect(verified.region(id: "future-tier")?.group == nil)
    #expect(verified.region(id: "future-tier")?.effectiveGroup == .community)
  }

  @Test func parsesKr1RelayTokenGroupsAndAccountEntitlements() async throws {
    func makeKr1(_ payload: JSONValue) throws -> String {
      let data = try JSONEncoder().encode(payload)
      return "kr1.\(data.base64URL).sig_placeholder"
    }

    let proToken = try makeKr1(["sub": "u1", "g": ["official", "community", "official"]])
    let freeToken = try makeKr1(["sub": "u2", "g": ["community"]])
    let legacyToken = try makeKr1(["sub": "u3"])

    #expect(Relay.relayTokenGroups(proToken) == [.official, .community])
    #expect(Relay.relayTokenGroups(freeToken) == [.community])
    #expect(Relay.relayTokenGroups(legacyToken) == nil)
    #expect(Relay.effectiveRelayTokenGroups(legacyToken) == [.community])
    #expect(Relay.relayTokenGroups("not-a-kr1-token") == nil)
    #expect(Relay.relayTokenGroups("kr1..sig") == nil)
    #expect(Relay.relayTokenGroups("kr1.abc") == nil)

    // `/api/v1/me` and `/api/v1/relay/token` parse `relayGroups`.
    let base = URL(string: "https://account.test")!
    let service = AccountService(
      base: base,
      fetch: { request in
        let url = try #require(request.url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.path == "/api/v1/me" {
          let json = """
            {
              "account": {"id":"acc_1","email":"pro@example.com","name":"Pro User","avatarUrl":null},
              "subscription": {"status":"active"},
              "relayGroups": ["official", "community"]
            }
            """
          return (Data(json.utf8), response)
        }
        if url.path == "/api/v1/relay/token" {
          let json = """
            {"token":"\(proToken)","expiresAt":1800000000000}
            """
          return (Data(json.utf8), response)
        }
        throw URLError(.fileDoesNotExist)
      })
    let reading = try await service.me("access", language: "en")
    #expect(reading.account.relayGroups == [.official, .community])
    #expect(reading.account.hasOfficialRelayEntitlement)

    let relayTok = try await service.relayToken("access")
    #expect(relayTok.relayGroups == [.official, .community])
    #expect(relayTok.effectiveRelayGroups == [.official, .community])
  }

  @Test func parsesMultiEntryRelayOwnMessagesAndRejectsOfficialOrigins() {
    let main = "https://relay.kettu.sh"
    let officialIp = "https://198.51.100.10:8443"
    let validJson: JSONValue = [
      "type": "relay.own",
      "own": ["id": "home", "name": "Home NAS", "url": "https://home.example.com", "rtt": 14, "connected": true],
      "owns": [
        ["id": "home", "name": "Home NAS", "url": "https://home.example.com", "rtt": 14, "connected": true],
        ["id": "vps", "name": "Office VPS", "url": "https://vps.example.com", "rtt": 42, "connected": false],
      ],
      "groups": ["official", "community"],
      "policy": [
        "mode": "priority",
        "order": ["own:https://home.example.com", "official", "own:https://vps.example.com", "community"],
      ],
    ]
    let parsed = RelayOwnMessage(json: validJson, main: main, officialOrigins: [main, officialIp])
    #expect(parsed != nil)
    #expect(parsed?.owns?.count == 2)
    #expect(parsed?.owns?[0].name == "Home NAS")
    #expect(parsed?.owns?[0].connected == true)
    #expect(parsed?.owns?[1].connected == false)
    #expect(parsed?.groups == [.official, .community])
    #expect(parsed?.policy?.mode == .priority)
    #expect(parsed?.policy?.order.count == 4)

    // Must reject verified official origin spoofed as own relay.
    let spoofed: JSONValue = [
      "type": "relay.own",
      "owns": [["url": .string(officialIp), "rtt": 10]],
    ]
    #expect(RelayOwnMessage(json: spoofed, main: main, officialOrigins: [main, officialIp]) == nil)
  }
}

// MARK: - Priority Tiered Staggered Dial & Token Isolation

@Suite struct PriorityRelayDialTests {
  private final class ScriptedRelaySocket: RelaySocket {
    enum Behavior: Sendable {
      case join
      case refuse(Int)
      case hang
    }

    let origin: String
    let behavior: Behavior
    let receivedConnectMessages = Mutex<[String]>([])
    let closed = Mutex(false)
    let onSend: @Sendable (String) -> Void

    init(origin: String, behavior: Behavior, onSend: @escaping @Sendable (String) -> Void = { _ in }) {
      self.origin = origin
      self.behavior = behavior
      self.onSend = onSend
    }

    func open() async throws {}

    func send(_ message: RelaySocketMessage) {
      if case .text(let text) = message {
        receivedConnectMessages.withLock { $0.append(text) }
        onSend(text)
      }
    }

    func receive() async throws -> RelaySocketMessage {
      switch behavior {
      case .join:
        return .text(#"{"type":"joined"}"#)
      case .refuse(let code):
        throw RelaySocketClosed(code: code)
      case .hang:
        while !closed.withLock({ $0 }) {
          try await Task.sleep(for: .milliseconds(50))
        }
        throw TransportError.closed
      }
    }

    func close() {
      closed.withLock { $0 = true }
    }

    func drained(below limit: Int) async {}
  }

  @Test func priorityDialAdvancesAt0msOnTierRefusalAndStaggersOnSilenceWithoutLeakingTokens() async throws {
    let hostId = "aaaaaaaaaaaaaaaaaaaaaaaaaa"
    let sentTokens = Mutex<[String: String?]>([:])
    let dialOrder = Mutex<[String]>([])

    // Case 1: Tier 0 (own1) refuses with 4404 -> Tier 1 (official Pro) dialed IMMEDIATELY (0ms, << 2s stagger).
    let endpoints: [RelayEndpoint] = [
      RelayEndpoint(origin: "https://own1.example.com", sendsToken: false, tier: 0),
      RelayEndpoint(origin: "https://pro.relay.kettu.sh", sendsToken: true, tier: 1, group: .official),
      RelayEndpoint(origin: "https://free.relay.kettu.sh", sendsToken: true, tier: 2, group: .community),
    ]
    let started = ContinuousClock.now
    let result = try await Relay.dial(
      relays: endpoints,
      id: hostId,
      token: "kr1.secret-account-token.sig",
      timeout: .seconds(5),
      mode: .priority,
      tierStagger: .seconds(2),
      open: { url, _ in
        let origin = "https://\(url.host ?? "")"
        dialOrder.withLock { $0.append(origin) }
        let behavior: ScriptedRelaySocket.Behavior =
          origin == "https://own1.example.com" ? .refuse(4404) : .join
        return ScriptedRelaySocket(origin: origin, behavior: behavior) { text in
          let hasToken = text.contains("kr1.secret-account-token.sig")
          sentTokens.withLock { $0[origin] = hasToken ? "TOKEN_SENT" : nil }
        }
      })
    let elapsed = ContinuousClock.now - started
    guard case .joined(let sock, let won) = result else {
      Issue.record("Expected joined on tier 1")
      return
    }
    sock.close()
    #expect(won == "https://pro.relay.kettu.sh")
    // Immediate advance on 4404 refusal must be far faster than the 2s silence stagger.
    #expect(elapsed < .milliseconds(500))
    // CRITICAL SECURITY INVARIANT: own relay MUST NEVER receive the Kettu account/kr1 token!
    #expect(sentTokens.withLock { $0["https://own1.example.com"] ?? nil } == nil)
    #expect(sentTokens.withLock { $0["https://pro.relay.kettu.sh"] ?? nil } == "TOKEN_SENT")

    // Case 2: Tier 0 hangs silently -> waits for tierStagger (~120ms), then advances to Tier 1!
    let silenceStart = ContinuousClock.now
    let silenceResult = try await Relay.dial(
      relays: [
        RelayEndpoint(origin: "https://own-hang.example.com", sendsToken: false, tier: 0),
        RelayEndpoint(origin: "https://own-backup.example.com", sendsToken: false, tier: 1),
      ],
      id: hostId,
      token: "kr1.must-never-leak.sig",
      timeout: .seconds(3),
      mode: .priority,
      tierStagger: .milliseconds(120),
      open: { url, _ in
        let origin = "https://\(url.host ?? "")"
        let behavior: ScriptedRelaySocket.Behavior = origin.contains("hang") ? .hang : .join
        return ScriptedRelaySocket(origin: origin, behavior: behavior) { text in
          #expect(!text.contains("kr1.must-never-leak.sig"))
        }
      })
    let silenceElapsed = ContinuousClock.now - silenceStart
    guard case .joined(let sock2, let won2) = silenceResult else {
      Issue.record("Expected joined on backup own relay after tier stagger")
      return
    }
    sock2.close()
    #expect(won2 == "https://own-backup.example.com")
    #expect(silenceElapsed >= .milliseconds(100))
    #expect(silenceElapsed < .seconds(2))

    // Case 3: Cooling-down Tier 0 is deferred behind healthy Tier 1!
    let coolOrder = Mutex<[String]>([])
    let coolResult = try await Relay.dial(
      relays: [
        RelayEndpoint(origin: "https://own-cool.example.com", sendsToken: false, tier: 0, coolingDown: true),
        RelayEndpoint(origin: "https://own-healthy.example.com", sendsToken: false, tier: 1, coolingDown: false),
      ],
      id: hostId,
      token: nil,
      timeout: .seconds(2),
      mode: .priority,
      tierStagger: .seconds(2),
      open: { url, _ in
        let origin = "https://\(url.host ?? "")"
        coolOrder.withLock { $0.append(origin) }
        return ScriptedRelaySocket(origin: origin, behavior: .join)
      })
    guard case .joined(let sock3, let won3) = coolResult else {
      Issue.record("Expected healthy tier 1 to win immediately over cooling tier 0")
      return
    }
    sock3.close()
    #expect(won3 == "https://own-healthy.example.com")
    #expect(coolOrder.withLock { $0.first } == "https://own-healthy.example.com")
  }
}

// MARK: - Remote Desktop QoS Routing Policy (.noCommunity)

@Suite struct RemoteDesktopQosRoutingTests {
  @Test func noCommunityPolicyAllowsDirectP2pOwnAndOfficialProWhileExcludingCommunityAndMain() {
    #expect(DataLaneRouteKind.lanDirect.satisfies(.noCommunity))
    #expect(DataLaneRouteKind.direct.satisfies(.noCommunity))
    #expect(DataLaneRouteKind.ssh.satisfies(.noCommunity))
    #expect(DataLaneRouteKind.p2p.satisfies(.noCommunity))
    #expect(DataLaneRouteKind.ownRelay.satisfies(.noCommunity))
    #expect(DataLaneRouteKind.officialRelay.satisfies(.noCommunity))
    #expect(!DataLaneRouteKind.communityRelay.satisfies(.noCommunity))
    #expect(!DataLaneRouteKind.mainRelay.satisfies(.noCommunity))

    // Stricter policy ordering: noOfficial > noCommunity > noMain > any.
    #expect(DataLaneRelayPolicy.any.stricter(with: .noCommunity) == .noCommunity)
    #expect(DataLaneRelayPolicy.noMain.stricter(with: .noCommunity) == .noCommunity)
    #expect(DataLaneRelayPolicy.noCommunity.stricter(with: .noOfficial) == .noOfficial)

    // RemoteDesktopRouteKind maps paid officialRelay distinctly from blocked relay.
    #expect(RemoteDesktopRouteKind(dataLaneRoute: .officialRelay) == .officialRelay)
    #expect(RemoteDesktopRouteKind(dataLaneRoute: .ownRelay) == .ownRelay)
    #expect(RemoteDesktopRouteKind(dataLaneRoute: .communityRelay) == .relay)
    #expect(RemoteDesktopRouteKind(dataLaneRoute: .mainRelay) == .relay)
  }

  @Test func regionServiceFiltersDataLaneRelaysStrictlyForNoCommunity() async throws {
    let main = "https://relay.kettu.sh"
    let officialPro = "https://sg-pro.relay.kettu.sh"
    let communityFree = "https://hk-free.relay.kettu.sh"
    let own1 = "https://own1.example.com"

    let keyPair = Curve25519.Signing.PrivateKey()
    let payloadObj: JSONValue = [
      "v": 1,
      "serial": 1,
      "issuedAt": 1_700_000_000,
      "regions": [
        ["id": "sg-pro", "name": "Singapore Pro", "state": "active", "url": .string(officialPro), "group": "official"],
        [
          "id": "hk-free", "name": "Hong Kong Free", "state": "active", "url": .string(communityFree),
          "group": "community",
        ],
      ],
    ]
    let payloadB64 = try JSONEncoder().encode(payloadObj).base64URL
    let sig = try keyPair.signature(for: Data((RelayRegions.context + payloadB64).utf8))
    let signed = SignedRegionList(key: "r1", payload: payloadB64, signature: Data(sig).base64URL)
    let keys = ["r1": keyPair.publicKey.rawRepresentation.base64URL]
    let signedBytes = try JSONEncoder().encode(signed)

    let tokenPayload = try JSONEncoder().encode(JSONValue.object(["sub": "u1", "g": ["official", "community"]]))
    let proToken = "kr1.\(tokenPayload.base64URL).sig"

    let service = RelayRegionService(
      main: main,
      keys: keys,
      file: nil,
      accessToken: { _ in "access" },
      exchange: {
        RelayToken(token: proToken, expiresAt: Date().addingTimeInterval(3600), relayGroups: [.official, .community])
      },
      fetch: { request in
        let url = try #require(request.url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.path == Relay.infoPath {
          return (Data(#"{"relay":"kettu","protocol":1,"features":["regions","relay-tokens"]}"#.utf8), response)
        }
        if url.path == Relay.regionsPath {
          return (signedBytes, response)
        }
        throw URLError(.badURL)
      },
      ping: { _ in 20 }
    )
    await service.setActive(true)
    await service.setForeground(true)
    _ = await service.token(refused: nil)
    await service.measureAll()

    let hostRelay = HostRelay(
      id: "aaaaaaaaaaaaaaaaaaaaaaaaaa",
      urls: [main, officialPro, communityFree],
      own: OwnRelayEndpoint(url: own1),
      owns: [OwnRelayEndpoint(url: own1)],
      groups: [.official, .community],
      policy: RelayPolicy(mode: .priority, order: ["community", "official", "own:\(own1)"]))

    // Feed host regions so sg-pro and hk-free are ranked for this host.
    let regionsMsg: JSONValue = [
      "type": "relay.regions",
      "list": signed.json,
      "regions": [
        ["id": "sg-pro", "rtt": 15],
        ["id": "hk-free", "rtt": 10],
      ],
    ]
    await service.hostRegions("host-1", message: regionsMsg)

    let (rdEndpoints, mode) = await service.dataLaneRelayEndpoints(
      for: "host-1", hostRelay: hostRelay, includeOfficial: true, policy: .noCommunity, routePreference: .follow)
    #expect(mode == .priority)
    // Community and main MUST be strictly excluded; Official Pro comes before Own1 per host order!
    #expect(rdEndpoints.map(\.origin) == [officialPro, own1])
    #expect(!rdEndpoints.contains(where: { $0.origin == communityFree || $0.origin == main }))

    // Under `.noOfficial`, ONLY own1 remains.
    let (ownOnly, _) = await service.dataLaneRelayEndpoints(
      for: "host-1", hostRelay: hostRelay, includeOfficial: true, policy: .noOfficial, routePreference: .follow)
    #expect(ownOnly.map(\.origin) == [own1])
    #expect(ownOnly.allSatisfy { !$0.sendsToken })
  }
}

// MARK: - Host-Admin Multi-Relay RPCs & Status/Settings Models

@Suite struct MultiRelayHostAdminTests {
  private final class RecordingChannel: HostChannel {
    let calls = Mutex<[(String, JSONValue)]>([])
    let handler: @Sendable (String, JSONValue) -> JSONValue

    init(handler: @escaping @Sendable (String, JSONValue) -> JSONValue) {
      self.handler = handler
    }

    func messages() -> AsyncStream<ChannelMessage> { AsyncStream { _ in } }
    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      calls.withLock { $0.append((method, params)) }
      return handler(method, params)
    }
  }

  @Test func decodesMultiRelayHostDetailsSettingsStatusAndInvokesAllFiveRpcs() async throws {
    let channel = RecordingChannel { method, _ in
      switch method {
      case "host.info":
        return [
          "name": "Mac Studio",
          "version": "0.2.0",
          "system": "macOS 27.0 (arm64)",
          "sharing": true,
          "updates": true,
          "remoteSwitch": true,
          "remoteReset": true,
          "ownRelay": true,
          "dualRelay": true,
          "multiRelay": true,
        ]
      case "remote.status":
        return [
          "state": "on",
          "hostName": "Mac Studio",
          "systemName": "Mac Studio",
          "devices": [],
          "online": [],
          "plainTextKey": false,
          "direct": ["state": "off"],
          "relay": [
            "state": "on",
            "mode": "priority",
            "order": ["own:home", "official", "community"],
            "officialEnabled": true,
            "communityEnabled": true,
            "relays": [
              [
                "id": "sg-pro", "url": "https://sg-pro.relay.kettu.sh", "name": "Singapore", "rtt": 18,
                "group": "official", "connection": ["state": "connected"],
              ],
              [
                "id": "hk-free", "url": "https://hk-free.relay.kettu.sh", "name": "Hong Kong", "rtt": 25,
                "group": "community", "connection": ["state": "connected"],
              ],
            ],
            "officialRelays": [
              [
                "id": "sg-pro", "url": "https://sg-pro.relay.kettu.sh", "name": "Singapore", "rtt": 18,
                "group": "official", "connection": ["state": "connected"],
              ]
            ],
            "communityRelays": [
              [
                "id": "hk-free", "url": "https://hk-free.relay.kettu.sh", "name": "Hong Kong", "rtt": 25,
                "group": "community", "connection": ["state": "connected"],
              ]
            ],
            "ownRelays": [
              [
                "id": "home",
                "name": "Home NAS",
                "url": "https://home.example.com",
                "enabled": true,
                "pinned": false,
                "version": "0.1.8",
                "rtt": 12,
                "web": true,
                "keyEnd": "1234",
                "connection": ["state": "connected"],
                "features": ["access-key", "webhooks"],
              ]
            ],
          ],
        ]
      case "remote.addOwnRelay":
        return [
          "ok": true, "id": "office", "url": "https://office.example.com", "pin": .null, "version": "0.1.8",
          "features": ["access-key"],
        ]
      case "remote.updateOwnRelay":
        return ["ok": false, "problem": "limit_reached"]
      case "remote.removeOwnRelay", "remote.reorderRelays", "remote.setRelayMode":
        return .null
      default:
        return .null
      }
    }

    let client = HostClient(channel: channel)
    let details = try await client.hostDetails()
    #expect(details.multiRelay == true)

    let status = try await client.remoteStatus()
    #expect(status.relayMode == .priority)
    #expect(status.relayOrder == ["own:home", "official", "community"])
    #expect(status.officialRelayEnabled == true)
    #expect(status.communityRelayEnabled == true)
    #expect(status.officialRelays?.count == 1)
    #expect(status.officialRelays?.first?.group == .official)
    #expect(status.communityRelays?.count == 1)
    #expect(status.ownRelays?.count == 1)
    #expect(status.ownRelays?.first?.id == "home")
    #expect(status.ownRelays?.first?.name == "Home NAS")
    #expect(status.ownRelays?.first?.features == ["access-key", "webhooks"])
    #expect(status.relaySummary == "connected")

    let addResult = try await client.addOwnRelay(
      url: "https://office.example.com", key: "krk_secret_0000", pin: nil, name: "Office")
    #expect(
      addResult
        == .ok(url: "https://office.example.com", pin: nil, version: "0.1.8", id: "office", features: ["access-key"]))

    let updateResult = try await client.updateOwnRelay(id: "office", name: .some("Office 2"), enabled: true)
    #expect(updateResult == .failed(.limitReached))

    try await client.removeOwnRelay(id: "office")
    try await client.reorderRelays(order: ["official", "own:home", "community"])
    try await client.setRelayMode(.auto)

    let recorded = channel.calls.withLock { $0 }
    #expect(recorded.map(\.0).contains("remote.addOwnRelay"))
    #expect(recorded.map(\.0).contains("remote.updateOwnRelay"))
    #expect(recorded.map(\.0).contains("remote.removeOwnRelay"))
    #expect(recorded.map(\.0).contains("remote.reorderRelays"))
    #expect(recorded.map(\.0).contains("remote.setRelayMode"))

    let patch = HostSettingsPatch()
      .relayMode(.priority)
      .officialRelay(true)
      .communityRelay(false)
      .relayOrder(["own:home", "official", "community"])
      .webhookRelayId("home")
    #expect(patch.json["remote"]?["relayMode"]?.stringValue == "priority")
    #expect(patch.json["remote"]?["officialRelay"]?.boolValue == true)
    #expect(patch.json["remote"]?["communityRelay"]?.boolValue == false)
    #expect(patch.json["remote"]?["webhookRelayId"]?.stringValue == "home")
  }
}

// MARK: - Multi-Own Keychain Discovery Store & Deduplicated Multi-Relay Discovery

@Suite struct MultiOwnRelayDiscoveryTests {
  @Test func isolatesAccessKeysPerRelayInKeychainAndMigratesLegacyEntry() throws {
    let secrets = MemorySecrets()
    // Seed a legacy single-entry item directly in secret storage.
    let legacyJson = #"{"url":"https://legacy.example.com","key":"krk_legacy_secret_9876","pin":null}"#
    try secrets.write(Data(legacyJson.utf8), account: "kettu-own-relay-discovery")

    let store = OwnRelayDiscoveryStore(store: secrets)
    let migrated = try store.list()
    #expect(migrated.count == 1)
    #expect(migrated[0].url == "https://legacy.example.com")
    #expect(migrated[0].keyEnd == "9876")
    // Legacy key item must be deleted after migration!
    #expect(try secrets.read(account: "kettu-own-relay-discovery") == nil)

    // Add a second self-hosted relay with an alias and verify index item holds ZERO access keys.
    let second = try store.add(
      OwnRelay.Link(url: "https://office.example.com", key: "krk_office_secret_4321", pin: nil),
      alias: "Office VPS")
    #expect(second.displayName == "Office VPS")
    #expect(try store.list().count == 2)

    let rawIndex = try #require(try secrets.read(account: "kettu-own-relay-discovery-index"))
    let indexText = String(decoding: rawIndex, as: UTF8.self)
    #expect(!indexText.contains("krk_legacy_secret_9876"))
    #expect(!indexText.contains("krk_office_secret_4321"))

    // Duplicate origin must be rejected.
    #expect(throws: OwnRelayDiscoveryStore.SaveError.duplicate) {
      try store.add(OwnRelay.Link(url: "https://office.example.com", key: "krk_another_secret_5555"))
    }

    // Update alias while keeping existing saved key when `key == nil`.
    let updated = try store.update(
      id: second.id,
      link: OwnRelay.Link(url: "https://office.example.com", key: nil, pin: nil),
      alias: .some("HQ Relay"))
    #expect(updated.displayName == "HQ Relay")
    let links = try store.links()
    #expect(links.first(where: { $0.summary.id == second.id })?.link.key == "krk_office_secret_4321")

    // Removing one entry deletes ONLY its own Keychain key item.
    try store.remove(id: second.id)
    #expect(try secrets.read(account: "kettu-own-relay-discovery-key.\(second.id)") == nil)
    #expect(try store.list().count == 1)
    #expect(try store.read()?.key == "krk_legacy_secret_9876")

    // Enforce max 8 entries limit.
    for i in 1...7 {
      _ = try store.add(OwnRelay.Link(url: "https://r\(i).example.com", key: "krk_key_entry_\(i)_0000"))
    }
    #expect(try store.list().count == 8)
    #expect(throws: OwnRelayDiscoveryStore.SaveError.limitReached) {
      try store.add(OwnRelay.Link(url: "https://r8.example.com", key: "krk_key_entry_8_0000"))
    }
  }

  @Test func queriesEachOwnRelayWithOnlyItsOwnKeyAndDeduplicatesHostsByRelayId() async throws {
    let sharedPubKey = Data(repeating: 0xAB, count: 32)
    let sharedRelayId = Relay.hostId(publicKey: sharedPubKey)
    let uniquePubKey = Data(repeating: 0xCD, count: 32)
    let uniqueRelayId = Relay.hostId(publicKey: uniquePubKey)

    let linkA = OwnRelay.Link(url: "https://relay-a.example.com", key: "krk_only_for_relay_a_1111", pin: nil)
    let linkB = OwnRelay.Link(
      url: "https://203.0.113.55:7443",
      key: "krk_only_for_relay_b_2222",
      pin: Data(repeating: 0x77, count: 32).base64URL)

    let seenAuth = Mutex<[String: String]>([:])

    let multi = await Discovery.ownRelayHosts(links: [linkA, linkB], paired: []) { endpoint, _, token in
      seenAuth.withLock { $0[endpoint.origin] = token }
      if endpoint.origin == linkA.url {
        let json = """
          {"hosts":[{"id":"\(sharedRelayId)","key":"\(sharedPubKey.base64URL)","name":"Studio","platform":"darwin"}]}
          """
        return (200, Data(json.utf8))
      } else {
        let json = """
          {"hosts":[
            {"id":"\(sharedRelayId)","key":"\(sharedPubKey.base64URL)","name":"Studio","platform":"darwin"},
            {"id":"\(uniqueRelayId)","key":"\(uniquePubKey.base64URL)","name":"Linux Box","platform":"linux"}
          ]}
          """
        return (200, Data(json.utf8))
      }
    }

    // CRITICAL SECURITY INVARIANT: Each relay receives ONLY its own access key!
    #expect(seenAuth.withLock { $0[linkA.url] } == linkA.key)
    #expect(seenAuth.withLock { $0[linkB.url] } == linkB.key)

    // Deduplicated by relayId: 2 unique computers, with "Studio" carrying both own endpoints (including pin on B).
    #expect(multi.hosts.count == 2)
    let studio = try #require(multi.hosts.first(where: { $0.relayId == sharedRelayId }))
    #expect(studio.relays == [linkA.url, linkB.url])
    #expect(studio.relayEndpoints.count == 2)
    #expect(studio.relayEndpoints.allSatisfy { !$0.sendsToken })
    #expect(studio.relayEndpoints.first(where: { $0.origin == linkB.url })?.pin == linkB.pin)
  }
}

// MARK: - RelayUIModel View-Model Helpers

@Suite struct RelayUIModelTests {
  @Test func normalizesOrderBuildsRdPreviewAndDetectsFailover() {
    let own1 = HostSettings.OwnRelayConfig(id: "home", name: "Home NAS", url: "https://home.example.com", enabled: true)
    let own2 = HostSettings.OwnRelayConfig(id: "vps", name: nil, url: "https://vps.example.com", enabled: false)
    let normalized = RelayUIModel.normalizeRelayOrder(
      ["own:home", "stale", "community", "own:home"], ownRelays: [own1, own2])
    #expect(normalized == ["own:home", "community", "official", "own:vps"])

    let entries: [RelayUIModel.ChainEntry] = [
      .init(slot: "own:home", kind: .own, enabled: true, rank: 1, state: .connected, ownConfig: own1),
      .init(slot: "community", kind: .community, enabled: true, rank: 2, state: .connected),
      .init(slot: "official", kind: .official, enabled: true, rank: 3, state: .connected),
    ]
    let preview = RelayUIModel.buildRoutePreview(entries: entries, mode: .priority)
    #expect(preview.normalChain.map(\.kind) == [.own, .community, .official])
    #expect(preview.rdChain.map(\.kind) == [.own, .official])
    #expect(preview.communitySkippedForRd)

    // Failover detection: host priority is #1 own -> #2 official -> #3 community, currently on community.
    var snapshot = RelayRegionService.Snapshot()
    snapshot.groupsByOrigin = [
      "https://relay.kettu.sh": .main,
      "https://sg-pro.relay.kettu.sh": .official,
      "https://hk-free.relay.kettu.sh": .community,
    ]
    let hostRelay = HostRelay(
      id: "aaaaaaaaaaaaaaaaaaaaaaaaaa",
      urls: ["https://relay.kettu.sh", "https://sg-pro.relay.kettu.sh", "https://hk-free.relay.kettu.sh"],
      own: OwnRelayEndpoint(url: "https://home.example.com", name: "Home NAS"),
      owns: [OwnRelayEndpoint(url: "https://home.example.com", name: "Home NAS")],
      groups: [.official, .community],
      policy: RelayPolicy(mode: .priority, order: ["own:https://home.example.com", "official", "community"]))

    let onCommunity = RelayUIModel.classifyHostActiveRoute(
      reach: .relay(origin: "https://hk-free.relay.kettu.sh", region: "Hong Kong", own: false),
      hostRelay: hostRelay,
      regions: snapshot,
      routePreference: .follow)
    #expect(onCommunity.isFailover)
    #expect(onCommunity.isBlockedForRd)
    #expect(onCommunity.primarySlot?.slot == "own:https://home.example.com")

    let onProOfficial = RelayUIModel.classifyHostActiveRoute(
      reach: .relay(origin: "https://sg-pro.relay.kettu.sh", region: "Singapore", own: false),
      hostRelay: hostRelay,
      regions: snapshot,
      routePreference: .follow)
    #expect(onProOfficial.isFailover)
    #expect(!onProOfficial.isBlockedForRd)

    let rdPath = RelayUIModel.hostRemoteDesktopPath(
      hostRelay: hostRelay, regions: snapshot, routePreference: .follow)
    #expect(rdPath.map(\.kind) == [.own, .official])
  }
}

// MARK: - End-to-End Priority Anti-Flap Auto-Failback & RD Official Pro Data Lane

@Suite struct MultiRelayEndToEndTests {
  private final class DataLaneRelaySocket: RelaySocket {
    private let hostKey: NoiseKeyPair
    private let features: [String]
    private let relayJSON: JSONValue?
    private let stream: AsyncStream<RelaySocketMessage>
    private let continuation: AsyncStream<RelaySocketMessage>.Continuation
    private let closed = Mutex(false)
    private let state = Mutex<(handshake: NoiseHandshake?, channel: NoiseChannel?)>((nil, nil))

    init(hostKey: NoiseKeyPair, features: [String] = ["data-lane"], relayJSON: JSONValue? = nil) {
      self.hostKey = hostKey
      self.features = features
      self.relayJSON = relayJSON
      (self.stream, self.continuation) = AsyncStream.makeStream()
    }

    func open() async throws {}

    func send(_ message: RelaySocketMessage) {
      switch message {
      case .text:
        continuation.yield(.text(#"{"type":"joined"}"#))
      case .data(let data):
        let response: [Data]? = state.withLock { s -> [Data]? in
          if var channel = s.channel {
            if case .json(let msg)? = try? channel.open(data), msg["type"]?.stringValue == "hello" {
              var welcomeObj: JSONObject = [
                "type": "welcome",
                "protocol": 4,
                "host": ["name": "Pro Host", "platform": "darwin", "version": "0.2.0"],
                "device": ["id": "dev-1", "name": "iPhone"],
                "role": "owner",
                "terminal": false,
                "addresses": [],
                "features": .array(features.map(JSONValue.string)),
              ]
              if let relayJSON { welcomeObj["relay"] = relayJSON }
              let frames = try? channel.seal(.json(.object(welcomeObj)))
              s.channel = channel
              return frames
            }
            return nil
          }
          guard var hs = try? NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey),
            (try? hs.readMessage(data)) != nil,
            let reply = try? hs.writeMessage(),
            let ciphers = try? hs.split()
          else { return nil }
          s.handshake = hs
          s.channel = NoiseChannel(ciphers: ciphers)
          return [reply]
        }
        if let frames = response {
          for frame in frames { continuation.yield(.data(frame)) }
        }
      }
    }

    func receive() async throws -> RelaySocketMessage {
      for await msg in stream {
        if closed.withLock({ $0 }) { throw TransportError.closed }
        return msg
      }
      throw TransportError.closed
    }

    func close() {
      let wasClosed = closed.withLock { flag in
        let prev = flag
        flag = true
        return prev
      }
      if !wasClosed { continuation.finish() }
    }

    func drained(below limit: Int) async {}
  }

  @Test func priorityModeFailsOverAndAutoFailsBackAfterCooldown() async throws {
    let host = TestHost()
    let deviceKey = NoiseKeyPair()
    let ownPrimary = "https://own-primary.example.com"
    let ownBackup = "https://own-backup.example.com"
    let relayId = Relay.hostId(publicKey: host.key.publicKey)
    let hostRelay = HostRelay(
      id: relayId,
      urls: [],
      own: OwnRelayEndpoint(url: ownPrimary),
      owns: [OwnRelayEndpoint(url: ownPrimary), OwnRelayEndpoint(url: ownBackup)],
      groups: [],
      policy: RelayPolicy(mode: .priority, order: ["own:\(ownPrimary)", "own:\(ownBackup)"]))
    await host.pair(deviceKey.publicKey)
    await host.speak(3)
    await host.advertise([])
    await host.useRelay(hostRelay)

    let fakeRelays = FakeRelays()
    fakeRelays.own(ownPrimary)
    fakeRelays.own(ownBackup)
    fakeRelays.online(relayId, host: host)
    fakeRelays.set(.refusing(4404), for: ownPrimary)

    var timing = fastTiming
    timing.failbackCooldown = .milliseconds(200)
    timing.compareAfter = .milliseconds(40)
    timing.probe = .seconds(2)

    let known = KnownHost(
      name: "Studio",
      publicKey: host.key.publicKey,
      addresses: [],
      relay: hostRelay)

    let access = RemoteChannel.RelayAccess(
      main: "https://relay.kettu.sh",
      token: { _ in nil },
      open: { url, pin in try fakeRelays.open(url, pin) })

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.0.0", platform: "ios"),
      deviceKey: { deviceKey },
      relay: access,
      timing: timing,
      connect: { _ in throw TransportError.closed })

    let recorder = Recorder(channel.messages())
    try await recorder.until {
      if case .relay(let origin, _, _, true)? = $0.reaches.last { origin == ownBackup } else { false }
    }

    // Bring Tier 0 back online; anti-flap timer should promote back to ownPrimary after ~200ms cooldown.
    fakeRelays.set(.up, for: ownPrimary)

    try await recorder.until {
      if case .relay(let origin, _, _, true)? = $0.reaches.last { origin == ownPrimary } else { false }
    }
    #expect(recorder.reaches.last == HostReach.relay(origin: ownPrimary, region: nil, regionNames: [:], own: true))

    await channel.stop()
  }

  @Test func rdDataLaneAllowsOfficialProAndBlocksCommunityAndMainRelays() async throws {
    let hostKey = NoiseKeyPair()
    let deviceKey = NoiseKeyPair()
    let main = "https://relay.kettu.sh"
    let officialPro = "https://sg-pro.relay.kettu.sh"
    let communityFree = "https://hk-free.relay.kettu.sh"
    let relayId = Relay.hostId(publicKey: hostKey.publicKey)

    let keyPair = Curve25519.Signing.PrivateKey()
    let payloadObj: JSONValue = [
      "v": 1,
      "serial": 1,
      "issuedAt": 1_700_000_000,
      "regions": [
        ["id": "sg-pro", "name": "Singapore Pro", "state": "active", "url": .string(officialPro), "group": "official"],
        [
          "id": "hk-free", "name": "Hong Kong Free", "state": "active", "url": .string(communityFree),
          "group": "community",
        ],
      ],
    ]
    let payloadB64 = try JSONEncoder().encode(payloadObj).base64URL
    let sig = try keyPair.signature(for: Data((RelayRegions.context + payloadB64).utf8))
    let signed = SignedRegionList(key: "r1", payload: payloadB64, signature: Data(sig).base64URL)
    let keys = ["r1": keyPair.publicKey.rawRepresentation.base64URL]
    let signedBytes = try JSONEncoder().encode(signed)

    let proPayload = try JSONEncoder().encode(JSONValue.object(["sub": "u1", "g": ["official", "community"]]))
    let proToken = "kr1.\(proPayload.base64URL).sig"

    let service = RelayRegionService(
      main: main,
      keys: keys,
      file: nil,
      accessToken: { _ in "access" },
      exchange: {
        RelayToken(token: proToken, expiresAt: Date().addingTimeInterval(3600), relayGroups: [.official, .community])
      },
      fetch: { request in
        let url = try #require(request.url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.path == Relay.infoPath {
          return (Data(#"{"relay":"kettu","protocol":1,"features":["regions","relay-tokens"]}"#.utf8), response)
        }
        if url.path == Relay.regionsPath {
          return (signedBytes, response)
        }
        throw URLError(.badURL)
      },
      ping: { _ in 15 })
    await service.setActive(true)
    await service.setForeground(true)
    _ = await service.token(refused: nil)
    await service.measureAll()

    let regionsMsg: JSONValue = [
      "type": "relay.regions",
      "list": signed.json,
      "regions": [["id": "sg-pro", "rtt": 15], ["id": "hk-free", "rtt": 10]],
    ]
    let host = KnownHost(
      name: "Pro Mac",
      publicKey: hostKey.publicKey,
      addresses: [],
      relay: HostRelay(
        id: relayId,
        urls: [main, officialPro, communityFree],
        groups: [.official, .community],
        policy: RelayPolicy(mode: .priority, order: ["community", "official"])))
    await service.hostRegions(host.id, message: regionsMsg)

    let relayJSON: JSONValue = [
      "id": .string(relayId),
      "urls": [.string(main), .string(officialPro), .string(communityFree)],
      "groups": ["official", "community"],
      "policy": ["mode": "priority", "order": ["community", "official"]],
    ]

    let dialedOrigins = Mutex<[String]>([])
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: { url, _ in
        let origin = "https://\(url.host ?? "")"
        dialedOrigins.withLock { $0.append(origin) }
        return DataLaneRelaySocket(hostKey: hostKey, features: ["data-lane"], relayJSON: relayJSON)
      })

    let channel = RemoteChannel(
      host: host,
      client: ClientInfo(version: "1.0.0", platform: "ios"),
      deviceKey: { deviceKey },
      relay: access,
      peers: nil,
      connect: { _ in throw TransportError.closed })

    for await msg in channel.messages() {
      if case .state(.connected) = msg { break }
    }
    let beforeDataLane = dialedOrigins.withLock { $0.count }

    // Dial RD Data Lane with `.noCommunity`: MUST skip community & main and succeed over Official Pro!
    let lane = try await ClientDataLane.dial(via: channel, policy: .noCommunity, timeout: .seconds(5))
    #expect(lane.routeKind == .officialRelay)
    let dataLaneDials = dialedOrigins.withLock { Array($0.dropFirst(beforeDataLane)) }
    #expect(dataLaneDials == [officialPro])
    #expect(!dataLaneDials.contains(communityFree))
    #expect(!dataLaneDials.contains(main))

    lane.close()
    await channel.stop()
  }
}
