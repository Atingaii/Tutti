#if DEBUG
  import CryptoKit
  import Foundation
  import KettuKit
  import UIKit
  import UserNotifications

  /// You and its pages on fixtures, for what a test host and a test account cannot make: an account
  /// signed in with its plan and the apps signed in to it, the star card, three computers reached
  /// directly, through a relay region and not at all, the regions with their round trips, iOS's
  /// notifications allowed or off with each computer's choices, and a drafted report. A Debug build
  /// launched with `-KettuGallery you` opens You signed in and `you-signedout` signed out;
  /// `-KettuGalleryPage` opens a page under it by its frame's name, as account, relay or report. Nothing here asks the account service. None of it is
  /// in a Release build.
  enum YouGallery {
    static var name: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["you", "you-signedout"].contains(name) ? name : nil
    }

    static var isOn: Bool { name != nil }
    private static var signedIn: Bool { name == "you" }
    private static var page: String? { UserDefaults.standard.string(forKey: "KettuGalleryPage") }

    private static let jp = "https://jp.relay.example"
    private static let hk = "https://hk.relay.example"

    /// Each computer with its signing key, so the notification state it answers checks out.
    private static let keys = (0..<3).map { _ in Curve25519.Signing.PrivateKey().publicKey.rawRepresentation }
    private static let ids = keys.map { Relay.hostId(publicKey: $0) }

    static func hosts() -> [HostModel] {
      let base = ComputersGallery.answers()
      return [
        HostModel(
          info: HostInfo(id: ids[0], name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: Channel(
            base: base, answers: answers(star: true), state: .connected,
            reach: .direct(DirectAddress(host: "192.168.1.8", port: 51760)))),
        HostModel(
          info: HostInfo(id: ids[1], name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: Channel(
            base: base, answers: answers(star: false), state: signedIn ? .connected : .unreachable,
            reach: signedIn ? .relay(origin: jp, region: "jp", own: false) : .missed(relay: .signedOut))),
        HostModel(
          info: HostInfo(id: ids[2], name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.3"),
          channel: Channel(
            base: base, answers: [:], state: .hostOffline(since: Date(timeIntervalSinceNow: -20 * 3600)), reach: nil)),
      ]
    }

    /// Sets the account, the regions, the notifications and the star card, then opens You and the
    /// page named.
    @MainActor static func stage(_ app: AppModel) {
      let now = Date.now
      if signedIn {
        app.account.showGallery(account(), clients: clients(now))
      } else {
        app.account.showGallery(nil, clients: [])
      }
      var snapshot = RelayRegionService.Snapshot()
      let main = app.account.services.relay
      snapshot.regions = [
        ListedRegion(id: "jp", name: "Tokyo", origin: jp), ListedRegion(id: "hk", name: "Hong Kong", origin: hk),
        ListedRegion(id: "main", name: "Main relay", origin: main),
      ]
      snapshot.names = [jp: "Tokyo", hk: "Hong Kong"]
      snapshot.idsByOrigin = [jp: "jp", hk: "hk", main: "main"]
      snapshot.officialOrigins = [jp, hk, main]
      snapshot.roundTrips = [jp: 48, hk: 61, main: 142]
      snapshot.serial = 7
      app.account.regionStatus.showGallery(snapshot)
      let denied = page == "notifications-off" || !signedIn
      NotificationsModel.shared.showGallery(
        authorization: denied ? .denied : .authorized,
        states: [
          ids[0]: state(0, routines: true, updates: false, planLimits: true, tasks: true, muted: true),
          ids[1]: state(1, turnEnded: false),
          ids[2]: state(2, turnEnded: false),
        ].compactMapValues { $0 })
      app.star.galleryShown = signedIn
      app.open(.settings)
      switch page {
      case "account": app.open(.you(.account))
      case "notifications", "notifications-off": app.open(.you(.notifications))
      case "notifications-computer":
        app.open(.you(.notifications))
        app.open(.hostNotifications(ids[0]))
      case "relay": app.open(.you(.connection))
      case "lock": app.open(.you(.lock))
      case "input": app.open(.you(.input))
      case "appearance": app.open(.you(.appearance))
      case "appicon": app.open(.you(.appIcon))
      case "storage": app.open(.you(.storage))
      case "help": app.open(.you(.help))
      case "whatsnew": app.open(.you(.whatsNew))
      case "about": app.open(.you(.about))
      case "acknowledgements":
        app.open(.you(.about))
        app.open(.you(.acknowledgements))
      case "report":
        app.open(.you(.help))
        app.open(.phoneReport(crash: false))
      default: break
      }
      if UserDefaults.standard.bool(forKey: "KettuGalleryEnd") {
        Task {
          try? await Task.sleep(for: .seconds(2.5))
          scrollToEnd()
        }
      }
    }

    /// With `-KettuGalleryEnd YES`, the page in front scrolls to its end, for a picture of it.
    @MainActor private static func scrollToEnd() {
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
      func scrollViews(in view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
      }
      let tallest = windows.flatMap { scrollViews(in: $0) }
        .filter { $0.window != nil && $0.bounds.height > 300 }
        .max { $0.contentSize.height < $1.contentSize.height }
      guard let tallest else { return }
      let end = tallest.contentSize.height - tallest.bounds.height + tallest.adjustedContentInset.bottom
      tallest.setContentOffset(CGPoint(x: 0, y: max(end, -tallest.adjustedContentInset.top)), animated: false)
    }

    // MARK: Fixtures

    static func account() -> SignedInAccount? {
      let plan = try? JSONDecoder().decode(
        AccountPlan.self, from: Data(#"{"id":"free","name":"Free","maxDevices":5,"storageBytes":1073741824}"#.utf8))
      let usage = try? JSONDecoder().decode(
        AccountUsage.self, from: Data(#"{"devices":3,"storageBytes":214748365}"#.utf8))
      return SignedInAccount(
        profile: AccountProfile(id: "gallery", email: "sam@example.com", name: "Sam Rivera", avatarURL: nil),
        subscription: "free", plan: plan, usage: usage)
    }

    static func clients(_ now: Date) -> [AccountClient] {
      let day: TimeInterval = 86_400
      let eighth = Calendar.current.date(byAdding: .day, value: -15, to: now) ?? now
      return [
        AccountClient(
          id: "c1", kind: .ios, name: "Sam's iPhone", os: "iOS 26.1", version: "0.0.9", lastUsedAt: now, current: true),
        AccountClient(
          id: "c2", kind: .ios, name: "iPad Pro", os: "iPadOS 26.1", version: "0.0.9",
          lastUsedAt: now.addingTimeInterval(-3 * 3600), current: false),
        AccountClient(
          id: "c3", kind: .desktop, name: "MacBook Pro", os: "macOS", version: "0.2.4", lastUsedAt: now, current: false),
        AccountClient(
          id: "c4", kind: .daemon, name: "build-box", os: "Linux", version: "0.2.4", lastUsedAt: now, current: false),
        AccountClient(
          id: "c5", kind: .desktop, name: "Studio PC", os: "Windows", version: "0.2.3",
          lastUsedAt: now.addingTimeInterval(-day), current: false),
        AccountClient(
          id: "c6", kind: .web, name: "Chrome on Windows", os: "Windows", version: nil, lastUsedAt: eighth,
          current: false),
      ]
    }

    /// A computer's notification state as it would answer, signed with its own key.
    private static func state(
      _ index: Int, turnEnded: Bool = true, routines: Bool = false, updates: Bool? = nil, planLimits: Bool? = nil,
      tasks: Bool? = nil, muted: Bool = false
    ) -> NotificationsState? {
      var choices: JSONObject = [
        "permission": true, "turnEnded": .bool(turnEnded), "errors": true, "routines": .bool(routines),
        "onlyAway": true, "details": true,
        "muted": muted
          ? ["b49e9849-de05-4b5a-a636-cbaaba2c2417", "017fd521-091f-49ac-af5f-00a1b5b26ba2"] : [],
      ]
      if let updates { choices["updates"] = .bool(updates) }
      if let planLimits { choices["planLimits"] = .bool(planLimits) }
      if let tasks { choices["tasks"] = .bool(tasks) }
      let key = keys[index].base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
      return NotificationsState(
        json: [
          "choices": .object(choices),
          "target": ["apns": true, "activityStart": true, "activityUpdate": true], "signedIn": true,
          "host": ["id": .string(ids[index]), "key": .string(key)],
        ])
    }

    /// What every gallery computer answers beyond the base fixtures: its routines, whether its
    /// GitHub CLI can star, and a drafted report.
    private static func answers(star: Bool) -> [String: JSONValue] {
      let routines: [JSONValue] = ["Morning triage", "Dependency check", "Nightly tests", "Weekly notes"].enumerated()
        .map { index, name in
          [
            "id": .string("r\(index)"), "name": .string(name), "prompt": "Check what changed.",
            "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker", "options": [],
            "trigger": [
              "kind": "schedule", "schedule": ["kind": "weekly", "days": [1, 2, 3, 4, 5], "time": "09:00"],
            ],
            "scope": ["level": "read", "web": false], "timeLimitMinutes": 60, "enabled": true, "createdAt": 0,
            "updatedAt": 0, "checkedThrough": 0, "state": "on", "nextRunAt": nil, "pause": nil, "activeRun": nil,
            "lastRun": nil, "unseen": ["failed": 0, "ended": 0], "sessions": 3,
          ]
        }
      return [
        "routines.list": ["routines": star ? .array(routines) : [], "problem": nil],
        "star.state": ["gh": .bool(star), "starred": false],
        "themes.get": themes,
        "agents.draftReport": [
          "draft":
            "I allowed `pnpm test` from the notification, but the session kept showing the request until I opened it again. I expected the thread to carry on right away.",
          "agent": "Claude Code",
        ],
      ]
    }

    /// Two installed themes: a light one with options to adjust, and one that is dark only.
    private static let themes: JSONValue = {
      let choice = { (value: String, label: String, swatch: String) -> JSONValue in
        [
          "value": .string(value), "label": .string(label), "swatch": .string(swatch),
          "patch": ["light": ["colors": ["attention": .string(swatch)]]],
        ]
      }
      let paper: JSONValue = [
        "kettuTheme": 2, "name": "Paper", "author": "Kettu", "version": "1.0.0",
        "light": ["colors": ["bg-app": "#f7f1e6", "attention": "#b4622a", "text-primary": "#3b3026"]],
        "dark": ["colors": ["bg-app": "#231e18", "attention": "#d98a4e", "text-primary": "#f3ead9"]],
        "tokens": ["radius-md": "8px"],
        "options": [
          [
            "id": "accent", "type": "choice", "label": "Accent", "default": "clay",
            "choices": .array([
              choice("clay", "Clay", "#b4622a"), choice("blue", "Blue", "#0a66e8"), choice("green", "Green", "#1f8f5a"),
              choice("violet", "Violet", "#7c4dff"),
            ]),
          ],
          [
            "id": "corners", "type": "range", "label": "Corner radius", "default": 8, "min": 0, "max": 16, "step": 2,
            "unit": "px", "target": "tokens.radius-card",
          ],
          [
            "id": "rounded", "type": "toggle", "label": "Rounder messages", "default": false,
            "whenTrue": ["tokens": ["radius-md": "14px"]],
          ],
          [
            "id": "glass", "type": "range", "label": "Window opacity", "default": 0.9, "min": 0.5, "max": 1.0,
            "step": 0.05, "target": "window.opacity",
          ],
        ],
      ]
      let night: JSONValue = [
        "kettuTheme": 1, "name": "Night harbor", "author": "Kettu", "version": "1.0.0",
        "dark": ["colors": ["bg-app": "#141821", "attention": "#7b9cff", "text-primary": "#e8ecf5"]],
      ]
      return [
        "installed": [
          ["id": "paper", "theme": paper, "assets": []], ["id": "night-harbor", "theme": night, "assets": []],
        ], "failed": [], "failedPlugins": [],
      ]
    }()

    // MARK: The channel

    /// A computer's fixture answers: its own first, then the base fixtures, with the state and the
    /// route it was reached by.
    final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let answers: [String: JSONValue]
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(base: [String: JSONValue], answers: [String: JSONValue], state: ConnectionState, reach: HostReach?) {
        self.base = base
        self.answers = answers
        let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        self.stream = stream
        self.events = events
        if let reach { events.yield(.reach(reach)) }
        events.yield(.state(state))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        if let answer = answers[method] ?? base[method] { return answer }
        throw HostRequestError(code: "unknown_method", message: method)
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }
    }
  }
#endif
