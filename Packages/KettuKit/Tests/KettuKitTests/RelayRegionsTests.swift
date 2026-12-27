import CryptoKit
import Foundation
import Security
import Synchronization
import Testing

@testable import KettuKit

/// The region list, channel, report and relay token vectors of the hosts' `relay-vectors.json`.
struct RegionVectors: Decodable {
  struct Key: Decodable {
    var id: String
    var publicKey: String
  }
  struct Region: Decodable {
    var id: String
    var name: String
    var url: String
    var pin: String?
    var state: String
  }
  struct Payload: Decodable {
    var serial: Int
    var regions: [Region]
  }
  struct Rules: Decodable {
    var signed: JSONValue
    var kept: [String]
  }
  struct Refused: Decodable {
    var unknownKey: JSONValue
    var tampered: JSONValue
    var badSignature: JSONValue
  }
  struct Regions: Decodable {
    var key: Key
    var main: String
    var signed: JSONValue
    var list: Payload
    var lowerSerial: JSONValue
    var regionRules: Rules
    var refused: Refused
  }
  struct Messages: Decodable {
    var valid: [JSONValue]
    var invalid: [JSONValue]
  }
  struct Channel: Decodable {
    var feature: String
    var regions: Messages
    var prefer: Messages
  }
  struct Report: Decodable {
    var rtts: [Int]
    var body: JSONValue
  }
  struct Token: Decodable {
    var answer: JSONValue
  }
  var regions: Regions
  var channel: Channel
  var report: Report
  var relayToken: Token

  static let file: RegionVectors? = try? JSONDecoder().decode(RegionVectors.self, from: resource("relay-vectors"))

  var keys: [String: String] { [regions.key.id: regions.key.publicKey] }
  var signed: SignedRegionList { SignedRegionList(json: regions.signed)! }
}

@Suite struct RegionLists {
  @Test func verifiesTheSignedList() throws {
    let file = try #require(RegionVectors.file)
    let list = try #require(RelayRegions.verify(file.signed, main: file.regions.main, keys: file.keys))
    #expect(list.serial == file.regions.list.serial)
    #expect(list.regions.map(\.id) == file.regions.list.regions.map(\.id))
    #expect(list.regions.map(\.name) == file.regions.list.regions.map(\.name))
    #expect(list.regions.map(\.origin) == file.regions.list.regions.map(\.url))
    #expect(list.regions.map(\.pin) == file.regions.list.regions.map(\.pin))
    #expect(list.regions.map(\.state.rawValue) == file.regions.list.regions.map(\.state))
    // The built-in keys did not sign it.
    #expect(RelayRegions.verify(file.signed, main: file.regions.main) == nil)
  }

  @Test func refusesAListOfAnUnknownKeyOrWithABadSignature() throws {
    let file = try #require(RegionVectors.file)
    for refused in [file.regions.refused.unknownKey, file.regions.refused.tampered, file.regions.refused.badSignature] {
      let signed = try #require(SignedRegionList(json: refused))
      #expect(RelayRegions.verify(signed, main: file.regions.main, keys: file.keys) == nil)
    }
    #expect(SignedRegionList(json: ["key": "t1", "payload": "!", "signature": "x"]) == nil)
  }

  @Test func keepsOnlyTheRegionsTheRulesAllow() throws {
    let file = try #require(RegionVectors.file)
    let signed = try #require(SignedRegionList(json: file.regions.regionRules.signed))
    let list = try #require(RelayRegions.verify(signed, main: file.regions.main, keys: file.keys))
    #expect(list.regions.map(\.id) == file.regions.regionRules.kept)
  }

  @Test func takesDevelopmentKeysOnlyForAnotherRelay() throws {
    let file = try #require(RegionVectors.file)
    let extra = "t1=\(file.regions.key.publicKey),bad=xyz"
    #expect(
      RelayRegions.keys(main: "http://relay.kettu.localhost:8798", extra: extra)["t1"] == file.regions.key.publicKey)
    #expect(RelayRegions.keys(main: "http://relay.kettu.localhost:8798", extra: extra)["bad"] == nil)
    #expect(RelayRegions.keys(main: Relay.main, extra: extra) == RelayRegions.keys)
    #expect(RelayRegions.keys(main: "https://RELAY.kettu.sh.", extra: extra)["t1"] == nil)
  }

  @Test func readsTheChannelMessages() throws {
    let file = try #require(RegionVectors.file)
    #expect(file.channel.feature == RelayRegions.channelFeature)
    for valid in file.channel.regions.valid { #expect(RelayRegionsMessage(json: valid) != nil) }
    for invalid in file.channel.regions.invalid { #expect(RelayRegionsMessage(json: invalid) == nil) }
    let first = try #require(RelayRegionsMessage(json: file.channel.regions.valid[0]))
    #expect(first.regions.map(\.id) == ["main", "hk-1", "sh-1"])
    #expect(first.regions.map(\.rtt) == [182, 41, nil])
    let prefer = file.channel.prefer.valid[0]
    guard case .array(let listed)? = prefer["regions"] else {
      Issue.record("No regions")
      return
    }
    let ids = listed.compactMap(\.stringValue)
    #expect(RelayRegions.preferMessage(ids, list: try #require(SignedRegionList(json: prefer["list"]))) == prefer)
  }

  @Test func ranksTheHostsRegionsByTheWholePath() throws {
    let file = try #require(RegionVectors.file)
    let list = try #require(RelayRegions.verify(file.signed, main: file.regions.main, keys: file.keys))
    let message = try #require(RelayRegionsMessage(json: file.channel.regions.valid[0]))
    let legs = message.regions.map { HostLegRegion(region: list.region(id: $0.id)!, hostRtt: $0.rtt) }
    let device = ["main": 20, "hk-1": 30, "sh-1": 10]
    // hk-1 71 ms, main 202 ms; sh-1's host leg is not known yet.
    #expect(RelayRegions.rank(legs) { device[$0.id] }.map(\.id) == ["hk-1", "main", "sh-1"])
    // Without this device's leg the host's order stands.
    #expect(RelayRegions.rank(legs) { _ in nil }.map(\.id) == ["main", "hk-1", "sh-1"])
    // The fastest two active regions by this device's own leg: Tokyo is only probed.
    #expect(
      RelayRegions.fastest(list) { ["tyo-2": 1, "sh-1": 10, "main": 20, "hk-1": 30][$0.id] } == ["sh-1", "main"])
  }

  @Test func parsesOptionalPenaltyMsAndRejectsInvalidValues() throws {
    let raw = """
      {
        "v": 1,
        "serial": 10,
        "issuedAt": 1000,
        "regions": [
          { "id": "default-zero", "name": "Default", "url": "https://a.relay.kettu.sh", "state": "active" },
          { "id": "zero", "name": "Zero", "url": "https://b.relay.kettu.sh", "state": "active", "penaltyMs": 0 },
          { "id": "loaded", "name": "Loaded", "url": "https://c.relay.kettu.sh", "state": "active", "penaltyMs": 250 },
          { "id": "max", "name": "Max", "url": "https://d.relay.kettu.sh", "state": "active", "penaltyMs": 60000 },
          { "id": "neg", "name": "Neg", "url": "https://e.relay.kettu.sh", "state": "active", "penaltyMs": -1 },
          { "id": "too-big", "name": "TooBig", "url": "https://f.relay.kettu.sh", "state": "active", "penaltyMs": 60001 },
          { "id": "float", "name": "Float", "url": "https://g.relay.kettu.sh", "state": "active", "penaltyMs": 12.5 },
          { "id": "str", "name": "Str", "url": "https://h.relay.kettu.sh", "state": "active", "penaltyMs": "100" },
          { "id": "null-pen", "name": "Null", "url": "https://i.relay.kettu.sh", "state": "active", "penaltyMs": null },
          { "id": "bool-pen", "name": "Bool", "url": "https://j.relay.kettu.sh", "state": "active", "penaltyMs": true }
        ]
      }
      """
    let payload = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    let parsed = try #require(RelayRegions.list(payload, main: Relay.main))
    #expect(parsed.regions.map(\.id) == ["default-zero", "zero", "loaded", "max"])
    #expect(parsed.region(id: "default-zero")?.penaltyMs == 0)
    #expect(parsed.region(id: "zero")?.penaltyMs == 0)
    #expect(parsed.region(id: "loaded")?.penaltyMs == 250)
    #expect(parsed.region(id: "loaded")?.endpoint.penaltyMs == 250)
    #expect(parsed.region(id: "max")?.penaltyMs == 60_000)
    let leg = HostLegRegion(region: try #require(parsed.region(id: "loaded")), hostRtt: 20)
    #expect(leg.penaltyMs == 250)
  }

  @Test func ranksRegionsAndFastestUsingPenaltyMsFailuresAndRepeatedCooldown() {
    let sh = ListedRegion(id: "sh-1", name: "Shanghai", origin: "https://sh.relay.kettu.sh", penaltyMs: 150)
    let hk = ListedRegion(id: "hk-1", name: "Hong Kong", origin: "https://hk.relay.kettu.sh", penaltyMs: 0)
    let main = ListedRegion(id: "main", name: "Global", origin: "https://relay.kettu.sh", penaltyMs: 0)
    let list = RegionList(serial: 1, regions: [sh, hk, main])

    // sh-1 has 20ms device RTT + 150ms load penalty = 157.0 vs hk-1 40ms (14.0) and main 140ms (49.0).
    let device = ["sh-1": 20, "hk-1": 40, "main": 140]
    #expect(RelayRegions.fastest(list, deviceRtt: { device[$0.id] }) == ["hk-1", "main"])

    // When hk-1 is in 15-minute repeated-failure cooldown, fastest excludes it and picks [main, sh-1].
    #expect(
      RelayRegions.fastest(
        list,
        deviceRtt: { device[$0.id] },
        isCoolingDown: { $0.id == "hk-1" }) == ["main", "sh-1"])

    // When ALL active regions are cooling down, fastest falls back to all measured regions by score.
    #expect(
      RelayRegions.fastest(
        list,
        deviceRtt: { device[$0.id] },
        isCoolingDown: { _ in true }) == ["hk-1", "main"])

    // rank() incorporates effectiveRtt + penaltyMs + failurePenalty.
    let legs = [
      HostLegRegion(region: sh, hostRtt: 10),  // total 30ms -> 10.5 + 150 = 160.5
      HostLegRegion(region: hk, hostRtt: 10),  // total 50ms -> 17.5 (+ 240 if 2 fails = 257.5)
      HostLegRegion(region: main, hostRtt: 20),  // total 160ms -> 52.5 + 10 = 62.5
    ]
    #expect(RelayRegions.rank(legs, deviceRtt: { device[$0.id] }).map(\.id) == ["hk-1", "main", "sh-1"])
    #expect(
      RelayRegions.rank(
        legs,
        deviceRtt: { device[$0.id] },
        failures: { $0.id == "hk-1" ? 2 : 0 }
      ).map(\.id) == ["main", "sh-1", "hk-1"])
  }

  @Test func reportsTheDayBeforeByNearestRank() throws {
    let file = try #require(RegionVectors.file)
    let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 12)))
    var stats = RelayStats()
    for rtt in file.report.rtts { stats.sample("hk-1", rtt: rtt, at: day) }
    for _ in 0..<12 { stats.connected("hk-1", ok: true, at: day) }
    stats.connected("hk-1", ok: false, at: day)
    for _ in 0..<3 { stats.connected("sh-1", ok: false, at: day) }
    #expect(stats.due(at: day) == nil)
    let next = day.addingTimeInterval(86_400)
    guard case .object(var body)? = stats.due(at: next), case .object(var expected) = file.report.body else {
      Issue.record("No report")
      return
    }
    #expect(body.removeValue(forKey: "app") == "ios")
    expected["app"] = nil
    #expect(body == expected)
    stats.sent("2026-11-14", at: next)
    #expect(stats.due(at: next) == nil)
    // A day not reported by the day after is dropped.
    stats.sample("hk-1", rtt: 40, at: next)
    #expect(stats.due(at: next.addingTimeInterval(3 * 86_400)) == nil)
  }

  @Test func readsTheRelayTokenTheAccountServiceGives() async throws {
    let file = try #require(RegionVectors.file)
    let answer = try JSONEncoder().encode(file.relayToken.answer)
    let asked = Mutex<URLRequest?>(nil)
    let service = AccountService(
      base: URL(string: "https://www.kettu.test")!,
      fetch: { request in
        asked.withLock { $0 = request }
        return (answer, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      })
    let token = try await service.relayToken("access")
    #expect(token.token == file.relayToken.answer["token"]?.stringValue)
    #expect(token.expiresAt == Date(timeIntervalSince1970: 1_763_203_600))
    let request = try #require(asked.withLock { $0 })
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://www.kettu.test/api/v1/relay/token")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
  }
}

