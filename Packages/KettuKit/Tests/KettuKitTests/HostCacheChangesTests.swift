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
}
