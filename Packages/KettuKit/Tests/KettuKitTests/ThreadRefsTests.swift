import Foundation
import Testing

@testable import KettuKit

// Cases of the hosts' `thread-refs.test.ts` and `bot-session-mentions.test.ts`.

private let sessionId = "4f0d6c2e-6a1b-4c55-9a7e-0f3b8f2d9c11"
private let otherId = "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d"
private let requestId = "req-fb4e94798588"
private let hostId = "0123456789abcdef0123456789abcdef"

private func session(_ changes: [String: Any] = [:]) throws -> SessionSummary {
  let base: [String: Any] = [
    "id": sessionId, "agentId": "claude-code", "projectPath": "/srv/app", "scratch": false, "status": "ready",
    "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1, "origin": "user", "missing": false,
  ]
  let data = try JSONSerialization.data(withJSONObject: base.merging(changes) { $1 })
  return try JSONDecoder().decode(SessionSummary.self, from: data)
}

private func request(
  _ status: BotRequestStatus = .queued, sessionId: String? = nil, targetHostId: String? = nil,
  delivery: BotDelivery? = nil
) -> BotRequest {
  BotRequest(
    id: requestId, botId: "bot-1", title: "Job", targetHostId: targetHostId, sessionId: sessionId, status: status,
    updatedAt: 1, delivery: delivery)
}

private func source(
  _ id: String = "here", hosts: Set<String> = [], sessions: [SessionSummary] = [], requests: [BotRequest] = []
) -> ThreadRefSource {
  let work = ThreadRefs.workBySession(requests)
  return ThreadRefSource(
    id: id, hostIds: hosts, session: { id in sessions.first { $0.id == id } },
    request: { id in requests.first { $0.id == id } }, work: { work[$0] })
}

