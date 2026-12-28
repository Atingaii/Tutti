import CryptoKit
import Foundation
import Testing

@testable import KettuKit

/// The hosts' push vectors, copied by tools/channel-fixtures/generate.mjs.
struct PushVectors: Decodable {
  struct Keys: Decodable {
    var hostSeed: String
    var hostPublicKey: String
    var hostId: String
    var devicePrivateKey: String
    var devicePublicKey: String
    var ephemeralPrivateKey: String
    var ephemeralPublicKey: String
  }
  struct Sealed: Decodable, CustomTestStringConvertible {
    var name: String
    var content: JSONValue
    var body: String
    var shared: String
    var key: String
    var nonce: String
    var signed: String
    var signature: String
    var envelope: String

    var testDescription: String { name }
  }
  struct Cases: Decodable {
    var valid: [JSONValue]
    var invalid: [JSONValue]
  }
  var source: String
  var keys: Keys
  var sealed: [Sealed]
  var targets: Cases
  var choices: Cases

  static let file: PushVectors? = try? JSONDecoder().decode(PushVectors.self, from: resource("push-vectors"))

  var device: NoiseKeyPair { try! NoiseKeyPair(rawPrivateKey: Data(base64URL: keys.devicePrivateKey)!) }
  var hostKey: Data { Data(base64URL: keys.hostPublicKey)! }
  var opener: PushOpener { PushOpener(deviceKey: device, hostKeys: [keys.hostId: hostKey]) }
}

private let vectors = PushVectors.file?.sealed ?? []

/// An envelope sealed as a host seals one, with the vectors' ephemeral key and `signer`.
private func seal(_ body: Data, signer: Curve25519.Signing.PrivateKey, to file: PushVectors) throws -> String {
  let ephemeral = try Curve25519.KeyAgreement.PrivateKey(
    rawRepresentation: Data(base64URL: file.keys.ephemeralPrivateKey)!)
  let device = file.device.publicKey
  let shared = try ephemeral.sharedSecretFromKeyAgreement(
    with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: device)
  ).withUnsafeBytes { Data($0) }
  let header = Data([1]) + ephemeral.publicKey.rawRepresentation
  let (key, nonce) = Push.keys(shared: shared, ephemeral: ephemeral.publicKey.rawRepresentation, device: device)
  let signature = try signer.signature(
    for: Push.signedText(device: device, ephemeral: ephemeral.publicKey.rawRepresentation, body: body))
  let box = try AES.GCM.seal(signature + body, using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: header)
  return (header + box.ciphertext + box.tag).base64URL
}

@Suite struct PushEnvelopes {
  @Test func readsTheVectors() throws {
    let file = try #require(PushVectors.file)
    #expect(file.source.hasPrefix("KettuAI/Kettu "))
    #expect(!file.sealed.isEmpty)
    #expect(Relay.hostId(publicKey: file.hostKey) == file.keys.hostId)
    #expect(file.device.publicKey == Data(base64URL: file.keys.devicePublicKey))
  }

  @Test(arguments: vectors) func opensWhatTheHostSealed(_ vector: PushVectors.Sealed) throws {
    let file = try #require(PushVectors.file)
    let envelope = try #require(Data(base64URL: vector.envelope))
    let ephemeral = Data(base64URL: file.keys.ephemeralPublicKey)!
    #expect(envelope.subdata(in: 1..<33) == ephemeral)
    let (key, nonce) = Push.keys(
      shared: Data(base64URL: vector.shared)!, ephemeral: ephemeral, device: file.device.publicKey)
    #expect(key.withUnsafeBytes { Data($0) } == Data(base64URL: vector.key))
    #expect(nonce == Data(base64URL: vector.nonce))

    let opened = try #require(Push.open(envelope, device: file.device))
    #expect(opened.body == Data(vector.body.utf8))
    #expect(opened.signature == Data(base64URL: vector.signature))
    #expect(opened.signed == Data(base64URL: vector.signed))
    #expect(Push.verify(opened, hostKey: file.hostKey))
  }

  @Test(arguments: vectors) func readsTheContent(_ vector: PushVectors.Sealed) throws {
    let file = try #require(PushVectors.file)
    let content = try #require(file.opener.open(vector.envelope))
    let json = vector.content
    #expect(content.host == file.keys.hostId)
    #expect(content.hostName == json["hostName"]?.stringValue)
    #expect(content.tag == json["tag"]?.stringValue)
    #expect(content.at.timeIntervalSince1970 * 1000 == json["at"]?.numberValue)
    #expect(content.title == json["title"]?.stringValue)
    #expect(content.body == json["body"]?.stringValue)
    #expect(content.sessionId == json["sessionId"]?.stringValue)
    switch content.kind {
    case .permission(_, let requestId, let actions):
      #expect(json["kind"] == "permission")
      #expect(requestId == json["requestId"]?.stringValue)
      let allow = try #require(actions?.allow)
      #expect(allow.optionId == json["actions"]?["allow"]?["optionId"]?.stringValue)
      #expect(allow.label == json["actions"]?["allow"]?["label"]?.stringValue)
      #expect(actions?.deny?.optionId == json["actions"]?["deny"]?["optionId"]?.stringValue)
    case .withdraw: #expect(json["kind"] == "withdraw")
    case .waiting(let count, _):
      #expect(json["kind"] == "waiting")
      #expect(count == json["count"]?.intValue)
    default: Issue.record("Unexpected kind \(content.kind)")
    }
  }

