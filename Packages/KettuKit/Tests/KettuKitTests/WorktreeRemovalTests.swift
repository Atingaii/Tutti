import Foundation
import Synchronization
import Testing

@testable import KettuKit

// What removing a worktree would lose, as the agent host sends it (`src/shared/git.ts`), and the
// answer it checks against that (`src/agent-host/validate/git.ts`).

/// Answers each method with its next result, the last one again once they ran out.
private final class ScriptedChannel: HostChannel {
  private let script: Mutex<[String: [Result<JSONValue, HostRequestError>]]>
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ script: [String: [Result<JSONValue, HostRequestError>]]) {
    self.script = Mutex(script)
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    let next = script.withLock { script -> Result<JSONValue, HostRequestError>? in
      guard let results = script[method] else { return nil }
      if results.count > 1 { script[method]?.removeFirst() }
      return results.first
    }
    return try (next ?? .success(.null)).get()
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let conflict = Result<JSONValue, HostRequestError>.failure(HostRequestError(code: "conflict", message: ""))

private func state(_ more: JSONObject = [:]) -> JSONObject {
  let clean: JSONObject = [
    "exists": true, "branchExists": true, "head": "a1", "uncommitted": 0, "unpushed": 0, "merged": false,
    "checkout": "a1",
  ]
  return clean.merging(more) { $1 }
}

private func inspection(_ more: JSONObject = [:]) throws -> WorktreeInspection {
  try JSONValue.object(state(more)).decode()
}

/// Two commits made with a detached HEAD, which no branch has.
private let detached: JSONObject = [
  "checkout": "d2", "unsavedHead": true,
  "unsaved": [
    "branch": nil, "count": 2,
    "commits": [["oid": "d2", "subject": "Second try"], ["oid": "d1", "subject": "First try"]],
  ],
]

private let removedSession: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "scratch": false, "title": nil, "status": "ready",
  "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user",
  "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil,
  "worktree": [
    "path": "/w", "branch": "kettu/x", "base": "main", "baseOid": "o", "state": "removed",
    "saved": [["repo": "/p", "ref": "refs/kettu/removed/20261224T000000Z-kettu-x-d2", "count": 2, "until": 5]],
  ],
]

@Suite struct WorktreeInspections {
  @Test func tellsCommitsApartByWhatKeepsThem() throws {
    let lost = try inspection(detached)
    #expect(lost.isAtStake && lost.choice == .atStake)
    #expect(lost.commits().lost == 2)
    #expect(lost.commits().lostNewest.map(\.subject) == ["Second try", "First try"])
    #expect(!lost.commits().unknown)

    let elsewhere = try inspection([
      "checkout": "o1", "unsavedHead": true,
      "unsaved": ["branch": "spike", "count": 1, "commits": [["oid": "o1", "subject": "Spike"]]],
    ])
    #expect(elsewhere.commits().elsewhere == [.init(branch: "spike", count: 1)])
    #expect(elsewhere.commits().lost == 0)

    let own = try inspection(["unpushed": 1, "commits": [["oid": "a1", "subject": "Mine"]]])
    #expect(own.commits().onBranch == 1 && own.commits().lost == 0)
    // A discard takes the branch along.
    #expect(own.commits(droppingBranch: true).lostNewest.map(\.oid) == ["a1"])
    #expect(own.commits(droppingBranch: true).onBranch == 0)
  }

  @Test func offersNothingToLoseOnlyWhenEverythingIsKept() throws {
    let merged = try inspection(["unpushed": 3, "merged": true])
    #expect(!merged.isAtStake && merged.choice == .branch)
    #expect(try inspection().choice == .worktree)
    #expect(try inspection(["unlisted": true]).commits().unknown)
    // A checkout that cannot be read has no list of commits.
    let unreadable = try inspection(["checkout": nil, "unsavedHead": true])
    #expect(unreadable.isAtStake && unreadable.commits().unknown)
    let away = try inspection(["exists": false, "checkout": nil, "unreachable": true])
    #expect(away.isUnreachable && away.isAtStake)
  }