@Suite struct ThreadRefsTests {
  @Test func readsALinkWithAndWithoutItsComputer() {
    #expect(
      ThreadRefs.parse(link: "kettu://session/\(sessionId)") == ThreadRefTarget(kind: .session, id: sessionId))
    let remote = ThreadRefTarget(kind: .request, id: requestId, hostId: hostId)
    #expect(ThreadRefs.parse(link: "kettu://request/\(hostId)/\(requestId)") == remote)
    #expect(ThreadRefs.parse(link: remote.link) == remote)
  }

  @Test(arguments: [
    "kettu://session/",
    "kettu://session//\(sessionId)",
    "kettu://session/\(hostId)/\(sessionId)/more",
    "kettu://session/../settings",
    "kettu://session/%2e%2e",
    "kettu://session/\(sessionId)?prompt=run",
    "kettu://session/\(sessionId)#x",
    "kettu://session/\(sessionId)\n",
    "kettu://session?host=\(hostId)&id=\(sessionId)",
    "kettu://request/req-fb4e9479",
    "kettu://request/req-FB4E94798588",
    "kettu://project/\(sessionId)",
    "KETTU://session/\(sessionId)",
    "https://session/\(sessionId)",
  ])
  func refusesAnyOtherLink(_ link: String) {
    #expect(ThreadRefs.parse(link: link) == nil)
  }

  @Test func inlineCodeIsAReferenceOnlyForAListedRecord() throws {
    let lists = [source(sessions: [try session()], requests: [request()])]
    func promoted(_ code: String) -> ThreadRefRecord? {
      ThreadRefs.parse(inlineCode: code).flatMap { ThreadRefs.find($0, in: lists) }
    }
    #expect(promoted(sessionId)?.session?.id == sessionId)
    #expect(promoted(sessionId.uppercased())?.session?.id == sessionId)
    #expect(promoted(requestId)?.request?.id == requestId)
    #expect(promoted(otherId) == nil)
    #expect(promoted("req-000000000000") == nil)
  }

  @Test(arguments: [
    "c55724297a", "c557242", "fb4e94798588", "constructor", "see \(requestId)", "\(requestId)\n\(sessionId)",
  ])
  func leavesOtherCodeAlone(_ code: String) {
    #expect(ThreadRefs.parse(inlineCode: code) == nil)
  }

  @Test func knowsASessionOffTheListByItsRequest() throws {
    let work = request(.delivered, sessionId: sessionId)
    let target = try #require(ThreadRefs.parse(link: "kettu://session/\(sessionId)"))
    let found = ThreadRefs.find(target, in: [source(requests: [work])])
    #expect(found == ThreadRefRecord(session: nil, request: work, hostId: "here", homeId: "here"))
  }

  @Test func holdsALinkToTheComputerItNames() throws {
    let target = try #require(ThreadRefs.parse(link: "kettu://session/\(hostId)/\(sessionId)"))
    let listed = [try session()]
    #expect(ThreadRefs.find(target, in: [source(hosts: [hostId], sessions: listed)]) != nil)
    #expect(ThreadRefs.find(target, in: [source(hosts: ["another"], sessions: listed)]) == nil)
    #expect(ThreadRefs.find(target, in: [source(sessions: listed)]) == nil)
  }

  @Test func findsARequestsSessionOnTheComputerItRunsOn() throws {
    let work = request(.running, sessionId: sessionId, targetHostId: hostId)
    let home = source("home", requests: [work])
    let there = source("there", hosts: [hostId], sessions: [try session()])
    let target = ThreadRefTarget(kind: .request, id: requestId, hostId: hostId)
    let found = try #require(ThreadRefs.find(target, in: [home, there]))
    #expect(found.session?.id == sessionId)
    #expect(found.hostId == "there")
    #expect(found.homeId == "home")
    // Without that computer paired the job is still known, by the one that keeps it.
    let alone = try #require(ThreadRefs.find(target, in: [home]))
    #expect(alone.session == nil)
    #expect(alone.hostId == nil)
  }

  @Test func showsTheLiveTitleOnlyForABareLabel() {
    let target = ThreadRefTarget(kind: .request, id: requestId)
    for label in ["", " ", requestId, sessionId, "kettu://request/\(requestId)"] {
      #expect(ThreadRefs.isBare(label: label, of: target))
    }
    #expect(!ThreadRefs.isBare(label: "the review I started", of: target))
  }

  @Test(arguments: [
    (BotRequestStatus.queued, ThreadRefMark.queued), (.waitingHost, .queued), (.received, .running),
    (.running, .running), (.waitingUser, .waiting), (.approvalTimeout, .waiting), (.delivered, .done),
    (.failed, .failed), (.cancelled, .idle), (.expired, .idle),
  ])
  func marksARequest(_ status: BotRequestStatus, _ mark: ThreadRefMark) {
    #expect(ThreadRefMark(request(status)) == mark)
  }

  @Test func marksDeliveredWorkThatWaitsForAChoice() {
    var delivery = BotDelivery(summary: "Done")
    #expect(ThreadRefMark(request(.delivered, delivery: delivery)) == .waiting)
    delivery.passedAt = 5
    #expect(ThreadRefMark(request(.delivered, delivery: delivery)) == .done)
    delivery = BotDelivery(summary: "Done", steps: [BotDeliveryStep(kind: .merge, state: .done)])
    #expect(ThreadRefMark(request(.delivered, delivery: delivery)) == .done)
  }

  @Test func marksASession() throws {
    let still = ["commands": 1, "subagents": 0, "reportsBack": true] as [String: Any]
    let cases: [([String: Any], ThreadRefMark)] = [
      ([:], .idle),
      (["status": "closed", "attention": "unread"], .idle),
      (["status": "starting"], .running),
      (["status": "running"], .running),
      (["status": "running", "phase": "waiting_background"], .background),
      (["status": "running", "phase": "waiting_background", "stillRunning": NSNull()], .idle),
      (["stillRunning": still], .background),
      (["interrupted": ["at": 5]], .interrupted),
      (["interrupted": NSNull()], .idle),
      (["status": "running", "permissionCount": 1], .waiting),
      (["status": "awaiting_permission"], .waiting),
      (["status": "auth_required"], .waiting),
      (["status": "failed"], .failed),
      (["attention": "error"], .failed),
    ]
    for (changes, mark) in cases {
      #expect(ThreadRefMark(try session(changes)) == mark, "\(changes)")
    }
    // What a device saved of a summary reads the same again.
    let saved = try JSONEncoder().encode(
      session(["status": "running", "phase": "waiting_background", "stillRunning": NSNull()]))
    #expect(ThreadRefMark(try JSONDecoder().decode(SessionSummary.self, from: saved)) == .idle)
  }
}

