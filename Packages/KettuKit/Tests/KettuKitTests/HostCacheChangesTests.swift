import Foundation
import Testing

@testable import KettuKit

private func summary(_ id: String, parentId: String? = nil, task: String? = nil, title: String = "Title")
  throws -> SessionSummary
{
  let json: JSONValue = [
    "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": .string(title),
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
    "parentId": parentId.map(JSONValue.string) ?? nil, "origin": task == nil ? "user" : "task", "description": nil,
    "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil,
    "task": task.map { ["taskId": .string($0), "stepId": "build", "roundId": "r1"] } ?? nil,
  ]
  return try json.decode()
}

private func listed(_ sessions: [SessionSummary]) -> HostCache {
  var cache = HostCache()
  cache.load(sessions: sessions, projects: [], agents: [], agentOptions: [])
  return cache
}

private func taskSummary(_ id: String, title: String = "Task") throws -> TaskSummary {
  let json: JSONValue = [
    "id": .string(id), "projectPath": "/tmp/project", "title": .string(title), "workflowId": "wf",
    "workflowName": "Workflow", "status": "running", "steps": [], "needsYou": false, "error": false,
    "running": true, "agents": [], "unread": false, "createdAt": 1, "updatedAt": 2,
  ]
  return try json.decode()
}

private func botRequest(_ id: String, botId: String, status: BotRequestStatus = .running) -> BotRequest {
  BotRequest(
    id: id, botId: botId, title: "Work",
    source: BotRequestSource(kind: .channel, channelKey: "plugin:gh:issues", channelShortLabel: "GH"),
    targetHostName: "Mac", projectPath: "/tmp/project", projectName: "project", sessionId: "s-\(id)", status: status)
}

private func reply(_ delta: SessionListDelta) -> HostListsReply {
  let away: any Error = CancellationError()
  return HostListsReply(
    sessions: .success(SessionListSync(delta: delta, sessions: delta.changed, runState: true)),
    projects: .failure(away), agents: .failure(away), agentOptions: .failure(away))
}

@Suite struct HostCacheChanges {
  @Test func namesTheSessionsEachChangeTouched() throws {
    var cache = listed([try summary("a"), try summary("b"), try summary("c")])
    let start = cache.summaryRevision
    #expect(cache.changedSessions(since: start) == [])

    cache.apply(.sessionSummary(try summary("a", title: "Renamed")))
    #expect(cache.changedSessions(since: start) == ["a"])
    cache.apply(.sessionRemoved(sessionId: "b"))
    cache.add(sessions: [try summary("d")])
    #expect(cache.changedSessions(since: start) == ["a", "b", "d"])

    // Events that change no summary leave the revision alone.
    let before = cache.summaryRevision
    cache.apply(.projectsChanged([]))
    #expect(cache.summaryRevision == before)
  }

  @Test func saysAnyMayHaveChangedAfterTheListIsReadAgain() throws {
    var cache = listed([try summary("a")])
    let start = cache.summaryRevision
    cache.apply(.sessionSummary(try summary("a", title: "Renamed")))
    cache.load(sessions: [try summary("a"), try summary("b")], projects: [], agents: [], agentOptions: [])
    #expect(cache.changedSessions(since: start) == nil)
    #expect(cache.changedSessions(since: cache.summaryRevision) == [])
  }

  @Test func saysAnyMayHaveChangedOnceItsRecordOfThemIsGone() throws {
    var cache = listed([try summary("a")])
    let start = cache.summaryRevision
    for index in 0..<40 { cache.apply(.sessionSummary(try summary("a", title: "Title \(index)"))) }
    #expect(cache.changedSessions(since: start) == nil)
    let recent = cache.summaryRevision - 1
    #expect(cache.changedSessions(since: recent) == ["a"])
  }

  @Test func namesWhatAnArchiveMovesAndTheStepsATaskTakesAlong() throws {
    var cache = listed([try summary("parent"), try summary("kid", parentId: "parent")])
    var start = cache.summaryRevision
    cache.archiveNow("parent", subSessions: false, at: 100)
    #expect(cache.changedSessions(since: start) == ["parent", "kid"])
    start = cache.summaryRevision
    cache.archiveSettled("parent", at: 100, archived: false)
    #expect(cache.changedSessions(since: start) == ["parent", "kid"])

    cache.add(sessions: [try summary("step", task: "t1")])
    start = cache.summaryRevision
    cache.apply(.taskRemoved(taskId: "t1"))
    #expect(cache.changedSessions(since: start) == ["step"])
    #expect(cache.summaries["step"] == nil)
  }

  @Test func keepsCountingWhenTheHostForgetsTheDevice() throws {
    var cache = listed([try summary("a")])
    let start = cache.summaryRevision
    cache.closed(.removed)
    #expect(cache.summaries.isEmpty)
    #expect(cache.summaryRevision > start)
    #expect(cache.changedSessions(since: start) == nil)
  }

