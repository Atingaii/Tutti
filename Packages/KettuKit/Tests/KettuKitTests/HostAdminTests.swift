import Foundation
import Synchronization
import Testing

@testable import KettuKit

// The owner's host-level calls as the host's parent reads them (`src/main/host-admin.ts` and
// `src/shared/settings.ts`), and its results and events as it writes them.

/// Answers each request with the result given for its method, and keeps what was asked.
private final class RecordingChannel: HostChannel {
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

private let device: JSONValue = [
  "id": "0123456789abcdef0123456789abcdef", "publicKey": "AAAA", "name": "Amigoer's iPad", "kind": "ios",
  "platform": "iPadOS 26.1", "model": "iPad Pro", "addedAt": 1_762_000_000_000, "lastConnectedAt": nil,
]

private let settings: JSONValue = [
  "general": ["sessionTitles": true],
  "agents": ["claude-code": ["binaryPath": "/opt/homebrew/bin/claude", "hidden": true]],
  "addedAgents": [["id": "claude-code~work", "name": "Work", "configDir": "/Users/a/.kettu/work", "created": true]],
  "disabledAgents": ["codex"],
  "proxy": ["mode": "custom", "url": "http://proxy:8080", "noProxy": "localhost"],
  "terminal": [:],
  "git": ["backgroundFetch": false],
  "mcp": ["kettu": ["off": []]],
  "startModes": ["claude-code": "acceptEdits"],
  "updates": ["automatic": "download"],
  "usage": ["fromComputer": true],
  "remote": [
    "enabled": true, "name": nil, "direct": ["enabled": true, "port": 51760, "addresses": []], "terminal": false,
    "relay": true,
  ],
]

@Suite struct HostAdminRequests {
  @Test func patchesOnlyTheHostsKeysInTheShapesTheHostMerges() async throws {
    let channel = RecordingChannel(["settings.update": settings])
    let client = HostClient(channel: channel)
    let patch = HostSettingsPatch()
      .sessionTitles(false)
      .startMode("claude-code", "plan")
      .startMode("codex", nil)
      .disabledAgents(["opencode"])
      .directPort(47_000)
      .directAddresses([DirectAddress(host: "home.example.net", port: 7443)])
      .terminal(true)
      .proxy(.environment)
    let updated = try await client.updateHostSettings(patch)
    #expect(updated.startModes == ["claude-code": "acceptEdits"])
    let expected: JSONValue = [
      "patch": [
        "general": ["sessionTitles": false],
        "startModes": ["claude-code": "plan", "codex": nil],
        "disabledAgents": ["opencode"],
        "remote": [
          "direct": ["port": 47_000, "addresses": [["host": "home.example.net", "port": 7443]]], "terminal": true,
        ],
        "proxy": ["mode": "environment"],
      ]
    ]
    #expect(channel.requests.map(\.method) == ["settings.update"])
    #expect(channel.requests.first?.params == expected)
  }

  @Test func namesThePairingAndTheDeviceAsTheHostChecksThem() async throws {
    let channel = RecordingChannel(["remote.pair": 7, "remote.removeDevice": "not_removed"])
    let client = HostClient(channel: channel)
    #expect(try await client.openPairing() == 7)
    try await client.answerPairing(7, add: true, name: "Amigoer's iPad")
    try await client.closePairing(7)
    await #expect(throws: HostRequestError(code: "not_removed", message: "not_removed")) {
      try await client.removeDevice("0123456789abcdef0123456789abcdef")
    }
    #expect(
      channel.requests.map(\.params) == [
        .null, ["codeId": 7, "add": true, "name": "Amigoer's iPad"], ["codeId": 7],
        ["id": "0123456789abcdef0123456789abcdef"],
      ])
  }

  @Test func asksForAReportTheHostParses() async throws {
    let zip = Data("PK".utf8)
    let channel = RecordingChannel([
      "host.report": [
        "ok": true, "zip": .string(zip.base64EncodedString()), "files": [["path": "logs/main.log", "size": 12]],
        "size": 2, "ref": "r1",
      ],
      "host.submitReport": ["ok": false, "reason": "signed_out"],
    ])
    let client = HostClient(channel: channel)
    let report = try await client.buildReport(description: "It froze", range: .twoDays, extras: [.titles])
    #expect(report.zip == zip && report.ref == "r1" && report.files.map(\.path) == ["logs/main.log"])
    #expect(
      channel.requests.first?.params == [
        "request": [
          "description": "It froze", "range": ["kind": "twoDays"], "extras": ["titles"], "context": nil,
        ]
      ])
    await #expect(throws: ReportNotSubmitted(reason: "signed_out")) { try await client.submitReport("r1") }
  }

  @Test func readsAndWritesAClaudeAgentsSettingsAsTheAgentHostTakesThem() async throws {
    let channel = RecordingChannel([
      "agents.claudeSettings": [
        "defaultWindow": 400_000,
        "compact": [
          ["model": "claude-opus-4-1", "name": "Opus", "window": nil],
          ["model": "claude-haiku-4", "name": nil, "window": 200_000],
        ],
        "promptCacheTtl": nil,
      ]
    ])
    let client = HostClient(channel: channel)
    let read = try await client.claudeSettings("claude-code~work")
    #expect(read.defaultWindow == 400_000 && read.promptCacheTtl == nil)
    #expect(read.compact.map(\.window) == [nil, 200_000] && read.compact.map(\.name) == ["Opus", nil])
    try await client.setClaudeSetting("claude-code~work", .autoCompactWindow(model: nil, tokens: nil))
    try await client.setClaudeSetting("claude-code~work", .autoCompactWindow(model: "claude-haiku-4", tokens: 300_000))
    try await client.setClaudeSetting("claude-code~work", .promptCacheTtl("1h"))
    #expect(
      channel.requests.map(\.params) == [
        ["agentId": "claude-code~work"],
        ["agentId": "claude-code~work", "change": ["setting": "autoCompactWindow", "model": nil, "value": nil]],
        [
          "agentId": "claude-code~work",
          "change": ["setting": "autoCompactWindow", "model": "claude-haiku-4", "value": 300_000],
        ],
        ["agentId": "claude-code~work", "change": ["setting": "promptCacheTtl", "value": "1h"]],
      ])
  }
}