@Suite struct SessionMentionsTests {
  private static let general =
    "Referenced sessions (the user picked these; read them with get_session / read_session_history and message them with send_message, using the exact id):"
  private static let single =
    "Referenced project session (use `get_session`, `read_session_history`, or `send_message` with exact `id`):"
  private static let plural = single.replacingOccurrences(of: "session (", with: "sessions (")
  private static let first =
    #"- [Fix \[OAuth\] redirect](kettu://session/sess_01abc) (`sessionId`: `sess_01abc`, `project`: `/Users/dev/kettu`)"#
  private static let second =
    "- [Run CI checks](kettu://session/sess_02xyz) (`sessionId`: `sess_02xyz`, `project`: `/srv/app`, `host`: `\(hostId)`, `hostName`: `Linux Server`, `status`: `running`)"

  private func message(_ text: String, _ header: String, _ lines: String...) -> String {
    ([text, "", header] + lines).joined(separator: "\n")
  }

  @Test(arguments: [general, single, plural])
  func readsTheBlockUnderEachHeader(_ header: String) throws {
    let text = #"Compare "Fix [OAuth] redirect" and "Run CI checks""#
    let read = try #require(SessionMentions(message(text, header, Self.first, Self.second)))
    #expect(read.text == text)
    #expect(
      read.sessions == [
        SessionMention(
          sessionId: "sess_01abc", projectPath: "/Users/dev/kettu", projectName: "kettu",
          title: "Fix [OAuth] redirect"),
        SessionMention(
          sessionId: "sess_02xyz", hostId: hostId, hostName: "Linux Server", projectPath: "/srv/app",
          projectName: "app", title: "Run CI checks"),
      ])
    let pieces = try #require(read.pieces(of: read.placed))
    #expect(pieces == [.words("Compare "), .session(0), .words(" and "), .session(1)])
    #expect(read.restored(read.placed) == text)
  }

  @Test func leavesABrokenBlockAsText() {
    let broken = [
      message("hello", Self.single, "- malformed"),
      message("hello", Self.single),
      message("hello", Self.single, Self.first, "and more words"),
      message("hello", "Referenced sessions:", Self.first),
      "hello\n\(Self.single)\n\(Self.first)",
      message("hello", Self.single, Self.first.replacingOccurrences(of: "`: `sess_01abc", with: "`: `sess_other")),
      message("hello", Self.single, String(Self.first.dropLast())),
      message("hello", Self.single, Self.first.replacingOccurrences(of: "sess_01abc", with: "../settings")),
      "plain message",
    ]
    for text in broken {
      #expect(SessionMentions(text) == nil)
      #expect(SessionMentions.visibleText(text) == text)
    }
  }

  @Test func keepsEverySessionWithNoPlaceInTheText() throws {
    let read = try #require(SessionMentions(message("Look at these", Self.general, Self.first, Self.second)))
    #expect(read.pieces(of: read.placed) == [.words("Look at these\n\n"), .session(0), .words(" "), .session(1)])
    let alone = try #require(SessionMentions("\(Self.general)\n\(Self.first)\n"))
    #expect(alone.text.isEmpty)
    #expect(alone.pieces(of: alone.placed) == [.session(0)])
  }

  @Test func sessionsOfOneTitleTakeItsPlacesInOrder() throws {
    let line = { (id: String) in "- [Twin](kettu://session/\(id)) (`sessionId`: `\(id)`, `project`: `none`)" }
    let text = #""Twin", "Twin" and "Twin""#
    let read = try #require(SessionMentions(message(text, Self.general, line("a"), line("b"))))
    #expect(read.sessions.map(\.projectPath) == ["", ""])
    #expect(
      read.pieces(of: read.placed) == [.session(0), .words(", "), .session(1), .words(#" and "Twin""#)])
  }
}