  @Test func readsAnOlderHostsAnswerAsBefore() throws {
    let older: WorktreeInspection = try JSONValue.object([
      "exists": true, "branchExists": true, "head": nil, "uncommitted": 1, "unpushed": 2, "merged": false,
      "others": ["s2"],
    ]).decode()
    #expect(!older.saysWhatIsLost)
    #expect(older.others == ["s2"])
    #expect(older.choice == .atStake && older.commits().onBranch == 2)
    #expect(
      older.expected
        == [
          "exists": true, "branchExists": true, "head": nil, "uncommitted": 1, "unpushed": 2, "merged": false,
        ])
    // Hosts before that refusal sent these two already, so they do not tell a newer one.
    let flagged: WorktreeInspection = try JSONValue.object([
      "exists": true, "branchExists": true, "head": "a", "uncommitted": 0, "unpushed": 0, "merged": true,
      "unsavedHead": true, "unlisted": true, "others": [],
    ]).decode()
    #expect(!flagged.saysWhatIsLost)
    #expect(try inspection().saysWhatIsLost)
  }

  @Test func sendsBackEveryRepositoryAsShown() throws {
    let one = state(["repo": "/p/one", "path": "/w/one", "uncommitted": 2])
    let two = state(["repo": "/p/two", "path": "/w/two"]).merging(detached) { $1 }
    let several: WorktreeInspection = try JSONValue.object(
      state([
        "checkout": nil, "uncommitted": 2, "unsavedHead": true, "repositories": [.object(one), .object(two)],
      ])
    ).decode()
    #expect(several.saysWhatIsLost)
    #expect(several.commits().lost == 2)
    let shown: JSONObject = [
      "exists": true, "branchExists": true, "head": "a1", "uncommitted": 2, "unpushed": 0, "merged": false,
    ]
    #expect(
      several.expected
        == .object(
          shown.merging([
            "unsavedHead": true,
            "repositories": [
              .object(shown.merging(["checkout": "a1", "repo": "/p/one", "path": "/w/one"]) { $1 }),
              .object(
                shown.merging([
                  "uncommitted": 0, "checkout": "d2", "unsavedHead": true, "repo": "/p/two", "path": "/w/two",
                ]) { $1 }),
            ],
          ]) { $1 }))
  }
}

@MainActor @Suite struct WorktreeRemovals {
  private func question(_ client: HostClient) -> WorktreeRemoval {
    WorktreeRemoval {
      try await client.inspectWorktree("s1")
    } remove: { shown in
      let next = try await client.removeWorktree("s1", deleteBranch: false, inspected: shown)
      return WorktreeRemoved(text: "Removed", saved: next.worktree?.saved ?? [])
    }
  }