  @Test func updatesPinnedProjectOrderOptimisticallyWhilePreservingOtherNoProjectFields() {
    var cache = HostCache()
    cache.load(
      noProject: NoProject(
        pinnedAt: 100, sessionSort: .custom, sessionOrder: ["s1"], pinnedSessionSort: .pin,
        pinnedProjectOrder: ["/a", "/b"]))
    #expect(cache.setPinnedProjectOrder(["/b", "/a"]) == true)
    #expect(cache.noProject?.pinnedProjectOrder == ["/b", "/a"])
    #expect(cache.noProject?.pinnedAt == 100)
    #expect(cache.noProject?.sessionSort == .custom)
    #expect(cache.noProject?.sessionOrder == ["s1"])
    #expect(cache.setPinnedProjectOrder(["/b", "/a"]) == false)
  }

  /// The lists are taken together once the slowest of them is in, so newer events come first.
  @Test func keepsWhatCameWhileTheSessionsWereRead() throws {
    for full in [true, false] {
      var cache = listed([try summary("a"), try summary("b"), try summary("c")])
      cache.apply(delta: SessionListDelta(revision: 10, full: false, changed: [], removed: []))

      cache.sessionsAsked()
      cache.apply(.sessionSummary(try summary("a", title: "Before the answer"), rev: 11))
      cache.apply(.sessionSummary(try summary("b", title: "After the answer"), rev: 13))
      cache.apply(.sessionRemoved(sessionId: "c", rev: 14))
      cache.apply(.sessionSummary(try summary("new", title: "Started"), rev: 15))
      let answered = [
        try summary("a", title: "As answered"), try summary("b", title: "As answered"), try summary("c"),
      ]
      cache.load(reply(SessionListDelta(revision: 12, full: full, changed: answered, removed: [])))

      #expect(cache.summaries["a"]?.title == "As answered")
      #expect(cache.summaries["b"]?.title == "After the answer")
      #expect(cache.summaries["c"] == nil)
      #expect(cache.summaries["new"]?.title == "Started")
      #expect(cache.sessionsRevision == 15)
    }
  }

  /// A connection that ends before the list is in leaves what changed while it was gone to the next.
  @Test func asksAgainForWhatNoListBrought() throws {
    var cache = listed([try summary("a"), try summary("b")])
    cache.apply(delta: SessionListDelta(revision: 10, full: false, changed: [], removed: []))
    cache.apply(.sessionSummary(try summary("a"), rev: 11))
    #expect(cache.sessionsRevision == 11)

    // `b` changed at 12 while the phone was away.
    cache.sessionsAsked()
    cache.apply(.sessionSummary(try summary("a", title: "Live"), rev: 13))
    #expect(cache.summaries["a"]?.title == "Live")
    #expect(cache.sessionsRevision == 11)

    cache.sessionsAsked()
    #expect(cache.sessionsRevision == 11)
    let missed = [try summary("a", title: "Live"), try summary("b", title: "While away")]
    cache.load(reply(SessionListDelta(revision: 13, full: false, changed: missed, removed: [])))
    #expect(cache.summaries["b"]?.title == "While away")
    cache.apply(.sessionSummary(try summary("a"), rev: 14))
    #expect(cache.sessionsRevision == 14)
  }

  /// Task events arriving while `tasks.list` waits on other reload requests survive the older list.
  @Test func keepsTaskChangesThatArrivedWhileTasksWereRead() throws {
    var cache = HostCache()
    cache.load(tasks: [try taskSummary("t1", title: "Old"), try taskSummary("t2", title: "Gone")])
    cache.add(sessions: [try summary("step-t2", task: "t2")])

    cache.listAsked(.tasks)
    cache.apply(.taskChanged(try taskSummary("t1", title: "Middle")))
    cache.apply(.taskChanged(try taskSummary("t1", title: "Updated")))
    cache.apply(.taskChanged(try taskSummary("t2", title: "Before delete")))
    cache.apply(.taskRemoved(taskId: "t2"))
    cache.apply(.taskChanged(try taskSummary("t3", title: "Started")))

    let items = try HostItems<TaskSummary>(
      try JSONValue(encoding: [try taskSummary("t1", title: "Old"), try taskSummary("t2", title: "Gone")]), id: "id")
    cache.load(tasks: items)

    #expect(cache.tasks["t1"]?.title == "Updated")
    #expect(cache.tasks["t2"] == nil)
    #expect(cache.summaries["step-t2"] == nil)
    #expect(cache.tasks["t3"]?.title == "Started")

    // Once answered, a later list is not overwritten by the earlier round's events.
    cache.load(tasks: [try taskSummary("t1", title: "Later")])
    #expect(cache.tasks["t1"]?.title == "Later")
    #expect(cache.tasks["t3"] == nil)
  }