@Suite struct RegionPins {
  /// A P-256 certificate as an IP node makes its own, and its pin.
  private let ecCertificate =
    "MIIBajCCARCgAwIBAgIUR3RirNKb8ET5p1v7elbqSOSLWgswCgYIKoZIzj0EAwIwGzEZMBcGA1UEAwwQS2V0dHUgcmVsYXkgbm9k"
    + "ZTAeFw0yNjExMTUxMzMyMjdaFw00NjExMTAxMzMyMjdaMBsxGTAXBgNVBAMMEEtldHR1IHJlbGF5IG5vZGUwWTATBgcqhkjOPQIB"
    + "BggqhkjOPQMBBwNCAARX0VNkxJgtWEAwoIKYOEgkloHEPegWLm6qUhQQ4wdod2WHy1R7pzC0ilg3AnaE6+1KsilHkuqxFI0r5SHf"
    + "m6KBozIwMDAdBgNVHQ4EFgQUMqk2ZVzwN0EiWNbOPm/PFyk6ysYwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNIADBFAiB4"
    + "kD2/XrI1+Az4VEmcG4DFrXZeW8URRA81GcNFDCmAAgIhAMNsTCY4W2pR8FZuGbaOBUzmPSJakreh5wyCUdL2JhXf"
  private let ecPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
  /// An RSA certificate, and its pin.
  private let rsaCertificate =
    "MIIC9jCCAd6gAwIBAgIUEz71UCcGg1zGDb3afZrlkOPn1LowDQYJKoZIhvcNAQELBQAwGzEZMBcGA1UEAwwQS2V0dHUgcmVsYXkg"
    + "bm9kZTAeFw0yNjExMTUxMzMyMzNaFw00NjExMTAxMzMyMzNaMBsxGTAXBgNVBAMMEEtldHR1IHJlbGF5IG5vZGUwggEiMA0GCSqG"
    + "SIb3DQEBAQUAA4IBDwAwggEKAoIBAQCx3u5STx961oxw2vQnL9jKO60NfFJ0J4CMnOmEjk3LZVWFZBxFK5D48V5DvYXiMkMDnMtz"
    + "hMuia5JvsVJYF0ROPCxkAKl5oSSZTnBz04wYwtIlOTkVVyTFTkCeI7xwYaG8uKD5rPoWMB08dR915mQ+Ztk0xikbfZeAtrBH5YYS"
    + "YBccsYQCBh7q5x/SiCSwOHAowBrP0mSP07hl05xp5XI1c6H9b0X37oiWkQorevF4ewN5X0xcuwWrqOAhO52ElbxjQsDYsfIVOyFd"
    + "o09TBOhhqcev8VNceH0LF6ofvd5HJL/aN2YRwVxp6PYbIvlCb3JPJlBRD9J3sBlNJRbPzzMRAgMBAAGjMjAwMB0GA1UdDgQWBBS3"
    + "it80u4UL0Rgcgp7+D8xiyh3vKDAPBgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQCAKvjmaNZNpzDdd7vhqttbDoWj"
    + "KZSLKVqpkwTbvi7KujO+N9v4fPMEJCjYqhVy4am3feXdjfnzc7naS1Ym7rsDID/TvoW6//DezspMjBaRgw5s6Sd0WHf8zMLdJiXs"
    + "VdlOZKmlTJzcZBKFfKvf4SQWigQD/0G0dK2aIcTbJivhUGgGb7RKSnlbQPG3eJfWenZP5fZTto1suAFOjiS2X4/GgABcr/PT8fSL"
    + "GBc63bZQll2FYdu5NC//i6eYOl2mlgEYC9yh3hY47+zsm4LOQRBPsS57Z35rQYcs1AbxUp2cALo4c9HCIU23ORU8RpkQ+Kp5ZAIl"
    + "PrA+FpRkzaRiFOe5"
  private let rsaPin = "ICX3hxxskjDXTtoUMWa_cpF12ZYZG1yUoNKLnFcqsfY"

  private func certificate(_ base64: String) throws -> SecCertificate {
    let der = try #require(Data(base64Encoded: base64))
    return try #require(SecCertificateCreateWithData(nil, der as CFData))
  }

  private func trust(_ certificate: SecCertificate) throws -> SecTrust {
    var trust: SecTrust?
    #expect(SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, nil), &trust) == errSecSuccess)
    return try #require(trust)
  }

  @Test func pinsTheCertificatesPublicKey() throws {
    let ec = try #require(Data(base64Encoded: ecCertificate))
    let rsa = try #require(Data(base64Encoded: rsaCertificate))
    #expect(RelayPin.pin(certificate: ec) == ecPin)
    #expect(RelayPin.pin(certificate: rsa) == rsaPin)
    #expect(RelayPin.pin(certificate: Data([0x30, 0x03, 0x02, 0x01])) == nil)
    #expect(RelayPin.pin(certificate: Data()) == nil)
  }

  @Test func takesOnlyTheServerWithThePinnedKey() throws {
    let ec = try trust(try certificate(ecCertificate))
    #expect(RelayPin.matches(ec, pin: ecPin))
    #expect(!RelayPin.matches(ec, pin: rsaPin))
    #expect(!RelayPin.matches(try trust(try certificate(rsaCertificate)), pin: ecPin))
  }

  @Test func parsesPinnedTargetsForIPv4AndIPv6() {
    let v4 = RelayPin.pinnedTarget(origin: "https://203.0.113.7:24443")
    #expect(v4?.host == "203.0.113.7")
    #expect(v4?.port.rawValue == 24443)
    #expect(v4?.hostHeader == "203.0.113.7:24443")

    let v6 = RelayPin.pinnedTarget(origin: "https://[2001:db8::1]:8443")
    #expect(v6?.host == "2001:db8::1")
    #expect(v6?.port.rawValue == 8443)
    #expect(v6?.hostHeader == "[2001:db8::1]:8443")

    // 非 https 协议不允许使用裸 IP 指纹直连。
    #expect(RelayPin.pinnedTarget(origin: "http://203.0.113.7:24443") == nil)
    #expect(RelayPin.pinnedTarget(origin: "not-a-url") == nil)
  }

  @Test func parsesHTTPResponseHeadsForKeepAlivePing() {
    let incomplete = Data("HTTP/1.1 204 No Content\r\nCache-Control: no-store\r\n".utf8)
    #expect(parsePinnedHTTPResponseHead(incomplete) == nil)

    let noContent = Data("HTTP/1.1 204 No Content\r\nCache-Control: no-store\r\n\r\n".utf8)
    #expect(
      parsePinnedHTTPResponseHead(noContent)
        == PinnedHTTPResponseHead(statusCode: 204, contentLength: 0, bodyStartOffset: noContent.count))

    let withBody = Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello".utf8)
    let head = parsePinnedHTTPResponseHead(withBody)
    #expect(head?.statusCode == 200)
    #expect(head?.contentLength == 5)
    #expect(head?.bodyStartOffset == withBody.count - 5)

    let unavailable = Data("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n".utf8)
    #expect(parsePinnedHTTPResponseHead(unavailable)?.statusCode == 503)
  }

  @Test func mapsNWWebSocketCloseCodesIncludingRelayCustomCodes() {
    #expect(NWRelaySocket.rawCloseCode(.protocolCode(.normalClosure)) == 1000)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4401)) == 4401)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4403)) == 4403)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4404)) == 4404)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4409)) == 4409)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4429)) == 4429)
  }

  @Test func parsesLocalizedRegionNamesAndFallsBackByLanguage() throws {
    let pin = try #require(RegionVectors.file?.regions.list.regions.first { $0.pin != nil }?.pin)
    let raw = """
      {
        "v": 1,
        "serial": 9,
        "issuedAt": 1000,
        "regions": [
          {
            "id": "sh-1",
            "name": "Shanghai",
            "names": { "en": "Shanghai", "zh-CN": "上海" },
            "url": "https://203.0.113.7:7443",
            "pin": "\(pin)",
            "state": "active"
          },
          {
            "id": "bad-1",
            "name": "Bad",
            "names": { "bad_locale": "非法" },
            "url": "https://hk-1.relay.kettu.sh",
            "state": "active"
          }
        ]
      }
      """
    let payload = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    let parsed = try #require(RelayRegions.list(payload, main: Relay.main))
    #expect(parsed.regions.count == 1)
    let sh = try #require(parsed.region(id: "sh-1"))
    #expect(sh.localizedName(for: "zh-Hans") == "上海")
    #expect(sh.localizedName(for: "zh-CN") == "上海")
    #expect(sh.localizedName(for: "zh-Hant-TW") == "上海")
    #expect(sh.localizedName(for: "en-US") == "Shanghai")
    #expect(sh.localizedName(for: "ja-JP") == "Shanghai")
  }

  @Test func parsesFullHTTPHeadsAndChunkedBodiesForPinnedRequests() {
    let chunkedHead = Data(
      "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nETag: \"v1\"\r\n\r\n".utf8)
    let parsedChunked = parsePinnedHTTPFullHead(chunkedHead)
    #expect(parsedChunked?.statusCode == 200)
    #expect(parsedChunked?.isChunked == true)
    #expect(parsedChunked?.contentLength == nil)
    #expect(parsedChunked?.headers["etag"] == "\"v1\"")

    let lengthHead = Data("HTTP/1.1 200 OK\r\nContent-Length: 12\r\n\r\n{\"hosts\":[]}".utf8)
    let parsedLength = parsePinnedHTTPFullHead(lengthHead)
    #expect(parsedLength?.statusCode == 200)
    #expect(parsedLength?.isChunked == false)
    #expect(parsedLength?.contentLength == 12)

    let notModified = Data("HTTP/1.1 304 Not Modified\r\nETag: \"v1\"\r\n\r\n".utf8)
    let parsed304 = parsePinnedHTTPFullHead(notModified)
    #expect(parsed304?.statusCode == 304)
    #expect(parsed304?.contentLength == 0)

    let validChunked = Data("5;ext=1\r\nhello\r\n6\r\n world\r\n0\r\nX-Trailer: ok\r\n\r\n".utf8)
    #expect(decodePinnedChunkedBody(validChunked, maxBytes: 1024) == .complete(Data("hello world".utf8)))
    #expect(decodePinnedChunkedBody(Data("5\r\nhel".utf8), maxBytes: 1024) == .incomplete)
    #expect(decodePinnedChunkedBody(Data("zz\r\nhello\r\n0\r\n\r\n".utf8), maxBytes: 1024) == .invalid)
    #expect(decodePinnedChunkedBody(Data("5\r\nhelloXX0\r\n\r\n".utf8), maxBytes: 1024) == .invalid)
    #expect(decodePinnedChunkedBody(Data("a\r\n0123456789\r\n0\r\n\r\n".utf8), maxBytes: 5) == .invalid)
  }
}

/// A main relay and its regions in the same process, as the service reaches them.
private final class FakeRegionRelays: Sendable {
  struct State {
    var features = ["hosts", "regions", "relay-tokens", "drain", "reports"]
    var list: JSONValue
    var etag = "\"42\""
    /// This device's round trip to each region, by origin; one missing does not answer.
    var pings: [String: Int] = [:]
    var reports: [(token: String?, body: JSONValue)] = []
    var listReads = 0
    var exchanges = 0
    var exchangeFails = false
    var relayTokenLife: TimeInterval = 3600
  }

  let state: Mutex<State>
  let clock = Mutex(Date(timeIntervalSince1970: 1_763_200_000))
  let file: RegionVectors