  @Test func refusesWhatAnotherDeviceOrAChangedEnvelopeCarries() throws {
    let file = try #require(PushVectors.file)
    let vector = try #require(file.sealed.first)
    let other = PushOpener(deviceKey: NoiseKeyPair(), hostKeys: file.opener.hostKeys)
    #expect(other.open(vector.envelope) == nil)
    var envelope = try #require(Data(base64URL: vector.envelope))
    for index in [0, 5, 40, envelope.count - 1] {
      envelope[index] ^= 1
      #expect(file.opener.open(envelope.base64URL) == nil)
      envelope[index] ^= 1
    }
    #expect(file.opener.open(envelope.base64URL) != nil)
    #expect(file.opener.open(String(vector.envelope.dropLast(4))) == nil)
    #expect(file.opener.open(vector.envelope + "=") == nil)
    #expect(file.opener.open("") == nil)
  }

  @Test func opensOnlyWhatAKnownHostSigned() throws {
    let file = try #require(PushVectors.file)
    let vector = try #require(file.sealed.first)
    let host = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64URL: file.keys.hostSeed)!)
    let body = Data(vector.body.utf8)
    // The host's own signature, as a check on the sealing here.
    #expect(file.opener.open(try seal(body, signer: host, to: file)) != nil)
    // Another key's, as from another host that can reach this device and names this one.
    #expect(file.opener.open(try seal(body, signer: Curve25519.Signing.PrivateKey(), to: file)) == nil)
    // A host this device does not know, or a key that is not the id's.
    #expect(PushOpener(deviceKey: file.device, hostKeys: [:]).open(vector.envelope) == nil)
    let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
    #expect(PushOpener(deviceKey: file.device, hostKeys: [file.keys.hostId: stranger]).open(vector.envelope) == nil)
  }

  /// A host before 0.1.99 can cut a reply's first line inside an emoji.
  @Test func showsABodyThatEndsWithHalfAnEmoji() throws {
    let file = try #require(PushVectors.file)
    let host = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64URL: file.keys.hostSeed)!)
    let content = #"""
      {"v":1,"host":"\#(file.keys.hostId)","hostName":"Studio","at":1,"tag":"t","kind":"turn-ended",\#
      "sessionId":"s-1","title":"🌍 done","body":"All set \ud83c"}
      """#
    let opened = try #require(file.opener.open(seal(Data(content.utf8), signer: host, to: file)))
    #expect(opened.title == "🌍 done")
    #expect(opened.body == "All set \u{FFFD}")
  }

  @Test func refusesContentItCannotRead() throws {
    let file = try #require(PushVectors.file)
    let host = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64URL: file.keys.hostSeed)!)
    let base: JSONObject = [
      "v": 1, "host": .string(file.keys.hostId), "hostName": "Studio", "at": 1, "tag": "t",
      "kind": "turn-ended", "sessionId": "s-1",
    ]
    func open(_ content: JSONObject) throws -> PushContent? {
      try file.opener.open(seal(JSONEncoder().encode(JSONValue.object(content)), signer: host, to: file))
    }
    #expect(try open(base)?.kind == .turnEnded(sessionId: "s-1"))
    var changed = base
    changed["v"] = 2
    #expect(try open(changed) == nil)
    changed = base
    changed["kind"] = "something-new"
    #expect(try open(changed) == nil)
    changed = base
    changed["sessionId"] = nil
    #expect(try open(changed) == nil)
    // A request without its id cannot be answered from the notification.
    changed = base
    changed["kind"] = "permission"
    changed["actions"] = ["allow": ["optionId": "allow", "label": "Allow"]]
    #expect(try open(changed)?.kind == .permission(sessionId: "s-1", requestId: nil, actions: nil))
    changed["requestId"] = "r-1"
    #expect(
      try open(changed)?.kind
        == .permission(
          sessionId: "s-1", requestId: "r-1",
          actions: PushActions(allow: PushAnswer(optionId: "allow", label: "Allow"), deny: nil)))
  }
}

@Suite struct PushNotifications {
  @Test func showsWhatTheHostSealed() throws {
    let file = try #require(PushVectors.file)
    let permission = try #require(file.sealed.first { $0.name == "permission" })
    let content = try #require(file.opener.open(permission.envelope))
    let shown = try #require(PushPresentation(content))
    // 启用原生 subtitle 后，title 专注展示会话标题，电脑名与状态落在 subtitle 不再被截断。
    #expect(shown.title == "Fix the login form")
    #expect(shown.subtitle.contains("Studio"))
    #expect(shown.body == "Wants to run pnpm test")
    #expect(shown.category == PushNotice.permissionCategory)
    #expect(shown.interruptionLevel == .timeSensitive)
    #expect(shown.relevanceScore == 1.0)
    #expect(shown.threadIdentifier == "\(file.keys.hostId):4f0d6c2e-6a1b-4c55-9a7e-0f3b8f2d9c11")
    #expect(
      shown.notice
        == PushNotice(
          host: file.keys.hostId, hostName: "Studio", tag: "37pgYdiTlBTQktcCV9qP7g", kind: .permission,
          sessionId: "4f0d6c2e-6a1b-4c55-9a7e-0f3b8f2d9c11", requestId: "req-7", allow: "allow", deny: "reject",
          requestText: "Wants to run pnpm test"))
    // The app reads back what the extension leaves in the notification.
    #expect(PushNotice(userInfo: shown.notice.userInfo) == shown.notice)
    #expect(PushNotice(userInfo: ["sealed": permission.envelope]) == nil)

    // Withdrawals and the Live Activity's state show no notification.
    for name in ["withdraw", "waiting"] {
      let vector = try #require(file.sealed.first { $0.name == name })
      #expect(PushPresentation(try #require(file.opener.open(vector.envelope))) == nil)
    }
  }

  @Test func saysRedactedKindWithoutDetails() throws {
    var content = try #require(PushVectors.file.flatMap { $0.opener.open($0.sealed[0].envelope) })
    content.title = nil
    content.body = nil
    let shown = try #require(PushPresentation(content))
    #expect(!shown.title.isEmpty)
    #expect(shown.subtitle == "Studio")
    #expect(!shown.body.isEmpty)
    #expect(!shown.body.contains("pnpm"))
    #expect(shown.interruptionLevel == .timeSensitive)
  }

  @Test func offersOnlyTheAnswersTheRequestHas() throws {
    var content = try #require(PushVectors.file.flatMap { $0.opener.open($0.sealed[0].envelope) })
    let allow = PushAnswer(optionId: "allow", label: "Allow")
    content.kind = .permission(sessionId: "s", requestId: "r", actions: PushActions(allow: allow, deny: nil))
    #expect(PushPresentation(content)?.category == PushNotice.allowOnlyCategory)
    content.kind = .permission(sessionId: "s", requestId: "r", actions: nil)
    #expect(PushPresentation(content)?.category == "")
    content.kind = .turnEnded(sessionId: "s")
    let ended = try #require(PushPresentation(content))
    #expect(ended.category == PushNotice.sessionCategory)
    #expect(ended.interruptionLevel == .active)
    #expect(ended.notice.kind == .turnEnded)

    // 日常 Routine 完成降级为 .passive，避免亮屏打扰。
    content.kind = .routineEnded(sessionId: "s")
    let routine = try #require(PushPresentation(content))
    #expect(routine.interruptionLevel == .passive)
    #expect(routine.category == PushNotice.sessionCategory)

    // 套餐额度通知支持直达用量页，触顶为 .timeSensitive，预警为 .active。
    content.kind = .planLimit(agentId: "claude-code")
    content.facts.limitLevel = "reached"
    let reached = try #require(PushPresentation(content))
    #expect(reached.category == PushNotice.planLimitCategory)
    #expect(reached.interruptionLevel == .timeSensitive)
    content.facts.limitLevel = "warning"
    #expect(PushPresentation(content)?.interruptionLevel == .active)
  }

  @Test func downgradesStaleTurnEndedAlertsToPassiveWhileKeepingPermissionsTimeSensitive() throws {
    var content = try #require(PushVectors.file.flatMap { $0.opener.open($0.sealed[0].envelope) })
    let sentAt = Date(timeIntervalSince1970: 1_762_560_000)
    content.at = sentAt

    // Fresh turn-ended within 15 minutes stays active.
    content.kind = .turnEnded(sessionId: "s-fresh")
    let fresh = try #require(PushPresentation(content, now: sentAt.addingTimeInterval(10 * 60)))
    #expect(fresh.interruptionLevel == .active)
    #expect(fresh.relevanceScore == 0.65)

    // Delayed turn-ended older than 15 minutes downgrades to passive.
    let stale = try #require(
      PushPresentation(content, now: sentAt.addingTimeInterval(PushPresentation.staleTurnAlertAge + 1)))
    #expect(stale.interruptionLevel == .passive)
    #expect(stale.relevanceScore == 0.25)

    // Still-urgent permissions and errors remain time-sensitive regardless of age.
    content.kind = .permission(sessionId: "s-perm", requestId: "r-1", actions: nil)
    let stalePerm = try #require(PushPresentation(content, now: sentAt.addingTimeInterval(2 * 3600)))
    #expect(stalePerm.interruptionLevel == .timeSensitive)

    content.kind = .error(sessionId: "s-err")
    let staleErr = try #require(PushPresentation(content, now: sentAt.addingTimeInterval(2 * 3600)))
    #expect(staleErr.interruptionLevel == .timeSensitive)
  }

  @Test func supportsQuestionQuickOptionsInNotification() throws {
    var content = try #require(PushVectors.file.flatMap { $0.opener.open($0.sealed[0].envelope) })
    content.kind = .permission(sessionId: "s-q", requestId: "req-q", actions: nil)
    content.title = "Export format"
    content.body = "Which format should we export?"
    content.facts.agentId = "codex"
    content.facts.actionKind = "question"
    content.facts.quickOptions = LiveQuickOptions(
      target: .question, total: 2, questionCount: 1, multiSelect: false,
      items: [
        LiveQuickOption(id: "0", label: "JSON only", style: .recommended),
        LiveQuickOption(id: "1", label: "CSV + JSON", style: .normal),
      ])
    let shown = try #require(PushPresentation(content))
    #expect(shown.category == PushNotice.question2Category)
    #expect(shown.subtitle.contains("Codex"))
    #expect(shown.body.contains("1. JSON only"))
    #expect(shown.body.contains("2. CSV + JSON"))
    #expect(shown.notice.questionOptionId(for: "question.0") == "0")
    #expect(shown.notice.questionOptionId(for: "question.1") == "1")
    #expect(shown.notice.questionOptionId(for: "question.2") == nil)
    #expect(shown.notice.allowsTextReply == true)
    #expect(PushNotice(userInfo: shown.notice.userInfo) == shown.notice)
  }

  @Test func supportsInlineTextReplyForQuestionsAndOmitsAllowForDestructive() throws {
    let base = try #require(PushVectors.file.flatMap { $0.opener.open($0.sealed[0].envelope) })

    // Single free-text question (no quick options) gets the question.reply category.
    var freeText = base
    freeText.kind = .permission(sessionId: "s-q1", requestId: "req-q1", actions: nil)
    freeText.title = "Weekly habit grid view"
    freeText.body = "Asks: Should a week start on Monday or Sunday?"
    freeText.facts.actionKind = "question"
    let freeShown = try #require(PushPresentation(freeText))
    #expect(freeShown.category == PushNotice.questionReplyCategory)
    #expect(freeShown.notice.allowsTextReply == true)
    #expect(PushNotice(userInfo: freeShown.notice.userInfo) == freeShown.notice)

    // An answer that wasn't used keeps what was typed, apart from the request's own notification.
    let kept = freeShown.notice.unanswered(typed: "Monday")
    #expect(kept.typed == "Monday")
    #expect(kept.category == nil)
    #expect(kept.sessionId == "s-q1")
    #expect(kept.unansweredId != kept.tag)
    #expect(PushNotice(userInfo: kept.userInfo) == kept)
    #expect(freeShown.notice.unanswered().unansweredId == freeShown.notice.tag)

    // Redacted questions never expose inline reply or quick choices.
    var redactedQuestion = freeText
    redactedQuestion.title = nil
    redactedQuestion.body = nil
    let redactedShown = try #require(PushPresentation(redactedQuestion))
    #expect(redactedShown.category == "")
    #expect(redactedShown.notice.allowsTextReply == nil)
    #expect(redactedShown.notice.quickOptionIds == nil)
    #expect(redactedShown.notice.requestText == nil)

    // Multi-question or multi-select asks route into the app instead of inline text reply.
    var multiQuestion = freeText
    multiQuestion.facts.quickOptions = LiveQuickOptions(
      target: .question, total: 2, questionCount: 2, multiSelect: false, items: [])
    #expect(try #require(PushPresentation(multiQuestion)).category == "")

    var multiSelect = freeText
    multiSelect.facts.quickOptions = LiveQuickOptions(
      target: .question, total: 2, questionCount: 1, multiSelect: true, items: [])
    #expect(try #require(PushPresentation(multiSelect)).category == "")

    // Destructive commands strip Allow once and keep Open + Deny only.
    var destructive = base
    destructive.facts.risk = .destructive
    let destructiveShown = try #require(PushPresentation(destructive))
    #expect(destructiveShown.category == PushNotice.denyOnlyCategory)
    #expect(destructiveShown.notice.allow == nil)
    #expect(destructiveShown.notice.deny == "reject")

    // Custom ("Something else") question text payload trims whitespace and rejects blanks.
    #expect(
      PushNotice.questionTextAnswer(from: "  Monday, with a setting to change it \n")
        == QuestionAnswer(question: 0, choices: [], text: "Monday, with a setting to change it"))
    #expect(PushNotice.questionTextAnswer(from: "   \n\t ") == nil)
  }

  @Test func filtersSessionsSnapshotAndBuildsInlineNotice() {
    let rowA = SessionsSnapshot.Row(
      hostId: "h1", itemId: "s1", title: "Fix tests", agentId: "claude-code", waits: true,
      line: "pnpm test", since: 1000, hostName: "MacBook Pro", platform: "macOS", isCommand: true,
      signingHostId: "sign-1", requestId: "req-1", allowOptionId: "allow", denyOptionId: "deny")
    let rowB = SessionsSnapshot.Row(
      hostId: "h2", itemId: "s2", title: "Build release", agentId: "codex", waits: false,
      line: "Running", since: 900, hostName: "Studio", platform: "macOS")
    let snap = SessionsSnapshot(
      needs: 1, running: 1, rows: [rowA, rowB],
      hostNames: ["h1": "MacBook Pro", "h2": "Studio"])
    #expect(rowA.inlineNotice?.allow == "allow")
    #expect(rowA.inlineNotice?.deny == "deny")
    #expect(rowB.inlineNotice == nil)

    let filtered = snap.filtered(hostId: "h1")
    #expect(filtered.needs == 1)
    #expect(filtered.running == 0)
    #expect(filtered.rows.map(\.itemId) == ["s1"])
    #expect(snap.availableHosts.map(\.name) == ["MacBook Pro", "Studio"])
  }
}

@Suite struct HostNotificationsProtocol {
  private func state(id: String, key: String) -> JSONValue {
    [
      "choices": [
        "permission": true, "turnEnded": false, "errors": true, "routines": false, "onlyAway": true,
        "details": true, "muted": ["s-1"],
      ],
      "target": ["apns": true, "activityStart": true, "activityUpdate": false],
      "signedIn": true,
      "host": ["id": .string(id), "key": .string(key)],
    ]
  }

  @Test func readsTheStateAndChecksTheHostKey() throws {
    let file = try #require(PushVectors.file)
    let read = try #require(NotificationsState(json: state(id: file.keys.hostId, key: file.keys.hostPublicKey)))
    #expect(read.hostId == file.keys.hostId)
    #expect(read.hostKey == file.hostKey)
    #expect(read.choices.turnEnded == false)
    #expect(read.choices.muted == ["s-1"])
    #expect(read.hasTarget && read.hasActivityStart && !read.hasActivityUpdate && read.signedIn)
    let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64URL
    #expect(NotificationsState(json: state(id: file.keys.hostId, key: stranger)) == nil)
    #expect(NotificationsState(json: state(id: file.keys.hostId, key: "short")) == nil)
    #expect(NotificationsState(json: ["choices": [:]]) == nil)
  }

  @Test func readsTheNewerKindsOnlyFromAHostThatSendsThem() throws {
    let file = try #require(PushVectors.file)
    let older = try #require(NotificationsState(json: state(id: file.keys.hostId, key: file.keys.hostPublicKey)))
    #expect(older.choices.updates == nil && older.choices.planLimits == nil && older.choices.tasks == nil)
    var json = state(id: file.keys.hostId, key: file.keys.hostPublicKey)
    guard case .object(var object) = json, case .object(var choices)? = object["choices"] else {
      Issue.record("The state is not an object")
      return
    }
    choices["updates"] = false
    choices["planLimits"] = true
    choices["tasks"] = true
    object["choices"] = .object(choices)
    json = .object(object)
    let newer = try #require(NotificationsState(json: json))
    #expect(newer.choices.updates == false && newer.choices.planLimits == true && newer.choices.tasks == true)
    #expect(
      NotificationsUpdate(planLimits: false, tasks: true).json == ["choices": ["planLimits": false, "tasks": true]])
  }

  @Test func writesTargetsAsTheHostTakesThem() throws {
    let file = try #require(PushVectors.file)
    for valid in file.targets.valid {
      let apns = try #require(valid["apns"])
      let target = PushTarget(
        token: try #require(apns["token"]?.stringValue),
        environment: try #require(apns["environment"]?.stringValue.flatMap(ApnsEnvironment.init(rawValue:))),
        activityStart: valid["activity"]?["start"]?.stringValue,
        activityUpdate: valid["activity"]?["update"]?.stringValue
      )
      #expect(target.json == valid)
    }
    #expect(PushTarget.hex(Data([0x0a, 0xff, 0x00])) == "0aff00")
  }

  @Test func writesOnlyWhatChanges() {
    #expect(NotificationsUpdate().json == [:])
    #expect(NotificationsUpdate(target: .clear).json == ["target": .null])
    #expect(
      NotificationsUpdate(details: false, muted: ["a"]).json == ["choices": ["details": false, "muted": ["a"]]])
    let target = PushTarget(token: "a1", environment: .sandbox)
    #expect(
      NotificationsUpdate(target: .set(target), onlyAway: true).json
        == ["target": ["apns": ["token": "a1", "environment": "sandbox"]], "choices": ["onlyAway": true]])
  }

  @Test func advertisesLiveActivityV3AndTriggersResyncWhenHostHasAnOlderVersion() throws {
    let file = try #require(PushVectors.file)
    // With Live Activities on, the version tells the host which states this app can show.
    let target = PushTarget(
      token: "a1a1", environment: .production, activityStart: "b2b2", activityUpdate: "c3c3",
      activityVersion: PushTarget.liveActivityVersion)
    #expect(PushTarget.liveActivityVersion == 3)
    #expect(
      target.json
        == [
          "apns": ["token": "a1a1", "environment": "production"],
          "activity": ["start": "b2b2", "update": "c3c3", "version": 3],
        ])

    // 仅携带版本号（例如尚未收到 push-to-start 令牌时）也能正确序列化。
    let versionOnly = PushTarget(token: "a1a1", environment: .sandbox, activityVersion: PushTarget.liveActivityVersion)
    #expect(
      versionOnly.json
        == ["apns": ["token": "a1a1", "environment": "sandbox"], "activity": ["version": 3]])

    // 关闭实时活动时省略 activity 字段。
    let disabled = PushTarget(token: "a1a1", environment: .production)
    #expect(disabled.json == ["apns": ["token": "a1a1", "environment": "production"]])

    // A host that keeps an older app's target, without a version, is sent the new one.
    let legacyHostState = try #require(
      NotificationsState(json: [
        "choices": [
          "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true,
          "details": true, "muted": [],
        ],
        "target": ["apns": true, "activityStart": true, "activityUpdate": true],
        "signedIn": true,
        "host": ["id": .string(file.keys.hostId), "key": .string(file.keys.hostPublicKey)],
      ]))
    #expect(legacyHostState.activityVersion == nil)
    #expect(!legacyHostState.matches(.set(target)))

    // So is one that keeps the version 2 this app sent before its update; with 3 nothing is sent again.
    func hostState(version: Int) throws -> NotificationsState {
      try #require(
        NotificationsState(json: [
          "choices": [
            "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true,
            "details": true, "muted": [],
          ],
          "target": ["apns": true, "activityStart": true, "activityUpdate": true, "activityVersion": .int(version)],
          "signedIn": true,
          "host": ["id": .string(file.keys.hostId), "key": .string(file.keys.hostPublicKey)],
        ]))
    }
    #expect(!(try hostState(version: 2)).matches(.set(target)))
    let current = try hostState(version: 3)
    #expect(current.activityVersion == 3)
    #expect(current.matches(.set(target)))
    #expect(!current.matches(.set(disabled)))
    #expect(current.matches(.keep))
    #expect(!current.matches(.clear))

    // 主机无活动令牌且未声明版本时，与本地关闭实时活动目标匹配。
    let clearedActivityState = try #require(
      NotificationsState(json: [
        "choices": [
          "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true,
          "details": true, "muted": [],
        ],
        "target": ["apns": true, "activityStart": false, "activityUpdate": false],
        "signedIn": true,
        "host": ["id": .string(file.keys.hostId), "key": .string(file.keys.hostPublicKey)],
      ]))
    #expect(clearedActivityState.matches(.set(disabled)))
    #expect(!clearedActivityState.matches(.set(versionOnly)))
  }

  @Test func sendsActivityVersionOverChannelAndDecodesHostState() async throws {
    let file = try #require(PushVectors.file)
    let setup = await Setup()
    await setup.host.offer(features: [Push.feature])
    await setup.host.speak(4)
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    // The host answers with the version it was sent.
    let hostState: JSONValue = [
      "choices": [
        "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true,
        "details": true, "muted": [],
      ],
      "target": ["apns": true, "activityStart": true, "activityUpdate": true, "activityVersion": 3],
      "signedIn": true,
      "host": ["id": .string(file.keys.hostId), "key": .string(file.keys.hostPublicKey)],
    ]
    await setup.host.answerNotifications(hostState)

    let target = PushTarget(
      token: "a1a1", environment: .production, activityStart: "b2b2", activityUpdate: "c3c3",
      activityVersion: PushTarget.liveActivityVersion)
    let replied = try await channel.setNotifications(NotificationsUpdate(target: .set(target)))
    let sent = await setup.host.requests.last
    #expect(sent?["method"] == "notifications.set")
    #expect(
      sent?["params"]
        == [
          "target": [
            "apns": ["token": "a1a1", "environment": "production"],
            "activity": ["start": "b2b2", "update": "c3c3", "version": 3],
          ]
        ])
    #expect(replied.activityVersion == 3)
    #expect(replied.matches(.set(target)))
    await channel.stop()
  }

  @Test func keepsTheHostKeyWithTheKnownHost() async throws {
    let file = try #require(PushVectors.file)
    let setup = await Setup()
    await setup.host.offer(features: [Push.feature])
    await setup.host.speak(4)
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    await #expect(throws: PushError.unsupported) { try await channel.notifications() }
    #expect(setup.store.hosts.first?.signingKey == nil)

    await setup.host.answerNotifications(state(id: file.keys.hostId, key: file.keys.hostPublicKey))
    let read = try await channel.notifications()
    #expect(read.hostId == file.keys.hostId)
    #expect(setup.store.hosts.first?.signingKey == file.hostKey)
    #expect(setup.store.hosts.first?.signingId == file.keys.hostId)
    #expect(KnownHostStore(file: setup.store.file).hosts.first?.signingKey == file.hostKey)
    #expect(PushHosts(known: setup.store.hosts).hosts.map(\.id) == [file.keys.hostId])

    let target = PushTarget(token: "a1a1", environment: .production)
    _ = try await channel.setNotifications(NotificationsUpdate(target: .set(target), details: false))
    let sent = await setup.host.requests.last
    #expect(sent?["method"] == "notifications.set")
    #expect(
      sent?["params"]
        == ["target": ["apns": ["token": "a1a1", "environment": "production"]], "choices": ["details": false]])

    // A key that does not hash to the id is not kept.
    let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
    let strangerId = Relay.hostId(publicKey: stranger)
    await setup.host.answerNotifications(state(id: file.keys.hostId, key: stranger.base64URL))
    await #expect(throws: PushError.invalidState) { try await channel.notifications() }
    // A host not on the relay may name a new key, as long as it is the id's.
    await setup.host.answerNotifications(state(id: strangerId, key: stranger.base64URL))
    #expect(try await channel.notifications().hostId == strangerId)
    #expect(setup.store.hosts.first?.signingKey == stranger)
    await channel.stop()
  }

  @Test func refusesAKeyThatIsNotTheHostsOnTheRelay() async throws {
    let file = try #require(PushVectors.file)
    let setup = await Setup()
    await setup.host.speak(4)
    await setup.host.useRelay(HostRelay(id: file.keys.hostId, urls: []))
    let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
    await setup.host.answerNotifications(state(id: Relay.hostId(publicKey: stranger), key: stranger.base64URL))
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    await #expect(throws: PushError.invalidState) { try await channel.notifications() }
    #expect(setup.store.hosts.first?.signingKey == nil)
    await setup.host.answerNotifications(state(id: file.keys.hostId, key: file.keys.hostPublicKey))
    #expect(try await channel.notifications().hostKey == file.hostKey)
    await channel.stop()
  }
}

/// A device of the account asking to join a host, or joined, as a push.
@Suite struct DevicePush {
  @Test func readsARequestOrAJoinedDevice() throws {
    let file = try #require(PushVectors.file)
    let host = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64URL: file.keys.hostSeed)!)
    let base: JSONObject = [
      "v": 1, "host": .string(file.keys.hostId), "hostName": "Studio", "at": 1, "tag": "pair-4",
      "kind": "device-request",
    ]
    func open(_ content: JSONObject) throws -> PushContent? {
      try file.opener.open(seal(JSONEncoder().encode(JSONValue.object(content)), signer: host, to: file))
    }
    #expect(try open(base) == nil)
    var asked = base
    asked["requestId"] = 4
    let request = try #require(try open(asked))
    #expect(request.kind == .deviceRequest(requestId: 4))
    #expect(request.sessionId == nil)
    let notice = try #require(PushPresentation(request)).notice
    #expect(notice.kind == .deviceRequest && notice.requestId == "4" && notice.category == nil)
    asked["requestId"] = 0
    #expect(try open(asked) == nil)

    var joined = base
    joined["kind"] = "device-joined"
    #expect(try open(joined) == nil)
    joined["deviceId"] = "0f6e1ad3"
    let shown = try #require(try open(joined).flatMap(PushPresentation.init))
    #expect(shown.notice.kind == .deviceJoined && shown.notice.deviceId == "0f6e1ad3")
    #expect(PushNotice(userInfo: shown.notice.userInfo) == shown.notice)
  }

  @Test func offersTheChoiceOnlyFromAHostThatSendsIt() throws {
    var choices: JSONObject = [
      "permission": true, "turnEnded": true, "errors": true, "routines": false, "onlyAway": true, "details": true,
      "muted": [],
    ]
    #expect(try JSONValue.object(choices).decode(as: NotificationChoices.self).device == nil)
    choices["device"] = true
    #expect(try JSONValue.object(choices).decode(as: NotificationChoices.self).device == true)
    #expect(NotificationsUpdate(device: false).json == ["choices": ["device": false]])
  }
}

@Suite struct PushWhose {
  private func shown(
    _ kind: String,
    session: String,
    title: String?,
    botName: String = "Argus",
    mainSessionId: String? = "chat",
    extra: JSONObject = [:]
  ) throws -> PushPresentation {
    var json: JSONObject = [
      "v": 1, "host": .string(Relay.hostId(publicKey: Data("host".utf8))), "hostName": "Studio", "at": 1, "tag": "t",
      "kind": .string(kind), "sessionId": .string(session),
    ]
    if let title {
      json["title"] = .string(title)
      json["body"] = "All green"
    }
    json.merge(extra) { _, new in new }
    let content = try #require(PushContent(localJSON: .object(json)))
    var shown = try #require(PushPresentation(content))
    let face = BotFace(
      name: botName, shape: .figure, color: CardColor(hex: 0x4F5BE6), files: [:], shapes: [:], stamp: "",
      sessions: ["chat", "job"], mainSessionId: mainSessionId)
    shown.tellWhose(BotFaces(faces: ["mac/argus": face], projects: ["fix": "habit-tracker"]), content: content)
    return shown
  }

  @Test func aBotSpeaksUnderItsName() throws {
    let chat = try shown("turn-ended", session: "chat", title: "Argus")
    #expect(chat.title == "Argus")
    #expect(chat.subtitle.isEmpty)
    #expect(chat.category == PushNotice.botCategory)
    #expect(chat.notice.botKey == "mac/argus")
    let job = try shown("turn-ended", session: "job", title: "Nightly sweep")
    #expect(job.title == "Argus")
    #expect(job.subtitle == "Nightly sweep")
    #expect(job.threadIdentifier == chat.threadIdentifier)
  }

  @Test func botNotificationsStripRepeatedNameMainChatAndDoneSuffix() throws {
    // Host-formatted Bot main chat in Chinese and English with AttentionParts.
    let zhMain = try shown(
      "turn-ended",
      session: "chat",
      title: "Github Issue · 主对话 · 已完成",
      botName: "Github Issue",
      extra: ["parts": ["kind": "turn-ended", "session": "Github Issue · 主对话", "done": true, "reply": "已确认"]])
    #expect(zhMain.title == "Github Issue")
    #expect(zhMain.subtitle.isEmpty)
    #expect(zhMain.body == "已确认")

    // Legacy BotFace cache without mainSessionId still omits repeated Bot name and main-chat label.
    let zhMainLegacy = try shown(
      "turn-ended",
      session: "chat",
      title: "Github Issue · 主对话 · 已完成",
      botName: "Github Issue",
      mainSessionId: nil)
    #expect(zhMainLegacy.title == "Github Issue")
    #expect(zhMainLegacy.subtitle.isEmpty)

    let enMainLegacy = try shown(
      "turn-ended",
      session: "chat",
      title: "Github Issue · Main chat · done",
      botName: "Github Issue",
      mainSessionId: nil)
    #expect(enMainLegacy.title == "Github Issue")
    #expect(enMainLegacy.subtitle.isEmpty)

    // Renamed Bot whose old session title carries the previous name still clears main-chat subtitle.
    let renamedMain = try shown(
      "turn-ended",
      session: "chat",
      title: "Old Name · 主对话 · 已完成",
      botName: "Github Issue",
      mainSessionId: "chat")
    #expect(renamedMain.title == "Github Issue")
    #expect(renamedMain.subtitle.isEmpty)

    // Bot work session or secondary chat keeps only the clean task/chat name.
    let work = try shown(
      "turn-ended",
      session: "job",
      title: "Github Issue · Fix login · 已完成",
      botName: "Github Issue",
      extra: ["parts": ["kind": "turn-ended", "session": "Github Issue · Fix login", "done": true, "reply": "Done"]])
    #expect(work.title == "Github Issue")
    #expect(work.subtitle == "Fix login")
  }

  @Test func botAndProjectNotificationsKeepActionStatusInSubtitle() throws {
    let mainApproval = try shown(
      "permission",
      session: "chat",
      title: "Github Issue · 主对话",
      botName: "Github Issue",
      extra: ["requestId": "req-1"])
    #expect(mainApproval.title == "Github Issue")
    #expect(mainApproval.subtitle == "Needs approval")

    let mainQuestion = try shown(
      "permission",
      session: "chat",
      title: "Github Issue · 主对话",
      botName: "Github Issue",
      extra: ["requestId": "req-2", "actionKind": "question"])
    #expect(mainQuestion.title == "Github Issue")
    #expect(mainQuestion.subtitle == "Question")

    let workApproval = try shown(
      "permission",
      session: "job",
      title: "Github Issue · Fix login",
      botName: "Github Issue",
      extra: ["requestId": "req-3"])
    #expect(workApproval.title == "Github Issue")
    #expect(workApproval.subtitle == "Needs approval · Fix login")

    let workError = try shown(
      "error",
      session: "job",
      title: "Github Issue · Fix login",
      botName: "Github Issue",
      extra: ["exitCode": 2])
    #expect(workError.title == "Github Issue")
    #expect(workError.subtitle == "Error (exit 2) · Fix login")

    let projectApproval = try shown(
      "permission",
      session: "fix",
      title: "Fix the reset",
      extra: ["requestId": "req-4"])
    #expect(projectApproval.title == "Fix the reset")
    #expect(projectApproval.subtitle == "Needs approval · habit-tracker")
  }

  @Test func aProjectsSessionsStack() throws {
    let fix = try shown("turn-ended", session: "fix", title: "Fix the reset · done")
    #expect(fix.title == "Fix the reset")
    #expect(fix.subtitle == "habit-tracker")
    #expect(fix.threadIdentifier.hasSuffix("project:habit-tracker"))
    #expect(fix.category == PushNotice.sessionCategory)
  }

  @Test func regularTurnEndedDropsTrailingDoneFromTitle() throws {
    let plain = try shown("turn-ended", session: "unmapped", title: "Fix the reset · 已完成")
    #expect(plain.title == "Fix the reset")
    #expect(plain.subtitle == "Turn finished · Studio")
  }

  @Test func legacyBotFaceDecodesWithoutMainSessionId() throws {
    let legacyJSON = """
      {"name":"Argus","shape":"figure","color":{"red":0.3,"green":0.4,"blue":0.9},"files":{},"shapes":{},"stamp":"s","sessions":["chat"]}
      """
    let face = try JSONDecoder().decode(BotFace.self, from: Data(legacyJSON.utf8))
    #expect(face.name == "Argus")
    #expect(face.mainSessionId == nil)
  }

  @Test func hiddenDetailsStayHidden() throws {
    let chat = try shown("turn-ended", session: "chat", title: nil)
    #expect(!chat.title.contains("Argus"))
    #expect(chat.notice.botKey == nil)
  }

  @Test func aBotIsQuietForAnHour() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var quiet = QuietBots()
    quiet.quiet("mac/argus", now: now)
    #expect(quiet.isQuiet("mac/argus", now: now.addingTimeInterval(3599)))
    #expect(!quiet.isQuiet("mac/argus", now: now.addingTimeInterval(3601)))
    #expect(!quiet.isQuiet("mac/dev", now: now))
  }
}

@Suite struct Following {
  @Test func aFourthTakesTheOldestsPlace() {
    var follows = Follows()
    for id in ["a", "b", "c", "b", "d"] { follows.add(.session(hostId: "mac", sessionId: id)) }
    #expect(
      follows.list.map(\.subject)
        == ["b", "c", "d"].map { Follow.Subject.session(hostId: "mac", sessionId: $0) })
    follows.remove(.session(hostId: "mac", sessionId: "c"))
    #expect(follows.list.count == 2)
  }

  /// What a followed card shows already does not run a second time on the card that shows by itself.
  @Test func aCardCoversItsOwnSessionsOnly() throws {
    func session(_ id: String, _ more: [String: JSONValue] = [:]) throws -> SessionSummary {
      let json: [String: JSONValue] = [
        "id": .string(id), "agentId": "claude-code", "projectPath": "/code/habits", "scratch": false, "title": "Work",
        "status": "running", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1,
        "origin": "user", "missing": false,
      ]
      return try JSONValue.object(json.merging(more) { $1 }).decode(as: SessionSummary.self)
    }
    let own = try session("a")
    let child = try session("b", ["parentId": "a"])
    let bot: JSONValue = ["botId": "dev", "role": "main", "homeHostId": "mac"]
    let chat = try session("c", ["origin": "bot_main", "bot": bot])

    let followed = Follow.Subject.session(hostId: "mac", sessionId: "a")
    #expect(followed.covers(own, on: "mac") && followed.covers(child, on: "mac"))
    #expect(!followed.covers(chat, on: "mac") && !followed.covers(own, on: "box"))

    let project = Follow.Subject.project(hostId: "mac", path: "/code/habits")
    #expect(project.covers(own, on: "mac") && !project.covers(own, on: "box") && !project.covers(chat, on: "mac"))

    // A Bot's work on another computer is still that Bot's.
    let dev = Follow.Subject.bot(hostId: "mac", botId: "dev")
    #expect(dev.covers(chat, on: "mac") && dev.covers(chat, on: "box") && !dev.covers(own, on: "mac"))
  }
}