@Suite struct HostAdminResults {
  @Test func readsTheSettingsPart() throws {
    let part = try settings.decode(as: HostSettings.self)
    #expect(part.proxy == .custom(url: "http://proxy:8080", noProxy: "localhost"))
    #expect(part.agents["claude-code"]?.binaryPath == "/opt/homebrew/bin/claude")
    #expect(part.addedAgents.first?.created == true)
    #expect(part.remote.direct.port == 51760 && part.remote.name == nil)
    #expect(part.remote.direct.web == nil && !part.remote.direct.webEnabled)
    #expect(part.terminal.shellPath == nil)

    let withWebOn = try JSONValue.object(["enabled": true, "port": 51760, "addresses": [], "web": true])
      .decode(as: HostSettings.Remote.Direct.self)
    #expect(withWebOn.web == true && withWebOn.webEnabled)

    let withWebOff = try JSONValue.object(["enabled": true, "port": 51760, "addresses": [], "web": false])
      .decode(as: HostSettings.Remote.Direct.self)
    #expect(withWebOff.web == false && !withWebOff.webEnabled)
  }

  @Test func readsRemoteAccessWithItsRoutes() throws {
    let statusJSON: JSONValue = [
      "state": "on", "hostName": "MacBook Pro", "systemName": "Amigoer's MacBook Pro", "devices": [device],
      "online": ["0123456789abcdef0123456789abcdef"], "plainTextKey": false,
      "direct": ["state": "listening", "port": 51760, "addresses": [["host": "192.168.1.20", "port": 51760]]],
      "relay": [
        "state": "on",
        "relays": [
          ["id": "hk", "url": "wss://hk.relay", "connection": ["state": "connected"]],
          ["id": "fra", "url": "wss://fra.relay", "connection": ["state": "retrying", "error": "unreachable"]],
        ],
      ],
    ]
    let status = try statusJSON.decode(as: RemoteAccessStatus.self)
    #expect(status.devices.first?.lastConnectedAt == nil)
    #expect(status.direct == .listening(port: 51760, addresses: [DirectAddress(host: "192.168.1.20", port: 51760)]))
    #expect(status.relay?.summary == "connected")
    guard case .on(let relays) = status.relay else { Issue.record("no relays"); return }
    #expect(relays.last?.connection == RelayLink(state: "retrying", error: "unreachable"))

    let olderJSON: JSONValue = [
      "state": "failed", "hostName": "dev-box", "devices": [], "online": [],
      "direct": ["state": "failed", "port": 22, "reason": "not_permitted"],
    ]
    let older = try olderJSON.decode(as: RemoteAccessStatus.self)
    #expect(older.relay == nil && older.direct == .failed(port: 22, reason: "not_permitted"))
  }