  init(_ file: RegionVectors) {
    self.file = file
    state = Mutex(State(list: file.regions.signed))
  }

  func service(
    access: String? = "access", timing: RelayRegionService.Timing = RelayRegionService.Timing(), file url: URL? = nil
  ) -> RelayRegionService {
    let main = file.regions.main
    return RelayRegionService(
      main: main, keys: file.keys, file: url,
      accessToken: { _ in access },
      exchange: { [self] in
        try state.withLock { state in
          state.exchanges += 1
          if state.exchangeFails { throw URLError(.notConnectedToInternet) }
          return RelayToken(
            token: "kr1.\(state.exchanges)", expiresAt: clock.withLock { $0 }.addingTimeInterval(state.relayTokenLife))
        }
      },
      fetch: { [self] request in
        let url = request.url!
        let answer = { (status: Int, body: JSONValue?, headers: [String: String]) in
          (
            try body.map { try JSONEncoder().encode($0) } ?? Data(),
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
          )
        }
        switch url.path() {
        case Relay.infoPath:
          let features = state.withLock { $0.features }
          return try answer(
            200, ["relay": "kettu", "protocol": 1, "regions": [], "features": .array(features.map(JSONValue.string))],
            [:])
        case Relay.regionsPath:
          let (list, etag) = state.withLock { state in
            state.listReads += 1
            return (state.list, state.etag)
          }
          if request.value(forHTTPHeaderField: "If-None-Match") == etag { return try answer(304, nil, [:]) }
          return try answer(200, list, ["ETag": etag])
        case Relay.reportsPath:
          let body = try JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
          state.withLock { $0.reports.append((request.value(forHTTPHeaderField: "Authorization"), body)) }
          return try answer(204, nil, [:])
        default:
          return try answer(404, nil, [:])
        }
      },
      ping: { [self] endpoint in state.withLock { $0.pings[endpoint.origin] } },
      timing: timing, now: { [self] in clock.withLock { $0 } })
  }

  func origin(_ id: String) -> String { file.regions.list.regions.first { $0.id == id }!.url }
}

