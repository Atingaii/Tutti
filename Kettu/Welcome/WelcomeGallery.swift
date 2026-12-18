#if DEBUG
  import CryptoKit
  import Foundation
  import KettuKit

  /// The first run's account steps on fixtures, which a test account cannot make: signed in, with
  /// four computers on the account, one paired, one showing its code, one with remote access off
  /// and one offline, and the paired computers' notification choices. A Debug build launched with `-KettuGallery welcome`,
  /// `-onboardingSteps welcome,choose,computers` and `-onboardingWay account` opens on the
  /// computers; with `-KettuGalleryPage notifications` both are paired, for the step after it.
  /// Nothing here asks the account service or a relay.
  enum WelcomeGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "welcome" }

    private static let keys = (0..<2).map { _ in Curve25519.Signing.PrivateKey().publicKey.rawRepresentation }
    private static let ids = keys.map { Relay.hostId(publicKey: $0) }

    /// The computers paired already: build-box, and MacBook Pro too once the notifications step
    /// shows.
    static func hosts() -> [HostModel] {
      let base = ComputersGallery.answers()
      let notifications = UserDefaults.standard.string(forKey: "KettuGalleryPage") == "notifications"
      let paired = [
        HostModel(
          info: HostInfo(id: ids[0], name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: Channel(base: base)),
        HostModel(
          info: HostInfo(id: ids[1], name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: Channel(base: base)),
      ]
      return notifications ? paired : [paired[0]]
    }

    /// The account and the paired computers' notification choices.
    @MainActor static func stage(_ app: AppModel) {
      let now = Date.now
      let account = SignedInAccount(
        profile: AccountProfile(id: "gallery", email: "sam@example.com", name: "Sam Rivera", avatarURL: nil),
        subscription: "free", plan: nil, usage: nil)
      app.account.showGallery(
        account,
        clients: [
          AccountClient(
            id: "c1", kind: .daemon, name: "build-box", os: "Linux", version: "0.2.4", lastUsedAt: now, current: false),
          AccountClient(
            id: "c2", kind: .desktop, name: "MacBook Pro", os: "macOS", version: "0.2.4", lastUsedAt: now,
            current: false),
          AccountClient(
            id: "c3", kind: .desktop, name: "Studio PC", os: "Windows", version: "0.2.3",
            lastUsedAt: now.addingTimeInterval(-86_400), current: false),
          AccountClient(
            id: "c4", kind: .desktop, name: "Office iMac", os: "macOS", version: "0.2.4",
            lastUsedAt: now.addingTimeInterval(-60), current: false),
        ])
      NotificationsModel.shared.showGallery(
        authorization: .notDetermined,
        states: Dictionary(
          uniqueKeysWithValues: (0..<2).compactMap { index in
            state(index).map { (app.hosts.count > index ? app.hosts[index].id : ids[index], $0) }
          }))
    }

    /// The account's computers the relay lists, and the one showing its code.
    static let listed = [
      AccountHost(relayId: "macbook", publicKey: Data(count: 32), name: "MacBook Pro", platform: "darwin", relays: [])
    ]
    static let code = "482913"

    /// A paired computer that pushes, answering the base fixtures.
    private final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(base: [String: JSONValue]) {
        self.base = base
        let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        self.stream = stream
        self.events = events
        events.yield(.features([Push.feature]))
        events.yield(.state(.connected))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        if let answer = base[method] { return answer }
        throw HostRequestError(code: "unknown_method", message: method)
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }
    }

    private static func state(_ index: Int) -> NotificationsState? {
      let key = keys[index].base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
      return NotificationsState(
        json: [
          "choices": [
            "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true,
            "details": true, "muted": [],
          ],
          "target": ["apns": true, "activityStart": true, "activityUpdate": true], "signedIn": true,
          "host": ["id": .string(ids[index]), "key": .string(key)],
        ])
    }
  }
#endif