  @Test func marksTheDevicesOfAnotherAccount() throws {
    guard case .object(var other) = device else {
      Issue.record("The device is not an object")
      return
    }
    other["account"] = "acct-2"
    var same = other
    same["account"] = "acct-1"
    let json: JSONValue = [
      "state": "on", "hostName": "MacBook Pro", "systemName": "MacBook Pro",
      "devices": [device, .object(other), .object(same)],
      "online": [], "direct": ["state": "off"], "account": "acct-1",
    ]
    let status = try json.decode(as: RemoteAccessStatus.self)
    #expect(status.account == "acct-1")
    #expect(status.devices.map(status.isOtherAccount) == [false, true, false])
    // A host signed in to no account lets every device in.
    var signedOut = status
    signedOut.account = nil
    #expect(!signedOut.devices.contains(where: signedOut.isOtherAccount))
  }

  @Test func readsTheEventsOnlyItsOwnDevicesHear() {
    let confirm = HostAdminEvent(json: [
      "type": "remote.pairing",
      "event": [
        "codeId": 3,
        "pairing": [
          "state": "confirm",
          "device": ["name": "iPad", "model": "iPad Pro", "kind": "ios", "platform": "iPadOS 26.1", "known": false],
        ],
      ],
    ])
    #expect(
      confirm
        == .pairing(
          codeId: 3,
          .confirm(
            PairingRequest(name: "iPad", model: "iPad Pro", kind: "ios", platform: "iPadOS 26.1", known: false),
            code: nil)))
    let confirmWithCode = HostAdminEvent(json: [
      "type": "remote.pairing",
      "event": [
        "codeId": 4,
        "pairing": [
          "state": "confirm",
          "device": ["name": "iPad", "model": "iPad Pro", "kind": "ios", "platform": "iPadOS 26.1", "known": false],
          "code": "098632",
        ],
      ],
    ])
    #expect(
      confirmWithCode
        == .pairing(
          codeId: 4,
          .confirm(
            PairingRequest(name: "iPad", model: "iPad Pro", kind: "ios", platform: "iPadOS 26.1", known: false),
            code: "098632")))
    let confirmWithMalformedCode = HostAdminEvent(json: [
      "type": "remote.pairing",
      "event": [
        "codeId": 5,
        "pairing": [
          "state": "confirm",
          "device": ["name": "iPad", "model": "iPad Pro", "kind": "ios", "platform": "iPadOS 26.1", "known": false],
          "code": "abc",
        ],
      ],
    ])
    #expect(
      confirmWithMalformedCode
        == .pairing(
          codeId: 5,
          .confirm(
            PairingRequest(name: "iPad", model: "iPad Pro", kind: "ios", platform: "iPadOS 26.1", known: false),
            code: nil)))
    #expect(
      HostAdminEvent(json: [
        "type": "remote.pairing", "event": ["codeId": 3, "pairing": ["state": "void", "reason": "expired"]],
      ])
        == .pairing(codeId: 3, .void(reason: "expired")))
    let ready = HostAdminEvent(json: [
      "type": "updates.changed",
      "status": [
        "state": ["kind": "ready", "version": "0.3.1", "notes": ["en": ["Long sessions open faster"]]],
        "mode": "install", "readOnly": false, "current": "0.3.0", "updatedFrom": nil, "dismissed": nil,
      ],
    ])
    #expect(
      ready
        == .updatesChanged(
          HostUpdateStatus(
            state: .ready(version: "0.3.1", notes: ["en": ["Long sessions open faster"]]), current: "0.3.0",
            mode: "install")))
    #expect(HostAdminEvent(json: ["type": "attention", "attention": [:]]) == nil)
  }
}

// A host's settings pages beyond the settings file: sharing with the owner's Cloudflare account,
// artifacts' page permissions, usage's logs, the devices agents may always use and the session
// list, as `src/main/host-admin.ts` and the agent host's `HostContract` take and answer them.

private let sharingStatus: JSONValue = [
  "kettu": ["account": ["email": "a@example.com"], "storage": ["used": 1_048_576, "limit": 1_073_741_824]],
  "cloudflare": ["accountId": "0123456789abcdef0123456789abcdef", "subdomain": "example", "plainText": true],
  "published": [
    [
      "id": "art_1", "url": "https://k3x9.kettu.page/", "version": 4, "publishedAt": 1_762_000_000_000,
      "target": "kettu", "otherAccount": false, "accountEmail": nil, "access": "private", "code": nil,
      "codeLocked": false,
    ]
  ],
  "auto": ["enabled": true, "notice": false, "blocked": []],
]