  /// Bot and request events arriving while `bots.list` waits survive the older list.
  @Test func keepsBotAndRequestChangesThatArrivedWhileBotsWereRead() throws {
    var cache = HostCache()
    let oldB1 = BotView(id: "b1", name: "Old B1", handle: "b1")
    let oldB2 = BotView(id: "b2", name: "Old B2", handle: "b2")
    let oldReq1 = botRequest("r1", botId: "b1", status: .running)
    let oldReq2 = botRequest("r2", botId: "b2", status: .running)
    cache.load(bots: BotList(bots: [oldB1, oldB2], requests: [oldReq1, oldReq2]))

    cache.listAsked(.bots)
    cache.apply(.botChanged(BotView(id: "b1", name: "Middle B1", handle: "b1")))
    cache.apply(.botChanged(BotView(id: "b1", name: "Renamed B1", handle: "b1")))
    cache.apply(.botRequest(botRequest("r1", botId: "b1", status: .delivered)))
    cache.apply(.botRequest(botRequest("r3", botId: "b1", status: .waitingUser)))
    cache.apply(.botRequest(botRequest("r4", botId: "b2", status: .waitingUser)))
    cache.apply(.botRemoved(botId: "b2"))
    cache.apply(.botChanged(BotView(id: "b3", name: "New B3", handle: "b3")))
    let liveChannel = BotChannelView(
      channelKey: "plugin:tg:bot", pluginId: "tg", pluginTitle: "Telegram", channelId: "bot",
      title: ["en": "Telegram"], shortLabel: "TG", state: .connected, detail: "@dev_bot")
    cache.apply(.botChannelsChanged([liveChannel]))

    cache.load(bots: BotList(bots: [oldB1, oldB2], requests: [oldReq1, oldReq2], channels: []))

    #expect(cache.bots["b1"]?.name == "Renamed B1")
    #expect(cache.bots["b2"] == nil)
    #expect(cache.bots["b3"]?.name == "New B3")
    #expect(cache.botRequests["r1"]?.status == .delivered)
    #expect(cache.botRequests["r2"] == nil)
    #expect(cache.botRequests["r3"]?.status == .waitingUser)
    #expect(cache.botRequests["r4"] == nil)
    #expect(cache.botChannels == [liveChannel])

    // Once answered, a later list is not overwritten by the earlier round's events.
    cache.load(bots: BotList(bots: [BotView(id: "b1", name: "Later B1", handle: "b1")], requests: []))
    #expect(cache.bots["b1"]?.name == "Later B1")
    #expect(cache.bots["b3"] == nil)
    #expect(cache.botRequests.isEmpty)
  }

  /// Overlapping `bots.list` reads (e.g. `readLists` + `refreshBots`) keep the buffer until every
  /// in-flight read finishes, so a removal after the first answer is not undone by the older second.
  @Test func overlappingBotReadsKeepRemovalsUntilAllInFlightReadsFinish() {
    var cache = HostCache()
    let oldB1 = BotView(id: "b1", name: "Old B1", handle: "b1")
    let oldB2 = BotView(id: "b2", name: "Old B2", handle: "b2")
    let oldReq2 = botRequest("r2", botId: "b2", status: .running)
    cache.load(bots: BotList(bots: [oldB1, oldB2], requests: [oldReq2]))

    // Reconnect reload starts, then refreshBots joins without clearing the buffer.
    _ = cache.listAsked(.bots, reset: true)
    cache.apply(.botChanged(BotView(id: "b1", name: "Renamed B1", handle: "b1")))
    let refreshEpoch = cache.listAsked(.bots, reset: false)

    // First response (`refreshBots`) arrives, then `b2` is removed while `readLists` is still in flight.
    cache.load(bots: BotList(bots: [BotView(id: "b1", name: "Renamed B1", handle: "b1"), oldB2], requests: [oldReq2]))
    cache.apply(.botRemoved(botId: "b2"))
    #expect(cache.bots["b2"] == nil)

    // Second, older response (`readLists`) arrives containing `oldB1` and `oldB2`: `b2` stays removed.
    cache.load(bots: BotList(bots: [oldB1, oldB2], requests: [oldReq2]))
    #expect(cache.bots["b1"]?.name == "Renamed B1")
    #expect(cache.bots["b2"] == nil)
    #expect(cache.botRequests["r2"] == nil)

    // After both reads finish, the buffer is gone and a subsequent read is applied cleanly.
    cache.load(bots: BotList(bots: [BotView(id: "b1", name: "Fresh B1", handle: "b1")], requests: []))
    #expect(cache.bots["b1"]?.name == "Fresh B1")

    // A failed read decrements in-flight count and ignores stale epochs after a reconnect reset.
    let failedEpoch = cache.listAsked(.bots, reset: true)
    let joinedEpoch = cache.listAsked(.bots, reset: false)
    #expect(joinedEpoch == failedEpoch)
    cache.apply(.botRemoved(botId: "b1"))
    cache.listFailed(.bots, epoch: joinedEpoch)
    // One read still in flight, so removal is still replayed when it answers.
    cache.load(bots: BotList(bots: [oldB1], requests: []))
    #expect(cache.bots["b1"] == nil)

    // A stale failure from an earlier epoch must not clear a newer reconnect read.
    let newEpoch = cache.listAsked(.bots, reset: true)
    cache.apply(.botRemoved(botId: "b2"))
    cache.listFailed(.bots, epoch: refreshEpoch)
    #expect(newEpoch != refreshEpoch)
    cache.load(bots: BotList(bots: [oldB2], requests: []))
    #expect(cache.bots["b2"] == nil)
  }
}
