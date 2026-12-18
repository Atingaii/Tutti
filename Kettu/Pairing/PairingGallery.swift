#if DEBUG
  import CryptoKit
  import Foundation
  import KettuKit

  /// Pairing within the account on fixtures, for states a test account cannot make at will. A
  /// Debug build launched with `-KettuGallery pairing` signs in as Sam with two computers of the
  /// account and two of another, and opens `-KettuGalleryPage`: `computers` (the default, with
  /// the folded row), `other-list`, `other` (a computer of another account), `add` (every state of
  /// the account's computers), `connect` (several at once), `request`, `confirmed` and `group` (a
  /// request to answer), `joined` (the notice) or `scan` (a code of another account's computer).
  /// Nothing here asks the account service or a relay.
  enum PairingGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "pairing" }
    static var page: String { UserDefaults.standard.string(forKey: "KettuGalleryPage") ?? "computers" }

    private static let account = "gallery"
    private static let keys = (0..<6).map { _ in Curve25519.Signing.PrivateKey().publicKey.rawRepresentation }
    private static let relayIds = keys.map { Relay.hostId(publicKey: $0) }

    /// The computers this iPhone has: two of the account, one another account's, and one that
    /// turned this account away.
    static let known = [
      host(0, "MacBook Pro", "darwin", account: account),
      host(1, "build-box", "linux", account: account),
      host(2, "Studio PC", "win32", account: "acct-work"),
      host(3, "Old iMac", "darwin", account: nil, refused: account),
    ]

    private static func host(_ index: Int, _ name: String, _ platform: String, account: String?, refused: String? = nil)
      -> KnownHost
    {
      var host = KnownHost(
        name: name, publicKey: keys[index], addresses: [], platform: platform, version: "0.2.4",
        relay: HostRelay(id: relayIds[index], urls: ["https://relay.kettu.sh"]))
      host.account = account
      host.refusedAccount = refused
      return host
    }

    /// Two computers the relay offers to connect to, and one this iPhone has.
    static let listed = [
      AccountHost(relayId: relayIds[4], publicKey: keys[4], name: "Mac Studio", platform: "darwin", relays: []),
      AccountHost(relayId: relayIds[5], publicKey: keys[5], name: "Office mini", platform: "darwin", relays: []),
      AccountHost(relayId: relayIds[0], publicKey: keys[0], name: "MacBook Pro", platform: "darwin", relays: []),
    ]

    static func hosts() -> [HostModel] {
      let answers = ComputersGallery.answers()
      return known.map { known in
        let model = HostModel(info: known.info, channel: FixtureChannel(answers: answers, offline: false))
        model.remember(known)
        return model
      }
    }

    @MainActor static func stage(_ app: AppModel) {
      let now = Date.now
      let signedIn = SignedInAccount(
        profile: AccountProfile(id: account, email: "sam@example.com", name: "Sam Rivera", avatarURL: nil),
        subscription: "free", plan: nil, usage: nil)
      func client(_ id: String, _ kind: AccountClient.Kind, _ name: String, _ os: String, ago: TimeInterval)
        -> AccountClient
      {
        AccountClient(
          id: id, kind: kind, name: name, os: os, version: "0.2.4", lastUsedAt: now.addingTimeInterval(-ago),
          current: false)
      }
      app.account.showGallery(
        signedIn,
        clients: [
          client("c1", .desktop, "MacBook Pro", "macOS", ago: 0),
          client("c2", .daemon, "build-box", "Linux", ago: 30),
          client("c3", .desktop, "Mac Studio", "macOS", ago: 0),
          client("c4", .desktop, "Office mini", "macOS", ago: 10),
          client("c5", .desktop, "Gaming PC", "Windows", ago: 60),
          client("c6", .desktop, "Old laptop", "macOS", ago: 3 * 86_400),
        ])
      let hosts = app.hosts
      switch page {
      case "other-list":
        app.open(.hosts)
        app.open(.otherAccountHosts)
      case "other":
        app.open(.hosts)
        app.open(.host(known[2].id))
      case "add", "connect":
        app.open(.hosts)
        app.open(.addComputer)
      case "request", "confirmed":
        app.open(.hosts)
        app.pairingRequests.showGallery([waiting(on: hosts[0], confirmed: page == "confirmed")])
      case "group":
        app.open(.hosts)
        let group = PairGroup(hosts: [relayIds[0], relayIds[1]])
        app.pairingRequests.showGallery(
          hosts.prefix(2).enumerated().map { index, host in
            waiting(on: host, confirmed: true, id: index + 1, group: group)
          })
      case "joined":
        app.open(.hosts)
        app.pairingRequests.receive(
          .deviceJoined(JoinedDevice(id: "0f6e1ad3", name: "Sam's iPad", platform: "iPadOS 26.1", via: .account)),
          from: hosts[0])
      case "scan":
        app.pairing = PairingStart()
      default:
        app.open(.hosts)
      }
    }

    /// Sam's iPad asking to join a computer, with two minutes left.
    private static func waiting(on host: HostModel, confirmed: Bool, id: Int = 1, group: PairGroup? = nil)
      -> PairingRequests.Waiting
    {
      let now = Date.now.timeIntervalSince1970 * 1000
      let device: JSONValue = [
        "name": "Sam's iPad", "model": "iPad Pro", "kind": "ios", "platform": "iPadOS 26.1", "known": false,
      ]
      let transcript = transcript(id)
      let confirm = DiscoveryConfirm(
        device: (try? device.decode(as: PairingRequest.self))!, code: transcript.code, startedAt: now - 20_000,
        expiresAt: now + 100_000, deviceConfirmed: confirmed, transcript: transcript, group: group)
      return PairingRequests.Waiting(hostId: host.id, requestId: id, confirm: confirm)
    }

    private static func transcript(_ seed: Int) -> DiscoveryTranscript {
      func bytes(_ offset: Int) -> Data { Data(repeating: UInt8(seed * 16 + offset), count: 32) }
      return DiscoveryTranscript(handshakeHash: bytes(1), hostNonce: bytes(2), deviceNonce: bytes(3))
    }

    /// Connecting Mac Studio and Office mini at once: one compared, one waiting to be added.
    @MainActor static func group(_ app: AppModel) -> GroupPairingModel? {
      GroupPairingModel(
        gallery: Array(listed.prefix(2)), app: app,
        steps: [.compare(code: transcript(1).code, matched: false), .compare(code: transcript(2).code, matched: true)],
        transcripts: [transcript(1), transcript(2)])
    }
  }
#endif