  @Test func removesWithExactlyWhatWasShownAndSaysWhereTheCommitsAre() async throws {
    let channel = ScriptedChannel([
      "worktrees.inspect": [.success(.object(state(detached)))],
      "worktrees.remove": [.success(.object(removedSession))],
    ])
    let removal = question(HostClient(channel: channel))
    await removal.read()
    await removal.answer()
    #expect(removal.removed?.saved.map(\.ref) == ["refs/kettu/removed/20261224T000000Z-kettu-x-d2"])
    #expect(removal.removed?.saved.first?.count == 2)
    #expect(channel.requests.map(\.method) == ["worktrees.inspect", "worktrees.remove"])
    #expect(
      channel.requests.last?.params["expected"]
        == [
          "exists": true, "branchExists": true, "head": "a1", "uncommitted": 0, "unpushed": 0, "merged": false,
          "checkout": "d2", "unsavedHead": true,
        ])
  }

  @Test func readsAgainAfterARefusalAndWaitsForANewAnswer() async throws {
    let channel = ScriptedChannel([
      "worktrees.inspect": [.success(.object(state())), .success(.object(state(["uncommitted": 1])))],
      "worktrees.remove": [conflict, .success(.object(removedSession))],
    ])
    let removal = question(HostClient(channel: channel))
    await removal.read()
    #expect(removal.inspected?.choice == .worktree)
    await removal.answer()
    // It shows the new state and sends nothing by itself.
    #expect(removal.changed && removal.removed == nil && !removal.removing)
    #expect(removal.inspected?.uncommitted == 1)
    #expect(channel.requests.map(\.method) == ["worktrees.inspect", "worktrees.remove", "worktrees.inspect"])
    await removal.answer()
    #expect(removal.removed != nil && !removal.changed)
    #expect(channel.requests.last?.params["expected"]?["uncommitted"] == 1)
  }

  @Test func saysWhyWhenItCannotBeReadAgainOrRemoved() async throws {
    let gone = HostRequestError(code: "git_error", message: "no such repository")
    let lost = ScriptedChannel([
      "worktrees.inspect": [.success(.object(state())), .failure(gone)], "worktrees.remove": [conflict],
    ])
    let unread = question(HostClient(channel: lost))
    await unread.read()
    await unread.answer()
    #expect(unread.unread != nil && unread.inspected == nil && !unread.changed)
    // Nothing is sent without something shown.
    await unread.answer()
    #expect(lost.requests.count(where: { $0.method == "worktrees.remove" }) == 1)

    let refused = ScriptedChannel([
      "worktrees.inspect": [.success(.object(state()))], "worktrees.remove": [.failure(gone)],
    ])
    let failed = question(HostClient(channel: refused))
    await failed.read()
    await failed.answer()
    #expect(failed.failure != nil && failed.inspected != nil && failed.removed == nil)
  }
}

@Suite struct WorktreeRemovalRequests {
  private let request: JSONValue = [
    "id": "r1", "botId": "b1", "status": "done", "title": "Work", "projectPath": "/p", "worktree": true,
  ]

  @Test func discardsABotsWorkWithWhatWasShown() async throws {
    let channel = ScriptedChannel(["bots.deliveryAction": [.success(request)]])
    let client = HostClient(channel: channel)
    _ = try? await client.botDeliveryAction(requestId: "r1", action: .discard)
    #expect(channel.requests.last?.params == ["requestId": "r1", "action": "discard"])
    let shown = try inspection(detached)
    _ = try? await client.botDeliveryAction(requestId: "r1", action: .discard, inspected: shown)
    #expect(
      channel.requests.last?.params == ["requestId": "r1", "action": "discard", "expected": shown.expected])
  }

  @Test func readsOneSession() async throws {
    let channel = ScriptedChannel([
      "sessions.summary": [.success(["summary": .object(removedSession)]), .success(["summary": nil])]
    ])
    let client = HostClient(channel: channel)
    #expect(try await client.session("s1")?.worktree?.saved?.count == 1)
    #expect(try await client.session("s1") == nil)
  }

  @Test func asksAboutATasksWorktreeByItsBranch() async throws {
    let channel = ScriptedChannel(["tasks.inspectWorktree": [.success(.object(state(["uncommitted": 1])))]])
    let client = HostClient(channel: channel)
    let shown = try await client.inspectTaskWorktree(taskId: "t1", lane: "l2")
    #expect(shown.uncommitted == 1 && shown.others.isEmpty)
    _ = try? await client.removeTaskWorktree(taskId: "t1", lane: "l2", inspected: shown)
    #expect(channel.requests.map(\.method) == ["tasks.inspectWorktree", "tasks.removeWorktree"])
    #expect(channel.requests.first?.params == ["taskId": "t1", "lane": "l2"])
    #expect(channel.requests.last?.params == ["taskId": "t1", "lane": "l2", "expected": shown.expected])
  }
}