@Suite struct RegionService {
  /// A service that read the list, timed its regions and holds a relay token.
  private func running(
    _ relays: FakeRegionRelays, file: URL? = nil, timing: RelayRegionService.Timing = RelayRegionService.Timing()
  ) async throws -> RelayRegionService {
    relays.state.withLock { state in
      state.pings = [
        relays.origin("main"): 20, relays.origin("hk-1"): 30, relays.origin("sh-1"): 10, relays.origin("tyo-2"): 1,
      ]
    }
    let service = relays.service(timing: timing, file: file)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 4 }
    return service
  }

  @Test func readsTheListTimesItsRegionsAndKeepsIt() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let url = FileManager.default.temporaryDirectory.appending(path: "kettu-regions-\(UUID()).json")
    let service = try await running(relays, file: url)
    let snapshot = await service.snapshot
    #expect(snapshot.serial == 42)
    // Probe regions are timed but not shown.
    #expect(snapshot.regions.map(\.id) == ["hk-1", "sh-1", "main"])
    #expect(snapshot.names[relays.origin("sh-1")] == "Shanghai")
    #expect(snapshot.names[relays.origin("main")] == nil)
    #expect(await service.name(relays.origin("hk-1")) == "Hong Kong")
    // What was kept is verified again on the next launch.
    #expect(await relays.service(file: url).snapshot.serial == 42)
  }

  @Test func refusesALowerSerialFromTheMainRelayAndFromAHost() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    var timing = RelayRegionService.Timing()
    timing.retryGap = 0
    relays.state.withLock { $0.pings = [relays.origin("hk-1"): 30] }
    let service = relays.service(timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.serial == 42 }
    relays.state.withLock { state in
      state.list = file.regions.lowerSerial
      state.etag = "\"41\""
    }
    // A read under way when a region fails is not repeated.
    try await waitFor {
      await service.failed()
      return relays.state.withLock { $0.listReads } >= 2
    }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await service.snapshot.serial == 42)
    // A host forwarding the older list is not taken either: its regions resolve against this
    // device's own list alone.
    let host = JSONValue.object([
      "type": "relay.regions", "list": file.regions.lowerSerial, "regions": [["id": "hk-1", "rtt": 5]],
    ])
    _ = await service.token(refused: nil)
    await service.hostRegions("host", message: host)
    #expect(await service.ranked("host")?.map(\.id) == ["hk-1"])
    #expect(await service.snapshot.serial == 42)
  }

  @Test func ranksAHostsRegionsAndTellsItTheFastest() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    #expect(await service.ranked("host") == nil)
    await service.hostRegions("host", message: file.channel.regions.valid[0])
    #expect(await service.ranked("host")?.map(\.id) == ["hk-1", "main", "sh-1"])
    #expect(await service.ranked("host")?.last?.pin != nil)
    let prefer = try #require(await service.preferMessage())
    #expect(prefer["regions"] == ["sh-1", "main"])
    #expect(prefer["list"] == file.regions.signed)
    // A region that drains is tried last for a while.
    await service.drained(relays.origin("hk-1"))
    #expect(await service.ranked("host")?.map(\.id) == ["main", "sh-1", "hk-1"])
    relays.clock.withLock { $0 += 3 * 60 }
    #expect(await service.ranked("host")?.first?.id == "hk-1")
  }

  @Test func givesTheRelaysARelayTokenRenewedBeforeItLapses() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = relays.service()
    await service.setActive(true)
    #expect(await service.token(refused: nil) == "kr1.1")
    #expect(await service.preferMessage() == nil)
    #expect(await service.token(refused: nil) == "kr1.1")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]).count == 2)
    // Under ten minutes left, a new one.
    relays.clock.withLock { $0 += 51 * 60 }
    #expect(await service.token(refused: nil) == "kr1.2")
    // One a relay refused is replaced once.
    #expect(await service.token(refused: "kr1.2") == "kr1.3")
    // Without one to be had, the access token, which only the main relay gets.
    relays.state.withLock { $0.exchangeFails = true }
    relays.clock.withLock { $0 += 2 * 60 * 60 }
    #expect(await service.token(refused: nil) == "access")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]) == [file.regions.main])
    #expect(await service.preferMessage() == nil)
  }

  @Test func givesTheAccessTokenWhereTheRelaysTakeNoOther() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    relays.state.withLock { $0.features = ["hosts"] }
    let service = relays.service()
    await service.setActive(true)
    #expect(await service.token(refused: nil) == "access")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]).count == 2)
    #expect(relays.state.withLock { $0.exchanges } == 0)
    await service.setActive(false)
    #expect(await relays.service(access: nil).token(refused: nil) == nil)
  }

  @Test func reportsTheDayBeforeWithTheRelayToken() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    var timing = RelayRegionService.Timing()
    timing.firstReport = 0
    let service = try await running(relays, timing: timing)
    await service.dialed(relays.origin("hk-1"), .joined)
    await service.dialed(relays.origin("sh-1"), .unreachable)
    try await Task.sleep(for: .milliseconds(50))
    #expect(relays.state.withLock { $0.reports.isEmpty })
    // Back in front the next day, it sends the day before with a fresh relay token.
    await service.setForeground(false)
    relays.clock.withLock { $0 += 86_400 }
    await service.setForeground(true)
    try await waitFor { relays.state.withLock { !$0.reports.isEmpty } }
    let (token, body) = try #require(relays.state.withLock { $0.reports.first })
    #expect(token == "Bearer kr1.2")
    #expect(body["app"] == "ios")
    guard case .array(let regions)? = body["regions"] else {
      Issue.record("No regions")
      return
    }
    #expect(regions.compactMap { $0["id"]?.stringValue }.sorted() == ["hk-1", "main", "sh-1", "tyo-2"])
    #expect(regions.first { $0["id"] == "sh-1" }?["failures"] == 1)
    #expect(regions.first { $0["id"] == "hk-1" }?["connects"] == 1)
  }

  @Test func doesNotCountFailedTimingProbesAsConnectionFailures() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    // Only main answers pings; hk-1 and sh-1 fail background RTT probes.
    relays.state.withLock { $0.pings = [relays.origin("main"): 80] }
    var timing = RelayRegionService.Timing()
    timing.firstReport = 0
    let service = relays.service(timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips[relays.origin("main")] == 80 }
    // Wait briefly for the remaining concurrent probes to settle.
    try await Task.sleep(for: .milliseconds(50))

    // Only an explicit dial failure records a connection failure.
    await service.dialed(relays.origin("sh-1"), .unreachable)
    await service.dialed(relays.origin("main"), .joined)

    await service.setForeground(false)
    relays.clock.withLock { $0 += 86_400 }
    await service.setForeground(true)
    try await waitFor { relays.state.withLock { !$0.reports.isEmpty } }
    let (_, body) = try #require(relays.state.withLock { $0.reports.first })
    guard case .array(let regions)? = body["regions"] else {
      Issue.record("No regions")
      return
    }
    #expect(regions.first { $0["id"] == "hk-1" } == nil)
    #expect(regions.first { $0["id"] == "sh-1" }?["failures"] == 1)
    #expect(regions.first { $0["id"] == "sh-1" }?["connects"] == 0)
    #expect(regions.first { $0["id"] == "main" }?["connects"] == 1)
    #expect(regions.first { $0["id"] == "main" }?["failures"] == 0)
  }

  @Test func retriesFailedRegionTimingAfterShortCooldownInsteadOfFullInterval() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    // 初始仅 main 有响应，sh-1 测速失败返回 nil。
    relays.state.withLock { $0.pings = [relays.origin("main"): 200] }
    var timing = RelayRegionService.Timing()
    timing.measureEvery = 4 * 60 * 60
    timing.retryMeasure = 5 * 60
    let service = relays.service(timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips[relays.origin("main")] == 200 }
    #expect(await service.snapshot.roundTrips[relays.origin("sh-1")] == nil)

    // 6 分钟后（大于 retryMeasure 但远小于 measureEvery），sh-1 恢复可达，回前台应立刻重测并得到延迟，而 main 不重测。
    relays.state.withLock {
      $0.pings[relays.origin("sh-1")] = 25
      $0.pings[relays.origin("main")] = 999
    }
    await service.setForeground(false)
    relays.clock.withLock { $0 += 6 * 60 }
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips[relays.origin("sh-1")] == 25 }
    #expect(await service.snapshot.roundTrips[relays.origin("main")] == 200)
  }

  @Test func omitsMainFromPreferMessageWhenMainIsPreferred() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    // Make main faster than hk-1 so naive RelayRegions.fastest would include "main".
    relays.state.withLock { state in
      state.pings = [
        relays.origin("sh-1"): 10,
        relays.origin("main"): 20,
        relays.origin("hk-1"): 30,
        relays.origin("tyo-2"): 1,
      ]
    }
    let service = relays.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 4 }

    await service.setPreference(.official(id: "main"))
    let prefer = try #require(await service.preferMessage())
    guard case .array(let selected) = prefer["regions"] else {
      Issue.record("Expected regions array")
      return
    }
    let ids = selected.compactMap(\.stringValue)
    #expect(!ids.contains("main"))
    #expect(ids == ["sh-1", "hk-1"])
  }

  @Test func fallsBackToVerifiedPinnedRegionalMirrorsWhenMainRegionsFetchFails() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let wrongKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let shOrigin = "https://203.0.113.7:7443"
    let shPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let hkOrigin = "https://hk-1.relay.kettu.test"
    let probeOrigin = "https://tyo-2.relay.kettu.test"

    func signList(serial: Int, with key: Curve25519.Signing.PrivateKey, extraRegion: Bool = false) throws -> Data {
      var regions: [JSONValue] = [
        ["id": "sh-1", "name": "Shanghai", "url": .string(shOrigin), "pin": .string(shPin), "state": "active"],
        ["id": "hk-1", "name": "Hong Kong", "url": .string(hkOrigin), "state": "active"],
        ["id": "tyo-2", "name": "Tokyo", "url": .string(probeOrigin), "state": "probe"],
        ["id": "main", "name": "Main", "url": .string(main), "state": "active"],
      ]
      if extraRegion {
        regions.append(["id": "sg-1", "name": "Singapore", "url": "https://sg-1.relay.kettu.test", "state": "active"])
      }
      let payloadObj: JSONValue = [
        "v": 1,
        "serial": .int(serial),
        "issuedAt": 1_763_200_000,
        "regions": .array(regions),
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try key.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      let signed: JSONValue = ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
      return try JSONEncoder().encode(signed)
    }

    let list42 = try signList(serial: 42, with: signingKey)
    let tampered43 = try signList(serial: 43, with: wrongKey)
    let list44 = try signList(serial: 44, with: signingKey, extraRegion: true)

    let mainDown = Mutex(false)
    let mirrorCalls = Mutex<[(origin: String, pin: String?)]>([])
    let fileURL = FileManager.default.temporaryDirectory.appending(path: "kettu-mirror-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: fileURL) }

    var timing = RelayRegionService.Timing()
    timing.retryGap = 0

    let makeService = {
      RelayRegionService(
        main: main,
        keys: keys,
        file: fileURL,
        accessToken: { _ in "access" },
        exchange: { RelayToken(token: "kr1.1", expiresAt: Date().addingTimeInterval(3600)) },
        pinnedFetch: { endpoint, request in
          let url = request.url!
          if url.path == Relay.infoPath {
            if mainDown.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
            let info = Data(
              #"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
            return (info, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
          }
          if url.path == Relay.regionsPath {
            if endpoint.origin == main {
              if mainDown.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
              return (
                list42, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"42\""])!
              )
            }
            mirrorCalls.withLock { $0.append((endpoint.origin, endpoint.pin)) }
            if endpoint.origin == shOrigin {
              // First mirror serves tampered signature; must be rejected and fallback continues.
              return (tampered43, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if endpoint.origin == hkOrigin {
              return (list44, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
          }
          return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        },
        ping: { endpoint in
          [shOrigin: 15, hkOrigin: 35, main: 200, probeOrigin: 5][endpoint.origin]
        },
        timing: timing)
    }

    // Seed disk cache with serial 42 while main is online.
    let initial = makeService()
    await initial.setActive(true)
    await initial.setForeground(true)
    try await waitFor { await initial.snapshot.serial == 42 }

    // Cold launch while main is completely blocked: cached verified list still allows token exchange
    // and regional mirror fallback (pinned bare-IP tried first with its SPKI pin, bad sig rejected,
    // hk-1 accepted with serial 44, probe region tyo-2 never queried as mirror).
    mainDown.withLock { $0 = true }
    let cold = makeService()
    await cold.setActive(true)
    await cold.setForeground(true)
    try await waitFor { await cold.snapshot.serial == 44 }

    let calls = mirrorCalls.withLock { $0 }
    #expect(calls.contains { $0.origin == shOrigin && $0.pin == shPin })
    #expect(calls.contains { $0.origin == hkOrigin && $0.pin == nil })
    #expect(!calls.contains { $0.origin == probeOrigin })
    #expect(await cold.snapshot.regions.contains { $0.id == "sg-1" })
  }

  @Test func stopsProbingOwnRelayAfterHostRemoval() async throws {
    let file = try #require(RegionVectors.file)
    let ownOrigin = "https://removed-own.example.com"
    let probed = Mutex<[String]>([])
    let service = RelayRegionService(
      main: file.regions.main,
      keys: file.keys,
      file: nil,
      accessToken: { _ in nil },
      exchange: { throw URLError(.userAuthenticationRequired) },
      ping: { endpoint in
        probed.withLock { $0.append(endpoint.origin) }
        return 14
      })
    await service.setForeground(true)
    let ownMsg = try #require(
      RelayOwnMessage(
        json: ["type": "relay.own", "own": ["url": .string(ownOrigin), "rtt": 4]], main: file.regions.main))
    await service.hostOwnRelay("host-1", message: ownMsg)
    await service.registerOwnRelays([OwnRelayEndpoint(url: ownOrigin)])
    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == 14)

    probed.withLock { $0.removeAll() }
    await service.removeHost("host-1")
    await service.registerOwnRelays([])
    await service.measureAll()

    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == nil)
    #expect(probed.withLock { $0 }.isEmpty)
  }

  @Test func buildsDiscoveryEndpointsFastestFirstAndGatesPinnedNodesOnRelayToken() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let endpoints = await service.discoveryEndpoints()
    // sh-1 (10ms, pinned) < main (20ms) < hk-1 (30ms); tyo-2 is probe so excluded.
    #expect(endpoints.map(\.origin) == [relays.origin("sh-1"), relays.origin("main"), relays.origin("hk-1")])
    #expect(endpoints[0].pin != nil)
    #expect(endpoints[0].pin == file.regions.list.regions.first { $0.id == "sh-1" }?.pin)

    // Without a relay token (signed out / deactivated), discovery falls back to main only.
    await service.setActive(false)
    let mainOnly = await service.discoveryEndpoints()
    #expect(mainOnly == [RelayEndpoint(origin: file.regions.main)])
  }

  @Test func scopesPreferredOriginPerHostAndSupportsPerHostRoutePreference() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let main = file.regions.main
    let ownA = OwnRelayEndpoint(url: "https://own-a.example.com")
    let hostAId = Relay.hostId(publicKey: Data(repeating: 11, count: 32))
    let hostBId = Relay.hostId(publicKey: Data(repeating: 12, count: 32))
    await service.hostRegions(hostAId, message: file.channel.regions.valid[0])
    await service.hostRegions(hostBId, message: file.channel.regions.valid[0])

    let dualHost = HostRelay(id: hostAId, urls: [main], own: ownA)
    let officialOnlyHost = HostRelay(id: hostBId, urls: [main])

    // Global own preference applies ONLY to hostA; hostB gets nil so it stays on automatic optimization.
    await service.setPreference(.own(origin: ownA.url))
    #expect(await service.preferredOrigin(for: hostAId, hostRelay: dualHost, includeOfficial: true) == ownA.url)
    #expect(await service.preferredOrigin(for: hostBId, hostRelay: officialOnlyHost, includeOfficial: true) == nil)

    // Per-host routePreference `.own` prioritizes own on dualHost even under `.automatic` global preference.
    await service.setPreference(.automatic)
    #expect(
      await service.preferredOrigin(
        for: hostAId, hostRelay: dualHost, includeOfficial: true, routePreference: .own) == ownA.url)
    let ownEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, routePreference: .own)
    #expect(ownEndpoints.first == RelayEndpoint(origin: ownA.url, pin: nil, sendsToken: false, tier: 0))

    // Per-host routePreference `.official` prioritizes official ahead of own even if own has lower RTT.
    await service.registerOwnRelays([ownA])
    let officialEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, excluding: nil, routePreference: .official)
    #expect(officialEndpoints.first?.sendsToken == true)
    let compareEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, excluding: main, routePreference: .official)
    #expect(compareEndpoints.allSatisfy { $0.sendsToken })
  }

  @Test func coldStartPreservesSignedListWhenForwardedSerialIsAheadAndRestoresForwardedRegions() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let wrongKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let shOrigin = "https://203.0.113.7:7443"
    let bjOrigin = "https://198.51.100.8:7443"
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"

    func signList(
      serial: Int, regions: [JSONValue], with key: Curve25519.Signing.PrivateKey = signingKey
    ) throws -> JSONValue {
      let payloadObj: JSONValue = [
        "v": 1,
        "serial": .int(serial),
        "issuedAt": 1_763_200_000,
        "regions": .array(regions),
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try key.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      return ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
    }

    let local42 = try signList(
      serial: 42,
      regions: [
        [
          "id": "sh-1", "name": "Shanghai", "names": ["zh-CN": "上海"], "url": .string(shOrigin),
          "pin": .string(pin), "state": "active",
        ],
        ["id": "main", "name": "Global", "url": .string(main), "state": "active"],
      ])
    let forwarded43 = try signList(
      serial: 43,
      regions: [
        [
          "id": "bj-1", "name": "Beijing", "names": ["en": "Beijing", "zh-CN": "北京"], "url": .string(bjOrigin),
          "pin": .string(pin), "state": "active",
        ],
        [
          "id": "sh-1", "name": "Shanghai East", "names": ["zh-CN": "上海东"], "url": .string(shOrigin),
          "pin": .string(pin), "state": "active",
        ],
        ["id": "main", "name": "Global", "url": .string(main), "state": "active"],
      ])
    let local42Data = try JSONEncoder().encode(local42)

    let fileURL = FileManager.default.temporaryDirectory.appending(path: "kettu-coldstart-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: fileURL) }

    let failRegions = Mutex(false)
    let seenIfNoneMatch = Mutex<[String?]>([])
    var timing = RelayRegionService.Timing()
    timing.retryGap = 0

    let makeService = {
      RelayRegionService(
        main: main,
        keys: keys,
        file: fileURL,
        accessToken: { _ in "access" },
        exchange: { RelayToken(token: "kr1.1", expiresAt: Date().addingTimeInterval(3600)) },
        fetch: { request in
          let url = request.url!
          if url.path == Relay.infoPath {
            let info = Data(
              #"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
            return (info, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
          }
          if url.path == Relay.regionsPath {
            seenIfNoneMatch.withLock { $0.append(request.value(forHTTPHeaderField: "If-None-Match")) }
            if failRegions.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
            return (
              local42Data,
              HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"42\""])!
            )
          }
          return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        },
        ping: { _ in 20 },
        timing: timing)
    }

    // Fetch local list at serial 42 with ETag "42".
    let initial = makeService()
    await initial.setActive(true)
    await initial.setForeground(true)
    try await waitFor { await initial.snapshot.serial == 42 }

    // Block main refresh and feed a host-forwarded list at serial 43 containing bj-1 and updated sh-1.
    failRegions.withLock { $0 = true }
    await initial.hostRegions(
      "host-cn",
      message: ["type": "relay.regions", "list": forwarded43, "regions": [["id": "bj-1", "rtt": 12]]])

    // Cold launch: local list (serial 42) must NOT self-destruct even though saved.serial is 43!
    // Forwarded serial 43 regions must be re-verified and merged with highest serial winning.
    let cold = makeService()
    let coldSnap = await cold.snapshot
    #expect(coldSnap.serial == 42)
    #expect(coldSnap.regions.map(\.id) == ["sh-1", "main"])
    #expect(coldSnap.names[bjOrigin] == "Beijing")
    #expect(coldSnap.localizedNames[bjOrigin] == ["en": "Beijing", "zh-CN": "北京"])
    #expect(coldSnap.names[shOrigin] == "Shanghai East")
    #expect(coldSnap.localizedNames[shOrigin] == ["zh-CN": "上海东"])
    #expect(coldSnap.idsByOrigin[bjOrigin] == "bj-1")
    #expect(coldSnap.originsById["bj-1"] == bjOrigin)
    #expect(coldSnap.officialOrigins.contains(bjOrigin))
    #expect(coldSnap.officialOrigins.contains(shOrigin))
    #expect(coldSnap.officialOrigins.contains(main))
    #expect(await cold.regionInfo(bjOrigin)?.name == "Beijing")
    #expect(await cold.regionInfo(main) == nil)
    #expect(await cold.isOfficialOrigin(bjOrigin))
    #expect(await !cold.isOfficialOrigin("https://198.51.100.99:7443"))

    // Lower serial (42) forwarded after cold launch is still rejected because saved.serial stayed 43.
    await cold.setActive(true)
    let stale42 = try signList(
      serial: 42,
      regions: [
        ["id": "bj-1", "name": "Stale", "url": .string(bjOrigin), "pin": .string(pin), "state": "active"]
      ])
    await cold.hostRegions("host-stale", message: ["type": "relay.regions", "list": stale42, "regions": []])
    #expect(await cold.regionInfo(bjOrigin)?.name == "Beijing")

    // Because local serial (42) lagged saved.serial (43), ETag was cleared so refresh does not send If-None-Match.
    seenIfNoneMatch.withLock { $0.removeAll() }
    await cold.setForeground(true)
    try await waitFor { seenIfNoneMatch.withLock { !$0.isEmpty } }
    #expect(seenIfNoneMatch.withLock { $0.first ?? "unexpected" } == nil)

    // Tampered forwarded envelopes persisted on disk are dropped on cold start verification.
    let tampered44 = try signList(
      serial: 44,
      regions: [
        ["id": "evil-1", "name": "Evil", "url": "https://198.51.100.66:7443", "pin": .string(pin), "state": "active"]
      ],
      with: wrongKey)
    let rawData = try Data(contentsOf: fileURL)
    var diskJSON = try JSONDecoder().decode(JSONValue.self, from: rawData)
    if case .object(var obj) = diskJSON, case .array(var fwd) = obj["forwarded"] {
      fwd.append(tampered44)
      obj["forwarded"] = .array(fwd)
      diskJSON = .object(obj)
      try JSONEncoder().encode(diskJSON).write(to: fileURL)
    }
    let afterTamper = makeService()
    #expect(await afterTamper.regionInfo("https://198.51.100.66:7443") == nil)
    #expect(await !afterTamper.isOfficialOrigin("https://198.51.100.66:7443"))
    #expect(await afterTamper.regionInfo(bjOrigin)?.name == "Beijing")
  }

  @Test func mergesKnownRegionsByHighestSerialBoundsForwardedCacheAndBlocksOfficialOwnRelays() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"

    func signList(serial: Int, regions: [JSONValue]) throws -> JSONValue {
      let payloadObj: JSONValue = [
        "v": 1, "serial": .int(serial), "issuedAt": 1_763_200_000, "regions": .array(regions),
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try signingKey.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      return ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
    }

    let fileURL = FileManager.default.temporaryDirectory.appending(path: "kettu-bound-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: fileURL) }

    let service = RelayRegionService(
      main: main, keys: keys, file: fileURL,
      accessToken: { _ in "access" },
      exchange: { RelayToken(token: "kr1.1", expiresAt: Date().addingTimeInterval(3600)) },
      fetch: { _ in throw URLError(.cannotConnectToHost) },
      ping: { _ in 15 })
    await service.setActive(true)
    _ = await service.token(refused: nil)

    // Watch changes to ensure known-only updates emit changes even when host region list is empty.
    let changeCount = Mutex(0)
    let changes = service.changes()
    let watcher = Task {
      for await _ in changes { changeCount.withLock { $0 += 1 } }
    }
    defer { watcher.cancel() }

    // Feed 10 distinct forwarded envelopes (serials 10..19) so only the newest 8 persist.
    for serial in 10..<20 {
      let origin = "https://198.51.100.\(serial):7443"
      let env = try signList(
        serial: serial,
        regions: [
          [
            "id": .string("r-\(serial)"), "name": .string("Node \(serial)"), "url": .string(origin),
            "pin": .string(pin),
            "state": "active",
          ],
          [
            "id": "shared", "name": .string("Shared \(serial)"), "url": .string("https://203.0.113.\(serial):7443"),
            "pin": .string(pin), "state": "active",
          ],
        ])
      await service.hostRegions("h-\(serial)", message: ["type": "relay.regions", "list": env, "regions": []])
    }
    try await waitFor { changeCount.withLock { $0 } >= 1 }

    // Highest serial (19) wins for shared region id in originsById and officialOrigin(forId:).
    let snap = await service.snapshot
    #expect(snap.originsById["shared"] == "https://203.0.113.19:7443")
    #expect(snap.idsByOrigin["https://203.0.113.19:7443"] == "shared")
    #expect(await service.officialOrigin(forId: "shared") == "https://203.0.113.19:7443")

    // Persisted forwarded cache is bounded to 8 envelopes.
    let savedJSON = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fileURL))
    if case .array(let persisted)? = savedJSON["forwarded"] {
      #expect(persisted.count == 8)
    } else {
      Issue.record("Expected persisted forwarded array")
    }

    // A host sending an old serial envelope still resolves active regions against cached verifiedForwarded.
    // Now that verifiedForwarded is non-empty, obtaining a token exchanges a relay token even while main is unreachable.
    #expect(await service.token(refused: nil) == "kr1.1")
    let staleEnv = try signList(serial: 1, regions: [])
    await service.hostRegions(
      "host-old",
      message: ["type": "relay.regions", "list": staleEnv, "regions": [["id": "r-19", "rtt": 8]]])
    #expect(await service.ranked("host-old")?.map(\.id) == ["r-19"])

    // Verified official bare-IP origins are blocked from entering ownRelays via hostOwnRelay / registerOwnRelays.
    let officialBareIP = "https://198.51.100.19:7443"
    let forgedOwn = try #require(
      RelayOwnMessage(json: ["type": "relay.own", "own": ["url": .string(officialBareIP), "rtt": 5]], main: main))
    await service.setForeground(true)
    await service.hostOwnRelay("host-forged", message: forgedOwn)
    await service.registerOwnRelays([OwnRelayEndpoint(url: officialBareIP, pin: pin)])
    #expect(await service.snapshot.ownRoundTrips[officialBareIP] == nil)
  }

  @Test func matchesPreferenceAcceptsUnnamedBareIPOfficialNodeUsingExplicitOwnFlag() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let shOrigin = relays.origin("sh-1")
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 17, count: 32)), urls: [file.regions.main])

    await service.setPreference(.official(id: "sh-1"))
    // Even with region == nil, explicit own: false must match the official bare-IP region.
    #expect(
      await service.matchesPreference(
        .relay(origin: shOrigin, region: nil, regionNames: [:], own: false), hostRelay: hostRelay))
    // Explicit own: true must never match an official preference.
    #expect(
      await !service.matchesPreference(
        .relay(origin: shOrigin, region: nil, regionNames: [:], own: true), hostRelay: hostRelay))
  }

  @Test func ordersEndpointsByCooldownTiersCompositeScoreAndExcludesRepeatedFailuresFromPrefer() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let mainOrigin = relays.origin("main")
    let hkOrigin = relays.origin("hk-1")
    let shOrigin = relays.origin("sh-1")
    let hostId = "host-cooldown"
    let hostRelay = HostRelay(id: hostId, urls: [mainOrigin])
    await service.hostRegions(hostId, message: file.channel.regions.valid[0])
    // Initial healthy order: hk-1 (71ms) < main (202ms) < sh-1 (host leg nil, dev 10ms).
    #expect(await service.ranked(hostId)?.map(\.id) == ["hk-1", "main", "sh-1"])

    let changeCount = Mutex(0)
    let changes = service.changes()
    let watcher = Task {
      for await _ in changes { changeCount.withLock { $0 += 1 } }
    }
    defer { watcher.cancel() }
    // Ensure the background watcher task has registered with the actor before triggering changes.
    await Task.yield()
    try await Task.sleep(for: .milliseconds(20))

    // 1st failure on hk-1 activates 90s drop cooldown: hk-1 moves behind healthy main & sh-1,
    // even if the user manually selected hk-1.
    await service.setPreference(.official(id: "hk-1"))
    try await waitFor { changeCount.withLock { $0 } >= 1 }
    #expect(
      await service.rankedEndpoints(for: hostId, hostRelay: hostRelay, includeOfficial: true).first?.origin == hkOrigin)
    await service.failed(origin: hkOrigin)
    #expect(await service.isCoolingDown(hkOrigin))
    #expect(await !service.isRepeatedFailureCoolingDown(hkOrigin))
    #expect(await service.ranked(hostId)?.map(\.id) == ["main", "sh-1", "hk-1"])
    let coolingEndpoints = await service.rankedEndpoints(for: hostId, hostRelay: hostRelay, includeOfficial: true)
    #expect(coolingEndpoints.map(\.origin) == [mainOrigin, shOrigin, hkOrigin])
    #expect(await service.preferredOrigin(for: hostId, hostRelay: hostRelay, includeOfficial: true) == nil)

    // Drained region ranks below cooling-down region.
    await service.drained(mainOrigin)
    #expect(await service.ranked(hostId)?.map(\.id) == ["sh-1", "hk-1", "main"])

    // Advance 3 minutes: drain (2m) and 90s cooldown both expire, but hk-1 still carries its +120
    // failure penalty (24.85 + 120 = 144.85 > main's 104.5).
    await service.setPreference(.automatic)
    try await waitFor { changeCount.withLock { $0 } >= 2 }
    relays.clock.withLock { $0 += 3 * 60 }
    #expect(await !service.isCoolingDown(hkOrigin))
    #expect(await service.ranked(hostId)?.map(\.id) == ["main", "hk-1", "sh-1"])

    // Two failures on sh-1 within 10m enter 15m repeated-failure cooldown, emit changed(), and
    // exclude sh-1 from preferMessage().
    #expect(await service.preferMessage()?["regions"] == ["sh-1", "main"])
    let changesBefore = changeCount.withLock { $0 }
    await service.failed(origin: shOrigin)
    #expect(await service.preferMessage()?["regions"] == ["sh-1", "main"])
    relays.clock.withLock { $0 += 60 }
    await service.failed(origin: shOrigin)
    #expect(await service.isRepeatedFailureCoolingDown(shOrigin))
    #expect(await service.preferMessage()?["regions"] == ["main", "hk-1"])
    try await waitFor { changeCount.withLock { $0 } > changesBefore }

    // 12 minutes after second sh-1 failure: 10m failure window expired, 15m cooldown still active.
    relays.clock.withLock { $0 += 12 * 60 }
    #expect(await service.recentFailureCount(shOrigin) == 0)
    #expect(await service.isRepeatedFailureCoolingDown(shOrigin))
    #expect(await service.preferMessage()?["regions"] == ["main", "hk-1"])

    // After 15 minutes total: sh-1 returns to preferMessage().
    relays.clock.withLock { $0 += 3 * 60 }
    #expect(await !service.isRepeatedFailureCoolingDown(shOrigin))
    #expect(await service.preferMessage()?["regions"] == ["sh-1", "main"])
  }
}