@Suite struct HostSettingsPagesRequests {
  @Test func sendsACloudflareTokenOnlyInTheConnectRequest() async throws {
    let token = "cfut_secret-token-0123456789"
    let channel = RecordingChannel(["sharing.connect": ["status": sharingStatus]])
    let client = HostClient(channel: channel)
    guard case .connected(let status) = try await client.connectCloudflare(token: token) else {
      Issue.record("not connected")
      return
    }
    #expect(status.cloudflare?.plainText == true && status.cloudflare?.subdomain == "example")
    #expect(channel.requests.map(\.method) == ["sharing.connect"])
    #expect(channel.requests.first?.params == ["token": .string(token), "accountId": nil])
    // Nothing on the device keeps the token once the host has it.
    let kept = UserDefaults.standard.dictionaryRepresentation().values.compactMap { $0 as? String }
    #expect(!kept.contains { $0.contains(token) })
  }

  @Test func readsTheAccountsATokenReachesAndWhyAConnectFailed() async throws {
    let several = HostClient(
      channel: RecordingChannel([
        "sharing.connect": [
          "accounts": [
            ["id": "0123456789abcdef0123456789abcdef", "name": "Personal", "subdomain": "example"],
            ["id": "fedcba9876543210fedcba9876543210", "name": "Work", "subdomain": nil],
          ]
        ]
      ]))
    #expect(
      try await several.connectCloudflare(token: "cfut_x", accountId: nil)
        == .choose([
          CloudflareAccountChoice(id: "0123456789abcdef0123456789abcdef", name: "Personal", subdomain: "example"),
          CloudflareAccountChoice(id: "fedcba9876543210fedcba9876543210", name: "Work", subdomain: nil),
        ]))
    let refused = HostClient(
      channel: RecordingChannel(["sharing.connect": ["failed": "invalid_token", "message": nil]]))
    await #expect(throws: SharingFailure(reason: "invalid_token", message: nil)) {
      try await refused.connectCloudflare(token: "cfut_x", accountId: "0123456789abcdef0123456789abcdef")
    }
    #expect(HostClient.isCloudflareToken("cfut_abc-123"))
    #expect(!HostClient.isCloudflareToken("has space"))
    #expect(!HostClient.isCloudflareToken(""))
    #expect(!HostClient.isCloudflareToken(String(repeating: "a", count: 257)))
  }

  @Test func removesAndRefreshesWithTheStatusTheHostAnswers() async throws {
    let channel = RecordingChannel(["sharing.remove": sharingStatus, "sharing.refresh": sharingStatus])
    let client = HostClient(channel: channel)
    #expect(try await client.removeCloudflare().published.map(\.id) == ["art_1"])
    #expect(try await client.refreshSharing().kettu.storage?.limit == 1_073_741_824)
    #expect(channel.requests.map(\.method) == ["sharing.remove", "sharing.refresh"])
    #expect(channel.requests.map(\.params) == [.null, .null])
  }

  @Test func listsAndRevokesPagePermissions() async throws {
    let channel = RecordingChannel([
      "artifacts.consents": [
        [
          "artifactId": "art_1", "title": "Streak explorer", "project": "/Users/a/habit-tracker",
          "capabilities": ["files", "sample"], "agent": "Claude Code",
        ],
        ["artifactId": "art_2", "title": "Notes", "project": "", "capabilities": ["files"], "agent": nil],
        ["title": "Unreadable"],
      ]
    ])
    let client = HostClient(channel: channel)
    let consents = try await client.artifactConsents()
    #expect(consents.map(\.id) == ["art_1", "art_2"])
    #expect(consents.first?.capabilities == [.files, .sample] && consents.first?.agent == "Claude Code")
    try await client.revokeConsent("art_1")
    #expect(channel.requests.last?.method == "artifacts.revokeConsent")
    #expect(channel.requests.last?.params == ["id": "art_1"])
  }

  @Test func reimportsAndClearsUsageAndRemovesEverySession() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.reimportUsage("claude-code~work")
    try await client.clearUsageRecord()
    try await client.removeAllSessions()
    #expect(channel.requests.map(\.method) == ["usage.reimport", "usage.clearRecord", "sessions.removeAll"])
    #expect(channel.requests.map(\.params) == [["agentId": "claude-code~work"], .null, .null])
  }

  @Test func listsAndForgetsTheAlwaysAllowedDevices() async throws {
    let channel = RecordingChannel(["devices.allowed": ["deviceIds": ["ios-sim:A1", "android:R5"]]])
    let client = MobileDeviceClient(channel: channel)
    #expect(try await client.allowed() == ["ios-sim:A1", "android:R5"])
    try await client.forget("ios-sim:A1")
    #expect(channel.requests.map(\.method) == ["devices.allowed", "devices.forget"])
    #expect(channel.requests.map(\.params) == [[:], ["deviceId": "ios-sim:A1"]])
  }

  @Test func setsTheWorktreeLocationAndReadsIt() async throws {
    let channel = RecordingChannel(["settings.update": settings])
    let client = HostClient(channel: channel)
    _ = try await client.updateHostSettings(HostSettingsPatch().worktreeRoot("/Users/a/worktrees"))
    _ = try await client.updateHostSettings(HostSettingsPatch().worktreeRoot(nil))
    #expect(
      channel.requests.map(\.params) == [
        ["patch": ["git": ["worktreeRoot": "/Users/a/worktrees"]]], ["patch": ["git": ["worktreeRoot": nil]]],
      ])
    let gitJSON: JSONValue = ["backgroundFetch": true, "worktreeRoot": "/w"]
    let git = try gitJSON.decode(as: HostSettings.Git.self)
    #expect(git.worktreeRoot == "/w")
    #expect(try settings.decode(as: HostSettings.self).git.worktreeRoot == nil)
  }

  @Test func readsTheWholeSharingStatusFromItsEvent() throws {
    guard case .sharingChanged(let status) = HostAdminEvent(json: ["type": "sharing.changed", "status": sharingStatus])
    else {
      Issue.record("no sharing event")
      return
    }
    #expect(status.auto?.enabled == true && status.kettu.account?.email == "a@example.com")
    #expect(HostAdminEvent(json: ["type": "sharing.changed", "status": ["published": []]]) == nil)
  }

  @Test func sendsOptionalCustomAccessCodesInSharingRequests() async throws {
    let channel = RecordingChannel([
      "sharing.publish": ["status": sharingStatus],
      "sharing.setAccess": ["status": sharingStatus],
      "sharing.setCode": ["status": sharingStatus],
    ])
    let client = HostClient(channel: channel)

    _ = try await client.publish("art_1", version: 2, access: .code, target: .kettu, code: "demo2026")
    _ = try await client.publish("art_1", version: 2, access: .public, target: .kettu, code: "ignored")
    _ = try await client.setShareAccess("art_1", .code, code: "launch01")
    _ = try await client.setShareCode("art_1", code: "projectalpha2026")

    #expect(
      channel.requests.map(\.method) == ["sharing.publish", "sharing.publish", "sharing.setAccess", "sharing.setCode"])
    #expect(
      channel.requests[0].params
        == ["id": "art_1", "version": 2, "target": "kettu", "access": "code", "code": "demo2026"])
    #expect(
      channel.requests[1].params
        == ["id": "art_1", "version": 2, "target": "kettu", "access": "public"])
    #expect(channel.requests[2].params == ["id": "art_1", "access": "code", "code": "launch01"])
    #expect(channel.requests[3].params == ["id": "art_1", "code": "projectalpha2026"])
  }

  @Test func decodesDualRelaySettingsAndOwnConnectionWhenOfficialIsOff() throws {
    let dualSettings: JSONValue = [
      "general": ["sessionTitles": true],
      "agents": [:],
      "addedAgents": [],
      "disabledAgents": [],
      "proxy": ["mode": "environment"],
      "terminal": ["shellPath": nil],
      "git": ["backgroundFetch": true],
      "mcp": ["kettu": ["off": []]],
      "startModes": [:],
      "updates": ["automatic": "notify"],
      "usage": ["fromComputer": false],
      "idleSessions": ["release": "auto", "outOfView": 5, "inView": 15, "limit": 3],
      "remote": [
        "enabled": true,
        "name": nil,
        "direct": ["enabled": true, "port": 51760, "addresses": []],
        "terminal": false,
        "relay": true,
        "ownRelayEnabled": true,
        "discoverable": true,
        "ownRelay": ["url": "https://relay.example.com", "pin": nil],
      ],
    ]
    let decoded = try dualSettings.decode(as: HostSettings.self)
    #expect(decoded.remote.kettuRelayEnabled)
    #expect(decoded.remote.isOwnRelayEnabled)

    let ownOnlyWhenOfficialOff: JSONValue = [
      "state": "on",
      "hostName": "Studio",
      "devices": [],
      "online": [],
      "direct": ["state": "listening", "port": 51760, "addresses": []],
      "relay": [
        "state": "off",
        "own": [
          "url": "https://relay.example.com",
          "pinned": false,
          "version": "0.1.0",
          "rtt": 14,
          "web": true,
          "keyEnd": "abcd",
          "connection": ["state": "connected"],
        ],
      ],
    ]
    let status = try ownOnlyWhenOfficialOff.decode(as: RemoteAccessStatus.self)
    #expect(status.relay == .off)
    #expect(status.ownRelay?.connection == RelayLink(state: "connected", error: nil))
    #expect(status.ownRelay?.rtt == 14)

    let patch = HostSettingsPatch().relay(false).ownRelayEnabled(true)
    #expect(patch.json["remote"] == ["relay": false, "ownRelayEnabled": true])
  }

  @Test func decodesReadOnlyCloudSettingAndDefaultsMissingToEnabled() throws {
    let base: [String: JSONValue] = [
      "general": ["sessionTitles": true],
      "agents": [:],
      "addedAgents": [],
      "disabledAgents": [],
      "proxy": ["mode": "environment"],
      "terminal": ["shellPath": nil],
      "git": ["backgroundFetch": true],
      "mcp": ["kettu": ["off": []]],
      "startModes": [:],
      "updates": ["automatic": "notify"],
      "usage": ["fromComputer": false],
      "remote": [
        "enabled": true,
        "name": nil,
        "direct": ["enabled": true, "port": 51760, "addresses": []],
        "terminal": false,
        "relay": true,
      ],
    ]

    let older = try JSONValue.object(base).decode(as: HostSettings.self)
    #expect(older.cloud == nil)
    #expect(older.cloudEnabled)

    var offJSON = base
    offJSON["cloud"] = ["enabled": false]
    let off = try JSONValue.object(offJSON).decode(as: HostSettings.self)
    #expect(off.cloud == HostSettings.Cloud(enabled: false))
    #expect(!off.cloudEnabled)

    var onJSON = base
    onJSON["cloud"] = ["enabled": true]
    let on = try JSONValue.object(onJSON).decode(as: HostSettings.self)
    #expect(on.cloud == HostSettings.Cloud(enabled: true))
    #expect(on.cloudEnabled)

    // Live `settings.changed` broadcasts carry updated read-only cloud state.
    guard
      case .settingsChanged(let eventOff) = HostAdminEvent(json: [
        "type": "settings.changed", "settings": .object(offJSON),
      ])
    else {
      Issue.record("missing settings.changed event with cloud off")
      return
    }
    #expect(!eventOff.cloudEnabled)

    guard
      case .settingsChanged(let eventOlder) = HostAdminEvent(json: [
        "type": "settings.changed", "settings": .object(base),
      ])
    else {
      Issue.record("missing settings.changed event without cloud field")
      return
    }
    #expect(eventOlder.cloudEnabled)
  }

  @Test func decodesRelayRegionMetadataAndEvaluatesOfflineDeviceDisableWarning() throws {
    let payload: JSONValue = [
      "state": "on",
      "hostName": "Studio Mac",
      "systemName": "Studio Mac",
      "account": "acct-1",
      "devices": [
        [
          "id": "dev-phone",
          "name": "Sam's iPhone",
          "kind": "ios",
          "platform": "iOS 26.1",
          "model": "iPhone",
          "addedAt": 1_700_000_000_000,
          "lastConnectedAt": 1_700_000_100_000,
          "account": "acct-1",
        ],
        [
          "id": "dev-laptop",
          "name": "Work Studio Mac",
          "kind": "desktop",
          "platform": "macOS 26.1",
          "model": "MacBook Pro",
          "addedAt": 1_700_000_000_000,
          "lastConnectedAt": 1_700_000_050_000,
          "account": "acct-1",
        ],
        [
          "id": "dev-other-acct",
          "name": "Guest Laptop",
          "kind": "desktop",
          "platform": "macOS 26.1",
          "model": "MacBook Air",
          "addedAt": 1_700_000_000_000,
          "lastConnectedAt": nil,
          "account": "acct-2",
        ],
      ],
      "online": ["dev-phone"],
      "direct": ["state": "listening", "port": 51760, "addresses": []],
      "relay": [
        "state": "on",
        "relays": [
          [
            "id": "sh-1",
            "url": "https://203.0.113.10:8443",
            "name": "Shanghai",
            "names": ["en": "Shanghai", "zh-CN": "上海"],
            "rtt": 16,
            "connection": ["state": "connected"],
          ],
          [
            "id": "main",
            "url": "https://relay.kettu.sh",
            "rtt": 142.4,
            "connection": ["state": "connected"],
          ],
        ],
      ],
    ]

    let status = try payload.decode(as: RemoteAccessStatus.self)
    guard case .on(let relays)? = status.relay else {
      Issue.record("expected .on relay report")
      return
    }
    #expect(relays.count == 2)
    #expect(relays[0].id == "sh-1")
    #expect(relays[0].rtt == 16)
    #expect(relays[0].localizedName(for: "zh-CN") == "上海")
    #expect(relays[0].localizedName(for: "en") == "Shanghai")
    #expect(relays[1].rtt == 142)
    #expect(relays[1].localizedName(for: "zh-CN") == nil)

    // Only same-account offline devices (excluding current device) trigger the warning.
    let offline = status.offlinePairedDevices(excluding: "dev-phone")
    #expect(offline.map(\.id) == ["dev-laptop"])

    let warnOfficial = RelayDisableWarning.evaluate(
      target: .official, officialEnabled: true, ownEnabled: true, status: status, excluding: "dev-phone")
    #expect(warnOfficial?.target == .official)
    #expect(warnOfficial?.offlineDevices.map(\.name) == ["Work Studio Mac"])

    let warnOwn = RelayDisableWarning.evaluate(
      target: .own, officialEnabled: true, ownEnabled: true, status: status, excluding: "dev-phone")
    #expect(warnOwn?.target == .own)
    #expect(warnOwn?.offlineDevices.count == 1)

    // No warning when only one relay is active.
    #expect(
      RelayDisableWarning.evaluate(
        target: .official, officialEnabled: true, ownEnabled: false, status: status, excluding: "dev-phone") == nil)
    #expect(
      RelayDisableWarning.evaluate(
        target: .own, officialEnabled: false, ownEnabled: true, status: status, excluding: "dev-phone") == nil)
  }

  @Test func sendsRemoteMeasureRelaysRPC() async throws {
    let channel = FakeAdminChannel()
    let client = HostClient(channel: channel)
    try await client.measureRelays()
    #expect(channel.calls.map(\.method) == ["remote.measureRelays"])
  }

  @Test func decodesHostComputerUseCapabilityAndSettings() throws {
    let desktopDetails: JSONValue = [
      "name": "Studio Mac",
      "version": "0.1.35",
      "system": "macOS 26.2 (arm64)",
      "sharing": true,
      "updates": true,
      "remoteSwitch": true,
      "remoteReset": true,
      "computerUse": true,
    ]
    let daemonDetails: JSONValue = [
      "name": "Build Box",
      "version": "0.1.35",
      "system": "Ubuntu 24.04 (x64)",
      "sharing": false,
      "updates": false,
      "remoteSwitch": false,
      "remoteReset": true,
      "computerUse": false,
    ]
    let olderDetails: JSONValue = [
      "name": "Old Mac",
      "version": "0.1.30",
      "system": "macOS 26.0 (arm64)",
      "sharing": true,
      "updates": true,
      "remoteSwitch": true,
      "remoteReset": true,
    ]

    #expect(ComputerUseSupport(details: nil) == .loading)
    #expect(ComputerUseSupport(details: try desktopDetails.decode(as: HostDetails.self)) == .supported)
    #expect(ComputerUseSupport(details: try daemonDetails.decode(as: HostDetails.self)) == .unsupported)
    #expect(ComputerUseSupport(details: try olderDetails.decode(as: HostDetails.self)) == .older)

    guard case .object(var withComputerUse) = settings else {
      Issue.record("settings fixture is not an object")
      return
    }
    let olderSettings = try settings.decode(as: HostSettings.self)
    #expect(olderSettings.computerUse == nil)
    #expect(olderSettings.effectiveComputerUse == .default)

    withComputerUse["computerUse"] = [
      "enabled": true,
      "allowedApps": [
        ["id": "com.apple.Notes", "name": "Notes"],
        ["id": "com.apple.Notes", "name": "Duplicate"],
        ["id": "", "name": "Invalid Empty ID"],
        ["id": "com.apple.TextEdit", "name": "TextEdit"],
      ],
      "pauseOnUse": false,
      "stopShortcut": "Control+Shift+Escape",
    ]
    let decodedInvalidShortcut = try JSONValue.object(withComputerUse).decode(as: HostSettings.self)
    #expect(decodedInvalidShortcut.computerUse?.enabled == true)
    #expect(decodedInvalidShortcut.computerUse?.pauseOnUse == false)
    #expect(decodedInvalidShortcut.computerUse?.stopShortcut == "")
    #expect(
      decodedInvalidShortcut.computerUse?.allowedApps == [
        HostSettings.ComputerUse.App(id: "com.apple.Notes", name: "Notes"),
        HostSettings.ComputerUse.App(id: "com.apple.TextEdit", name: "TextEdit"),
      ])

    withComputerUse["computerUse"] = [
      "enabled": true,
      "allowedApps": [["id": "com.apple.Safari", "name": "Safari"]],
      "pauseOnUse": true,
      "stopShortcut": "Control+Alt+Command+K",
    ]
    guard
      case .settingsChanged(let eventSettings) = HostAdminEvent(json: [
        "type": "settings.changed",
        "settings": .object(withComputerUse),
      ])
    else {
      Issue.record("missing settings.changed event with computerUse")
      return
    }
    #expect(eventSettings.effectiveComputerUse.enabled)
    #expect(eventSettings.effectiveComputerUse.stopShortcut == "Control+Alt+Command+K")
    #expect(eventSettings.effectiveComputerUse.allowedApps.map(\.id) == ["com.apple.Safari"])
  }

  @Test func requestsAndDecodesComputerStatusAcrossPlatforms() async throws {
    let macPayload: JSONValue = [
      "driver": true,
      "accessibility": "granted",
      "screenRecording": "not-determined",
      "sessionType": nil,
      "desktop": nil,
    ]
    let channel = RecordingChannel(["computer.status": macPayload])
    let client = HostClient(channel: channel)
    let macStatus = try await client.computerStatus()
    #expect(channel.requests.map(\.method) == ["computer.status"])
    #expect(channel.requests.map(\.params) == [.null])
    #expect(macStatus.driver)
    #expect(macStatus.accessibility == .granted)
    #expect(macStatus.screenRecording == .notDetermined)
    #expect(
      ComputerUsePlatformDisplay.resolve(hostOS: .macOS, status: macStatus)
        == .macOSPermissions(accessibility: .granted, screenRecording: .notDetermined))

    // Unknown future permission and session values decode safely without throwing.
    let futurePayload: JSONValue = [
      "driver": false,
      "accessibility": "future-state",
      "screenRecording": "denied",
      "sessionType": "mir",
      "desktop": "CustomDE",
    ]
    let future = try futurePayload.decode(as: ComputerUseStatus.self)
    #expect(!future.driver)
    #expect(future.accessibility == .unknown)
    #expect(future.screenRecording == .denied)
    #expect(future.sessionType == .other("mir"))

    // Windows host shows Windows section without macOS permissions.
    let winStatus = ComputerUseStatus(driver: true)
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .windows, status: winStatus) == .windows)
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .windows, status: nil) == .windows)

    // Linux desktop resolution covers X11, Wayland GNOME/KDE/other, and headless.
    let x11 = ComputerUseStatus(driver: true, sessionType: .x11, desktop: "XFCE")
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .linux, status: x11) == .linux(.x11(desktop: "XFCE")))

    let gnome = ComputerUseStatus(driver: true, sessionType: .wayland, desktop: "ubuntu:GNOME")
    #expect(
      ComputerUsePlatformDisplay.resolve(hostOS: .linux, status: gnome)
        == .linux(.waylandGNOME(desktop: "ubuntu:GNOME")))

    let kde = ComputerUseStatus(driver: true, sessionType: .wayland, desktop: "KDE")
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .linux, status: kde) == .linux(.waylandKDE(desktop: "KDE")))

    let sway = ComputerUseStatus(driver: true, sessionType: .wayland, desktop: "Sway")
    #expect(
      ComputerUsePlatformDisplay.resolve(hostOS: .linux, status: sway) == .linux(.waylandOther(desktop: "Sway")))

    let noDesktop = ComputerUseStatus(driver: true, sessionType: nil, desktop: nil)
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .linux, status: noDesktop) == .linux(.none))

    // Pending macOS status resolves to .none until computer.status arrives.
    #expect(ComputerUsePlatformDisplay.resolve(hostOS: .macOS, status: nil) == .none)
  }

  @Test func validatesAndFormatsComputerUseStopShortcuts() {
    #expect(ComputerUseShortcut.isValid(""))
    #expect(ComputerUseShortcut.isValid("Control+Alt+Command+."))
    #expect(ComputerUseShortcut.isValid("Control+Shift+F12"))
    #expect(!ComputerUseShortcut.isValid("Command+."))
    #expect(!ComputerUseShortcut.isValid("Control+Control+A"))
    #expect(!ComputerUseShortcut.isValid("Control+Alt+Escape"))
    #expect(!ComputerUseShortcut.isValid("Control+Alt+a"))
    #expect(!ComputerUseShortcut.isValid("Control+Alt++"))

    #expect(ComputerUseShortcut.keys(for: "", os: .macOS) == ["⌃", "⌥", "⌘", "."])
    #expect(ComputerUseShortcut.displayText(for: "", os: .macOS) == "⌃⌥⌘.")
    #expect(ComputerUseShortcut.keys(for: "", os: .windows) == ["Ctrl", "Alt", "Shift", "."])
    #expect(ComputerUseShortcut.displayText(for: "", os: .linux) == "Ctrl+Alt+Shift+.")
    #expect(ComputerUseShortcut.keys(for: "Control+Shift+K", os: .macOS) == ["⌃", "⇧", "K"])
    #expect(ComputerUseShortcut.keys(for: "invalid", os: .macOS) == ["⌃", "⌥", "⌘", "."])
  }
}

private final class FakeAdminChannel: HostChannel, @unchecked Sendable {
  struct Call {
    let method: String
    let params: JSONValue
  }
  private(set) var calls: [Call] = []

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    calls.append(Call(method: method, params: params))
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