@Suite struct RegionChannels {
  @Test func tellsTheHostItsFastestAndConnectsThroughTheHostsRegionsByTheWholePath() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    regions.state.withLock { state in
      state.pings = [
        regions.origin("main"): 20, regions.origin("hk-1"): 30, regions.origin("sh-1"): 10,
      ]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let main = file.regions.main
    let setup = await Setup(addresses: [])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 3, count: 32)), urls: [main])
    let relays = FakeRelays()
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])
    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main, token: { await service.token(refused: $0) }, regions: service, open: relays.open)
    access.stagger = .milliseconds(50)
    // On a busy machine every step of a round waits its turn. A round cut short starts over from
    // the first relay, so with little time for each the channel comes back only once the machine is
    // free again. Nothing here waits for a round to run out.
    var timing = fastTiming
    timing.attempt = patience
    timing.probe = patience
    let channel = RemoteChannel(
      host: known, client: ClientInfo(version: "1.2.3", platform: "ios"), deviceKey: { [setup] in setup.device },
      store: setup.store, relay: access, timing: timing,
      // The welcome names an address on the local network, which a test must not dial.
      connect: { _ in throw TransportError.closed })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: main, region: nil, own: false)])
    #expect(
      await setup.host.hellos.first?["features"]
        == [
          "image-refs", "tool-digests", "tool-output-append", "response-stream", "device-list-watch", "relay-regions",
        ])
    try await waitFor { await !setup.host.prefers.isEmpty }
    #expect(await setup.host.prefers.first?["regions"] == ["sh-1", "main"])

    // The host says where it is signed in; the next connection goes by the whole path, a pinned
    // region through its pin.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.map(\.id) == ["hk-1", "main", "sh-1"] }
    relays.set(.down, for: regions.origin("hk-1"))
    relays.set(.down, for: main)
    await setup.host.drop()
    // Step by step, so each has its own time and a failure says how far the channel came.
    try await waitFor { relays.opened.contains { $0.host() == "203.0.113.7" } }
    try await waitFor { await setup.host.hellos.count >= 2 }
    try await recorder.until { $0.reaches.count == 2 && $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: regions.origin("sh-1"), region: "Shanghai", own: false))
    let pinned = try #require(relays.opened.last { $0.host() == "203.0.113.7" })
    #expect(pinned.absoluteString.hasPrefix("wss://203.0.113.7:7443/"))
    #expect(relays.pins[pinned] == file.regions.list.regions.first { $0.id == "sh-1" }?.pin)

    // A region that drains is left, and tried last for a while.
    relays.set(.up, for: main)
    relays.sockets.last { $0.url.host() == "203.0.113.7" }?.drain()
    try await recorder.until { $0.reaches.count == 3 && $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil, own: false))
    #expect(try await channel.request("echo", 7) == 7)
    await channel.stop()
  }

  @Test func connectsThroughThirdRegionWhenLeadingRegionsAreSilentAndAttemptTimesOut() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    regions.state.withLock { state in
      state.pings = [
        regions.origin("main"): 20, regions.origin("hk-1"): 30, regions.origin("sh-1"): 10,
      ]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let main = file.regions.main
    let hkOrigin = regions.origin("hk-1")
    let shOrigin = regions.origin("sh-1")
    let setup = await Setup(addresses: [])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 4, count: 32)), urls: [main])
    let relays = FakeRelays()
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])
    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main, token: { await service.token(refused: $0) }, regions: service, open: relays.open)
    // Deterministic regime: stagger exceeds attempt timeout (equivalent to production stagger=2s,
    // attempt=10s when 5+ leading relays are silent before a healthy region).
    access.stagger = .seconds(5)
    var timing = fastTiming
    timing.attempt = .milliseconds(150)
    timing.probe = patience
    timing.backoff = .milliseconds(20)
    timing.maxBackoff = .milliseconds(40)
    let channel = RemoteChannel(
      host: known, client: ClientInfo(version: "1.2.3", platform: "ios"), deviceKey: { [setup] in setup.device },
      store: setup.store, relay: access, timing: timing,
      connect: { _ in throw TransportError.closed })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: main, region: nil, own: false)])

    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.map(\.id) == ["hk-1", "main", "sh-1"] }

    // Both main and hk-1 accept sockets and stay silent forever; only sh-1 answers.
    relays.set(.silent, for: hkOrigin)
    relays.set(.silent, for: main)
    await setup.host.drop()

    // Round 1 starts hk-1 (silent) and times out before stagger reaches sh-1. hk-1 must cool down
    // so Round 2 starts sh-1 first instead of retrying hk-1 forever.
    try await recorder.until {
      $0.reaches.last == .relay(origin: shOrigin, region: "Shanghai", own: false) && $0.states.last == .connected
    }
    #expect(recorder.reaches.last == .relay(origin: shOrigin, region: "Shanghai", own: false))
    #expect(await service.isCoolingDown(hkOrigin))
    let pinned = try #require(relays.opened.last { $0.host() == "203.0.113.7" })
    #expect(relays.pins[pinned] == file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    #expect(try await channel.request("echo", 9) == 9)
    await channel.stop()
  }

  @Test func relayDialReportsUnsettledStartedEndpointsOnTimeoutButNotOnExternalCancel() async throws {
    let hk = "https://hk-1.relay.kettu.test"
    let main = "https://relay.kettu.test"
    let sh = "https://203.0.113.7:7443"
    let endpoints = [RelayEndpoint(origin: hk), RelayEndpoint(origin: main), RelayEndpoint(origin: sh)]
    let relays = FakeRelays()
    relays.set(.silent, for: hk)
    relays.set(.silent, for: main)
    relays.set(.silent, for: sh)

    // Timeout after first relay started (before stagger opens the second or third).
    let timedOutAttempts = Mutex<[(String, RelayAttempt)]>([])
    let result = try await Relay.dial(
      relays: endpoints, id: Relay.hostId(publicKey: Data(repeating: 5, count: 32)), token: "kr1.1",
      timeout: .milliseconds(80), stagger: .seconds(5),
      open: relays.open,
      attempted: { origin, outcome in timedOutAttempts.withLock { $0.append((origin, outcome)) } })
    if case .unreachable = result {} else { Issue.record("Expected .unreachable, got \(result)") }
    let recorded = timedOutAttempts.withLock { $0 }
    #expect(recorded.count == 1)
    #expect(recorded.first?.0 == hk)
    #expect(recorded.first?.1 == .unreachable)

    // External cancellation before timeout must not mark the in-flight relay unreachable.
    let cancelAttempts = Mutex<[(String, RelayAttempt)]>([])
    let opened = Mutex(false)
    let task = Task {
      try await Relay.dial(
        relays: endpoints, id: Relay.hostId(publicKey: Data(repeating: 5, count: 32)), token: "kr1.1",
        timeout: .seconds(5), stagger: .seconds(5),
        open: { url, pin in
          opened.withLock { $0 = true }
          return try relays.open(url, pin)
        },
        attempted: { origin, outcome in cancelAttempts.withLock { $0.append((origin, outcome)) } })
    }
    try await waitFor { opened.withLock { $0 } }
    task.cancel()
    _ = try? await task.value
    #expect(cancelAttempts.withLock { $0 }.isEmpty)
  }

  @Test func relayDialNeverDoubleReportsUnreachableWhenFailureRacesTimeout() async throws {
    final class FailingOnDelaySocket: RelaySocket {
      let delay: Duration
      init(delay: Duration) { self.delay = delay }
      func open() async throws {
        try? await Task.sleep(for: delay)
        throw URLError(.cannotConnectToHost)
      }
      func send(_ message: RelaySocketMessage) {}
      func receive() async throws -> RelaySocketMessage { throw URLError(.cancelled) }
      func drained(below limit: Int) async {}
      func close() {}
    }

    let hk = "https://hk-1.relay.kettu.test"
    let endpoints = [RelayEndpoint(origin: hk)]
    let hostId = Relay.hostId(publicKey: Data(repeating: 9, count: 32))

    // Run repeated tight timeout races where open() throws right around the dial deadline; each
    // attempt must be reported at most once so a single timeout cannot trigger repeat cooldown.
    for _ in 0..<20 {
      let recorded = Mutex<[(String, RelayAttempt)]>([])
      let result = try await Relay.dial(
        relays: endpoints, id: hostId, token: "kr1.1",
        timeout: .milliseconds(10), stagger: .seconds(5),
        open: { _, _ in FailingOnDelaySocket(delay: .milliseconds(10)) },
        attempted: { origin, outcome in recorded.withLock { $0.append((origin, outcome)) } })
      if case .unreachable = result {} else { Issue.record("Expected .unreachable, got \(result)") }
      let attempts = recorded.withLock { $0 }
      #expect(attempts.count == 1)
      #expect(attempts.first?.0 == hk)
      #expect(attempts.first?.1 == .unreachable)
    }
  }

  @Test func rotatesCoolingDownRegionsIncludingUnknownHostLegWhenAllCoolDown() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    regions.state.withLock { state in
      state.pings = [
        regions.origin("main"): 20, regions.origin("hk-1"): 30, regions.origin("sh-1"): 10,
      ]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }
    _ = await service.token(refused: nil)

    let main = file.regions.main
    let hk = regions.origin("hk-1")
    let sh = regions.origin("sh-1")
    let hostId = Relay.hostId(publicKey: Data(repeating: 6, count: 32))
    let hostRelay = HostRelay(id: hostId, urls: [main])
    await service.hostRegions(hostId, message: file.channel.regions.valid[0])
    #expect(await service.ranked(hostId)?.map(\.id) == ["hk-1", "main", "sh-1"])

    // Once all three enter cooldown (frozen clock), the least recently failed must go first even
    // though sh-1 has no host-leg RTT (fullScore == nil).
    await service.failed(origin: main)
    await service.failed(origin: hk)
    await service.failed(origin: sh)
    #expect(
      await service.rankedEndpoints(for: hostId, hostRelay: hostRelay, includeOfficial: true).map(\.origin)
        == [main, hk, sh])
    await service.failed(origin: main)
    await service.failed(origin: hk)
    #expect(
      await service.rankedEndpoints(for: hostId, hostRelay: hostRelay, includeOfficial: true).map(\.origin)
        == [sh, main, hk])
    #expect(await service.ranked(hostId)?.map(\.id) == ["sh-1", "main", "hk-1"])
  }

  @Test func ranksOwnRelaysRespectsPreferenceAndProbesOwnRelaysWhileOfficialIsOff() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let ownOrigin = "https://own.relay.example"
    let ownEndpoint = OwnRelayEndpoint(url: ownOrigin)
    relays.state.withLock { state in
      state.pings = [
        relays.origin("main"): 60,
        relays.origin("hk-1"): 30,
        relays.origin("sh-1"): 20,
        ownOrigin: 12,
      ]
    }
    let service = relays.service()
    await service.setForeground(true)
    // Official relay is off (active == false), yet own relay still gets probed without touching official stats.
    await service.registerOwnRelays([ownEndpoint])
    await service.measureAll()
    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == 12)
    #expect(await service.snapshot.roundTrips.isEmpty)

    await service.setActive(true)
    try await waitFor { await service.snapshot.roundTrips.count >= 3 }
    let main = file.regions.main
    let hostId = Relay.hostId(publicKey: Data(repeating: 9, count: 32))
    await service.hostRegions(hostId, message: file.channel.regions.valid[0])
    let ownMsg = try #require(
      RelayOwnMessage(json: ["type": "relay.own", "own": ["url": .string(ownOrigin), "rtt": 5]], main: main))
    await service.hostOwnRelay(hostId, message: ownMsg)

    let dualHost = HostRelay(id: hostId, urls: [main, relays.origin("sh-1")], own: ownEndpoint)
    let officialOnlyHost = HostRelay(id: hostId, urls: [main, relays.origin("sh-1")])

    // Automatic picks own relay first when its combined RTT (12 + 5 = 17) beats official regions.
    let autoRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(autoRanked.first == RelayEndpoint(origin: ownOrigin, pin: nil, sendsToken: false))

    // Manual official selection puts selected official region first in rankedEndpoints and preferMessage.
    await service.setPreference(.official(id: "hk-1"))
    let hkRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(hkRanked.first?.origin == relays.origin("hk-1"))
    let prefer = try #require(await service.preferMessage())
    guard case .array(let regions) = prefer["regions"] else {
      Issue.record("Expected regions array in relay.prefer")
      return
    }
    #expect(regions.first?.stringValue == "hk-1")
    #expect(
      await service.matchesPreference(
        .relay(origin: relays.origin("hk-1"), region: "Hong Kong", own: false), hostRelay: dualHost))

    // Manual own relay prioritizes own on configured host, while unconfigured host falls back to official.
    await service.setPreference(.own(origin: ownOrigin))
    let ownRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(ownRanked.first == RelayEndpoint(origin: ownOrigin, pin: nil, sendsToken: false))
    let fallbackRanked = await service.rankedEndpoints(for: hostId, hostRelay: officialOnlyHost, includeOfficial: true)
    #expect(fallbackRanked.first?.sendsToken == true)
  }

  @Test func disconnectsBareIPOfficialRegionWhenToggleTurnsOffAndCountsItsStats() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let shOrigin = regions.origin("sh-1")
    let main = file.regions.main
    regions.state.withLock { state in
      state.pings = [main: 200, regions.origin("hk-1"): 150, shOrigin: 10]
    }
    var serviceTiming = RelayRegionService.Timing()
    serviceTiming.firstReport = 0
    let service = regions.service(timing: serviceTiming)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let directUp = Mutex(false)
    let relayOn = Mutex(true)
    let setup = await Setup(addresses: [loopback])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 21, count: 32)), urls: [main])
    let relays = FakeRelays()
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.listen(at: [loopback])
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])

    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      allowed: { relayOn.withLock { $0 } },
      open: relays.open)
    access.stagger = .milliseconds(50)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { address in
        guard address == loopback, directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await setup.host.connect()
      })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    // Move onto bare-IP official region sh-1.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.contains { $0.id == "sh-1" } == true }
    relays.set(.down, for: main)
    relays.set(.down, for: regions.origin("hk-1"))
    await setup.host.drop()
    try await recorder.until { $0.reaches.last == .relay(origin: shOrigin, region: "Shanghai", own: false) }

    // Verify bare-IP official region connect was counted in daily stats (not skipped as own relay).
    await service.setForeground(false)
    regions.clock.withLock { $0 += 86_400 }
    await service.setForeground(true)
    try await waitFor { regions.state.withLock { !$0.reports.isEmpty } }
    let report = try #require(regions.state.withLock { $0.reports.first?.body })
    guard case .array(let reportedRegions)? = report["regions"] else {
      Issue.record("Expected reported regions")
      return
    }
    #expect(reportedRegions.first { $0["id"] == "sh-1" }?["connects"] == 1)

    // Turning OFF official Kettu relay MUST disconnect the bare-IP official region session.
    directUp.withLock { $0 = true }
    relayOn.withLock { $0 = false }
    await channel.relayChanged()
    try await recorder.until { $0.reaches.last == .direct(loopback) && $0.states.last == .connected }
    #expect(relays.sockets.allSatisfy { $0.isClosed })
    await channel.stop()
  }

  @Test func doesNotFreezeUnrelatedHostOrChurnStandbyOnGlobalPreferenceChange() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let hkOrigin = regions.origin("hk-1")
    regions.state.withLock { state in
      state.pings = [main: 200, hkOrigin: 15, regions.origin("sh-1"): 100]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let directUp = Mutex(false)
    let setup = await Setup(addresses: [loopback])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 22, count: 32)), urls: [main])
    let relays = FakeRelays()
    // Give the initial main relay connection higher RTT so hk-1 is clearly faster once compared
    // under the 150ms sweet-spot compression and 25ms composite gain hysteresis.
    relays.latency.withLock { $0 = .milliseconds(400) }
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.listen(at: [loopback])
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature, standbyFeature])

    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    access.stagger = .milliseconds(30)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { address in
        guard address == loopback, directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await setup.host.connect()
      })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil, own: false))

    // Feed host regions and set an unrelated global own-relay preference belonging to ANOTHER host.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.first?.id == "hk-1" }
    await service.setPreference(.own(origin: "https://unrelated-host-own.example.com"))

    // Lower relay latency to 200ms so hk-1 beats main (400ms) by >25 composite score while still
    // leaving >=25 composite gain for direct LAN (~1ms) to take over next, each with over 100ms to
    // spare for a machine that stalls.
    relays.latency.withLock { $0 = .milliseconds(200) }
    try await channel.comparePaths(until: .relay(origin: hkOrigin, region: "Hong Kong", own: false), recorder)

    // Move to direct LAN so hk-1 becomes standby.
    directUp.withLock { $0 = true }
    try await channel.comparePaths(until: .direct(loopback), recorder)
    try await waitFor { await channel.hasStandby }
    let socketsBefore = relays.sockets.count

    // Changing global preference to `.automatic` or another host's own relay must NOT churn standby.
    await service.setPreference(.automatic)
    try await Task.sleep(for: .milliseconds(80))
    #expect(relays.sockets.count == socketsBefore)
    #expect(await channel.hasStandby)

    await service.setPreference(.own(origin: "https://another-unrelated-own.example.com"))
    try await Task.sleep(for: .milliseconds(80))
    #expect(relays.sockets.count == socketsBefore)
    #expect(await channel.hasStandby)

    // Changing global preference to `.official(id: "main")` (matches THIS host & differs from hk-1 standby)
    // MUST rotate standby to main!
    await service.setPreference(.official(id: "main"))
    try await waitFor { relays.sockets.count > socketsBefore }
    #expect(relays.opened.last?.host() == URL(string: main)?.host())
    await channel.stop()
  }

  @Test func pairsV4DualRelaySignedOutViaOwnAndSignedInRacingPinnedOfficialRegions() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let shOrigin = regions.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    // Use an own-relay address distinct from sh-1's test vector IP (`203.0.113.7:7443`).
    let customOwn = "https://198.51.100.9:7443"

    // Part A: Signed out with v4 dual-relay pairing code -> connects via own relay with token == nil and ownPin.
    let setupA = await Setup(addresses: [])
    let secretA = Data(repeating: 0x31, count: 32)
    await setupA.host.open(code: secretA)
    let relayIdA = Relay.hostId(publicKey: setupA.host.key.publicKey)
    let dualA = HostRelay(id: relayIdA, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    let codeA = PairingCode(hostKey: setupA.host.key.publicKey, secret: secretA, addresses: [], relay: dualA)
    #expect(codeA.version == PairingCode.dualRelayVersion)

    let relaysA = FakeRelays()
    relaysA.own(customOwn)
    relaysA.online(relayIdA, host: setupA.host)
    let accessA = RemoteChannel.RelayAccess(
      main: main,
      token: { _ in nil },
      allowed: { false },
      open: relaysA.open)
    let channelA = RemoteChannel(
      pairing: codeA,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setupA] in setupA.device },
      store: setupA.store,
      relay: accessA,
      timing: fastTiming)
    let pairedA = try await channelA.pair()
    #expect(pairedA.relay == dualA)
    #expect(relaysA.connects.map(\.origin) == [customOwn])
    #expect(relaysA.connects.allSatisfy { $0.token == nil })
    #expect(relaysA.pins.values.allSatisfy { $0 == ownPin })
    await channelA.stop()

    // Part B: Signed in with cached verified region list -> races fastest active official regions
    // (including bare-IP pinned sh-1) alongside relay.urls even when main and own are blocked/silent.
    regions.state.withLock { state in
      state.pings = [shOrigin: 12, regions.origin("hk-1"): 40, main: 250]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let setupB = await Setup(addresses: [])
    let secretB = Data(repeating: 0x32, count: 32)
    await setupB.host.open(code: secretB)
    let relayIdB = Relay.hostId(publicKey: setupB.host.key.publicKey)
    let dualB = HostRelay(id: relayIdB, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    let codeB = PairingCode(hostKey: setupB.host.key.publicKey, secret: secretB, addresses: [], relay: dualB)

    let relaysB = FakeRelays()
    relaysB.own(customOwn)
    relaysB.online(relayIdB, host: setupB.host)
    relaysB.accept("kr1.1")
    relaysB.set(.silent, for: main)
    relaysB.set(.down, for: customOwn)
    relaysB.set(.down, for: regions.origin("hk-1"))

    let accessB = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relaysB.open)
    let channelB = RemoteChannel(
      pairing: codeB,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setupB] in setupB.device },
      store: setupB.store,
      relay: accessB,
      timing: fastTiming)
    let pairedB = try await channelB.pair()
    #expect(pairedB.lastRelay == shOrigin)
    let shURL = try #require(relaysB.opened.first { $0.absoluteString.hasPrefix("wss://203.0.113.7:7443/") })
    #expect(relaysB.pins[shURL] == shPin)
    // Own relay never received the Kettu token even during mixed pairing race.
    #expect(relaysB.connects.filter { $0.origin == customOwn }.allSatisfy { $0.token == nil })
    await channelB.stop()
  }

  @Test func autoHealsOfflinePairedHostFromSameAccountDiscovery() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let shOrigin = regions.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    regions.state.withLock { state in
      state.pings = [shOrigin: 15, main: 200]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 2 }

    // Previously paired direct-only host (relay == nil) whose LAN address is unreachable.
    let setup = await Setup(addresses: [DirectAddress(host: "10.0.0.99", port: 47123)])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let hostRelay = HostRelay(id: relayId, urls: [main])
    await setup.host.useRelay(hostRelay)

    let relays = FakeRelays()
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")
    relays.set(.down, for: main)

    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: setup.known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { _ in throw TransportError.closed })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }

    // Mismatched publicKey must be ignored.
    let wrongHost = AccountHost(
      relayId: relayId,
      publicKey: Data(repeating: 0xff, count: 32),
      name: "Other",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    #expect(await channel.healDiscoveredRelay(from: wrongHost, main: main) == false)

    // Matching publicKey discovered on pinned bare-IP sh-1 heals relay metadata and connects via sh-1!
    let discovered = AccountHost(
      relayId: relayId,
      publicKey: setup.host.key.publicKey,
      name: "Studio",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    #expect(await channel.healDiscoveredRelay(from: discovered, main: main) == true)

    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: shOrigin, region: "Shanghai", own: false))
    #expect(setup.store.hosts.first?.relay?.id == relayId)
    let shURL = try #require(relays.opened.first { $0.absoluteString.hasPrefix("wss://203.0.113.7:7443/") })
    #expect(relays.pins[shURL] == shPin)

    // Once connected, healDiscoveredRelay is a no-op and returns false.
    #expect(await channel.healDiscoveredRelay(from: discovered, main: main) == false)
    await channel.stop()
  }

  @Test func switchesDualRelayHostWithPerHostRoutePreference() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let customOwn = "https://198.51.100.9:7443"
    regions.state.withLock { state in
      state.pings = [main: 30, regions.origin("hk-1"): 60, customOwn: 40]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 2 }

    let setup = await Setup(addresses: [])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let dual = HostRelay(id: relayId, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    await setup.host.useRelay(dual)
    await setup.host.speak(3)

    let relays = FakeRelays()
    relays.own(customOwn)
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")

    var known = setup.known
    known.relay = dual
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil, own: false))

    // Switch per-host preference to `.own`: persists and moves session to customOwn.
    await channel.setRelayRoutePreference(.own)
    try await recorder.until { $0.reaches.last == .relay(origin: customOwn, region: nil, own: true) }
    #expect(setup.store.hosts.first?.relayRoutePreference == .own)

    // Switch per-host preference to `.official`: persists and moves session back to official relay.
    await channel.setRelayRoutePreference(.official)
    try await recorder.until { $0.reaches.last == .relay(origin: main, region: nil, own: false) }
    #expect(setup.store.hosts.first?.relayRoutePreference == .official)
    await channel.stop()
  }

  @Test func hotRefreshesLiveSessionAndStandbyReachMetadataWhenRegionListUpdates() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let shOrigin = "https://203.0.113.7:7443"
    let pin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"

    func signList(serial: Int, name: String, names: [String: String]) throws -> JSONValue {
      let payloadObj: JSONValue = [
        "v": 1,
        "serial": .int(serial),
        "issuedAt": 1_763_200_000,
        "regions": [
          [
            "id": "sh-1", "name": .string(name), "names": .object(names.mapValues(JSONValue.string)),
            "url": .string(shOrigin), "pin": .string(pin), "state": "active",
          ],
          ["id": "main", "name": "Global", "url": .string(main), "state": "active"],
        ],
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try signingKey.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      return ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
    }

    let list10 = try signList(serial: 10, name: "Shanghai", names: ["en": "Shanghai"])
    let list11 = try signList(serial: 11, name: "Shanghai CN", names: ["en": "Shanghai CN", "zh-CN": "上海"])
    let list12 = try signList(serial: 12, name: "Shanghai East", names: ["en": "Shanghai East", "zh-CN": "上海东"])
    let servedList = Mutex(list10)
    let servedETag = Mutex("\"10\"")

    var timing = RelayRegionService.Timing()
    timing.retryGap = 0
    let service = RelayRegionService(
      main: main,
      keys: keys,
      file: nil,
      accessToken: { _ in "access" },
      exchange: { RelayToken(token: "kr1.1", expiresAt: Date().addingTimeInterval(3600)) },
      fetch: { request in
        let url = request.url!
        if url.path == Relay.infoPath {
          let info = Data(
            #"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
          return (info, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        if url.path == Relay.regionsPath {
          let body = try JSONEncoder().encode(servedList.withLock { $0 })
          let etag = servedETag.withLock { $0 }
          return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": etag])!)
        }
        return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
      },
      ping: { endpoint in endpoint.origin == shOrigin ? 10 : 120 },
      timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.serial == 10 }

    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let directUp = Mutex(false)
    let setup = await Setup(addresses: [loopback])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let hostRelay = HostRelay(id: relayId, urls: [main])
    await setup.host.useRelay(hostRelay)
    await setup.host.listen(at: [loopback])
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature, standbyFeature])

    // Seed host regions so the initial connection lands directly on bare-IP sh-1.
    await service.hostRegions(
      setup.known.id,
      message: ["type": "relay.regions", "list": list10, "regions": [["id": "sh-1", "rtt": 5]]])

    let relays = FakeRelays()
    relays.latency.withLock { $0 = .milliseconds(200) }
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")
    relays.set(.down, for: main)

    var known = setup.known
    known.relay = hostRelay
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { address in
        guard address == loopback, directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await setup.host.connect()
      })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(
      recorder.reaches.last
        == .relay(origin: shOrigin, region: "Shanghai", regionNames: ["en": "Shanghai"], own: false))

    // Pushing list11 over the live channel hot-refreshes session.reach without reconnecting!
    try await setup.host.send(["type": "relay.regions", "list": list11, "regions": [["id": "sh-1", "rtt": 5]]])
    try await recorder.until {
      $0.reaches.last
        == .relay(
          origin: shOrigin, region: "Shanghai CN", regionNames: ["en": "Shanghai CN", "zh-CN": "上海"], own: false)
    }
    #expect(recorder.states == [.connecting, .connected])

    // Move to direct LAN so sh-1 becomes the standby, then update to list12 and drop direct.
    directUp.withLock { $0 = true }
    try await channel.comparePaths(until: .direct(loopback), recorder)
    try await waitFor { await channel.hasStandby }

    servedList.withLock { $0 = list12 }
    servedETag.withLock { $0 = "\"12\"" }
    await service.failed()
    try await waitFor { await service.snapshot.serial == 12 }
    // Give regionWatch a moment to refresh the standby's reach metadata.
    try await Task.sleep(for: .milliseconds(60))

    directUp.withLock { $0 = false }
    await setup.host.drop()
    try await recorder.until {
      $0.reaches.last
        == .relay(
          origin: shOrigin, region: "Shanghai East", regionNames: ["en": "Shanghai East", "zh-CN": "上海东"], own: false)
    }
    await channel.stop()
  }

  @Test func ownRelayDrainOnlyTriggersLocalFailoverWithoutRefreshingOfficialRegions() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let customOwn = "https://198.51.100.9:7443"
    regions.state.withLock { $0.pings = [main: 120, customOwn: 10] }
    var serviceTiming = RelayRegionService.Timing()
    serviceTiming.retryGap = 0
    let service = regions.service(timing: serviceTiming)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.serial == 42 }
    let readsBeforeDrain = regions.state.withLock { $0.listReads }

    let setup = await Setup(addresses: [])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let dual = HostRelay(id: relayId, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    await setup.host.useRelay(dual)
    await setup.host.speak(3)

    let relays = FakeRelays()
    relays.own(customOwn)
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")

    var known = setup.known
    known.relay = dual
    known.relayRoutePreference = .own
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: customOwn, region: nil, own: true))

    // Draining the owner-hosted relay moves locally to main without triggering `/v1/regions` refresh.
    relays.sockets.last?.drain()
    try await recorder.until { $0.reaches.last == .relay(origin: main, region: nil, own: false) }
    try await Task.sleep(for: .milliseconds(80))
    #expect(regions.state.withLock { $0.listReads } == readsBeforeDrain)
    await channel.stop()
  }

  @Test func healDiscoveredRelayDoesNotPreservePureBareIPOfficialNodeAsOwn() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let shOrigin = regions.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    regions.state.withLock { $0.pings = [shOrigin: 10, main: 200] }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.serial == 42 }

    let setup = await Setup(addresses: [DirectAddress(host: "10.0.0.99", port: 47123)])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    // Simulate a legacy/bare-IP-only HostRelay stored before officialOrigins was known.
    var known = setup.known
    known.relay = HostRelay(id: relayId, urls: [shOrigin], pin: shPin)
    let relays = FakeRelays()
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { _ in throw TransportError.closed })

    let discovered = AccountHost(
      relayId: relayId,
      publicKey: setup.host.key.publicKey,
      name: "Studio",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    #expect(await channel.healDiscoveredRelay(from: discovered, main: main) == true)
    let healed = await channel.host.relay
    #expect(healed?.own == nil)
    #expect(healed?.urls == [main])
    await channel.stop()
  }

  @Test func avoidsDroppedLowRttRelayOnReconnectMovesOffPenalizedRelayAndUpdatesPrefer() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let hkOrigin = "https://hk-1.relay.kettu.test"
    let shOrigin = "https://sh-1.relay.kettu.test"

    func signList(serial: Int, hkPenalty: Int) throws -> JSONValue {
      let payloadObj: JSONValue = [
        "v": 1,
        "serial": .int(serial),
        "issuedAt": 1_763_200_000,
        "regions": [
          [
            "id": "hk-1", "name": "Hong Kong", "url": .string(hkOrigin), "state": "active",
            "penaltyMs": .int(hkPenalty),
          ],
          ["id": "sh-1", "name": "Shanghai", "url": .string(shOrigin), "state": "active", "penaltyMs": 0],
          ["id": "main", "name": "Global", "url": .string(main), "state": "active", "penaltyMs": 0],
        ],
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try signingKey.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      return ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
    }

    let list10 = try signList(serial: 10, hkPenalty: 0)
    let list11 = try signList(serial: 11, hkPenalty: 200)
    let servedList = Mutex(list10)
    let servedETag = Mutex("\"10\"")
    let clock = Mutex(Date(timeIntervalSince1970: 1_763_200_000))

    var serviceTiming = RelayRegionService.Timing()
    serviceTiming.retryGap = 0
    let service = RelayRegionService(
      main: main,
      keys: keys,
      file: nil,
      accessToken: { _ in "access" },
      exchange: { RelayToken(token: "kr1.1", expiresAt: clock.withLock { $0 }.addingTimeInterval(3600)) },
      fetch: { request in
        let url = request.url!
        if url.path == Relay.infoPath {
          let info = Data(
            #"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
          return (info, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        if url.path == Relay.regionsPath {
          let body = try JSONEncoder().encode(servedList.withLock { $0 })
          let etag = servedETag.withLock { $0 }
          return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": etag])!)
        }
        return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
      },
      ping: { endpoint in
        [hkOrigin: 10, shOrigin: 100, main: 120][endpoint.origin]
      },
      timing: serviceTiming,
      now: { clock.withLock { $0 } })
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let setup = await Setup(addresses: [])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let hostRelay = HostRelay(id: relayId, urls: [main, hkOrigin])
    await setup.host.useRelay(hostRelay)
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])

    // Seed host regions: hk-1 (10+10=20ms) and main (120+20=140ms).
    await service.hostRegions(
      setup.known.id,
      message: [
        "type": "relay.regions",
        "list": list10,
        "regions": [["id": "hk-1", "rtt": 10], ["id": "main", "rtt": 20]],
      ])

    let relays = FakeRelays()
    relays.latency.withLock { $0 = .milliseconds(30) }
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")

    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    access.stagger = .milliseconds(50)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: hkOrigin, region: "Hong Kong", own: false))
    try await waitFor { await setup.host.prefers.last?["regions"] == ["hk-1", "sh-1"] }

    // Part 1: Drop the active hk-1 connection while hk-1 is still UP. Immediate 90s cooldown must
    // steer reconnect directly to healthy main instead of re-entering hk-1!
    let openedBeforeDrop = relays.opened.count
    await setup.host.drop()
    try await recorder.until { $0.reaches.last == .relay(origin: main, region: nil, own: false) }
    #expect(relays.opened.dropFirst(openedBeforeDrop).first?.host() == URL(string: main)?.host())

    // Part 2: A second failure on hk-1 within 10m enters 15m repeated-failure cooldown and pushes
    // updated `relay.prefer` excluding hk-1 to the connected host.
    await service.failed(origin: hkOrigin)
    try await waitFor { await setup.host.prefers.last?["regions"] == ["sh-1", "main"] }

    // Part 3: Advance past cooldown, reconnect on hk-1, then deliver list11 with hk-1 penaltyMs=200.
    // comparePaths() must smoothly move off penalized hk-1 onto healthy higher-RTT main!
    clock.withLock { $0 += 16 * 60 }
    await channel.stop()

    let channel2 = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder2 = Recorder(channel2.messages())
    try await recorder2.until { $0.states.last == .connected }
    #expect(recorder2.reaches.last == .relay(origin: hkOrigin, region: "Hong Kong", own: false))

    servedList.withLock { $0 = list11 }
    servedETag.withLock { $0 = "\"11\"" }
    await service.failed()
    try await waitFor { await service.snapshot.serial == 11 }
    #expect(await service.regionPenalty(hkOrigin) == 200)

    await channel2.comparePaths()
    try await recorder2.until { $0.reaches.last == .relay(origin: main, region: nil, own: false) }
    #expect(recorder2.states == [.connecting, .connected])
    await channel2.stop()
  }

  @Test func inactiveServiceNeverLeaksFullAccessTokenToRelay() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let accessCalls = Mutex(0)
    let service = RelayRegionService(
      main: file.regions.main,
      keys: file.keys,
      file: nil,
      accessToken: { _ in
        accessCalls.withLock { $0 += 1 }
        return "full-oauth-access-token"
      },
      exchange: {
        RelayToken(token: "kr1.scoped", expiresAt: Date().addingTimeInterval(3600))
      },
      fetch: { request in
        let data = try JSONEncoder().encode(
          JSONValue.object([
            "relay": "kettu", "protocol": 1, "regions": [],
            "features": ["hosts", "regions", "relay-tokens"],
          ]))
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      })

    // Default `active == false` must never fall back to the full OAuth access token.
    #expect(await service.token(refused: nil) == nil)
    #expect(accessCalls.withLock { $0 } == 0)

    // Once activated, it exchanges and returns the short-lived relay-scoped token.
    await service.setActive(true)
    #expect(await service.token(refused: nil) == "kr1.scoped")
    #expect(accessCalls.withLock { $0 } == 1)

    // Deactivating again clears the relay token and refuses to hand out any token.
    await service.setActive(false)
    #expect(await service.token(refused: nil) == nil)
    #expect(accessCalls.withLock { $0 } == 1)
    _ = relays
  }

  @Test func standaloneActivatedServiceExchangesRelayTokenAndPreservesPinnedRegionalDial() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let regionsFile = FileManager.default.temporaryDirectory.appending(path: "kettu-standalone-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: regionsFile) }

    // Seed persisted verified signed regions on disk from a prior foreground session.
    let prior = relays.service(file: regionsFile)
    await prior.setActive(true)
    await prior.setForeground(true)
    try await waitFor { await prior.snapshot.serial == 42 }
    await prior.setForeground(false)

    // Cold standalone background wake (`foreground == false`, `active: true`) loads persisted
    // regions and activates without starting foreground polling.
    let shOrigin = relays.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    let main = file.regions.main
    let standalone = RelayRegionService(
      main: main,
      keys: file.keys,
      file: regionsFile,
      accessToken: { _ in "full-oauth-access-token" },
      exchange: {
        RelayToken(token: "kr1.bg-scoped", expiresAt: relays.clock.withLock { $0 }.addingTimeInterval(3600))
      },
      fetch: { request in
        let data = try JSONEncoder().encode(
          JSONValue.object([
            "relay": "kettu", "protocol": 1, "regions": [],
            "features": ["hosts", "regions", "relay-tokens"],
          ]))
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      },
      now: { relays.clock.withLock { $0 } },
      preference: .official(id: "sh-1"),
      active: true)

    let setup = await Setup(addresses: [])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let hostRelay = HostRelay(id: relayId, urls: [main, shOrigin])
    await setup.host.useRelay(hostRelay)
    await setup.host.speak(3)

    // Relay server ONLY accepts the short-lived relay-scoped token (rejects full OAuth access token).
    let fakeRelays = FakeRelays()
    fakeRelays.online(relayId, host: setup.host)
    fakeRelays.accept("kr1.bg-scoped")

    var known = setup.known
    known.relay = hostRelay
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await standalone.token(refused: $0) },
      regions: standalone,
      open: fakeRelays.open)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    // Preferred verified pinned regional endpoint was preserved and dialed with its SPKI pin and relay token.
    #expect(recorder.reaches.last == .relay(origin: shOrigin, region: "Shanghai", own: false))
    #expect(fakeRelays.pins.values.contains(shPin))
    await channel.stop()
  }
}
