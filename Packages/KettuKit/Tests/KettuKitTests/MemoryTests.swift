import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Settings › Memory's calls as the agent host reads them (`src/shared/agent-host.ts`) and their
// results as `src/shared/memory.ts` shapes them.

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

private let agentEntry: JSONValue = [
  "id": "report-tests-need-a-fresh-database", "title": "Report tests need a fresh database",
  "description": "Reset habits_test before pnpm test:report; the shared one drifts",
  "body": "Run `pnpm db:reset --test` first.\n\n- Then `pnpm test:report`.", "createdAt": 1_763_100_000_000,
  "updatedAt": 1_763_200_000_000, "source": ["agentId": "claude-code", "sessionId": "s_01"],
]

private let userEntry: JSONValue = [
  "id": "reply-in-simplified-chinese", "title": "Reply in Simplified Chinese",
  "description": "Chat replies are Chinese; code stays English", "body": "", "createdAt": 1_763_000_000_000,
  "updatedAt": 1_763_000_000_500, "source": ["agentId": nil, "sessionId": nil],
]

private let overview: JSONValue = [
  "enabled": true, "global": [userEntry],
  "projects": [
    ["path": "/Users/a/code/habit-tracker", "name": "habit-tracker", "count": 24],
    ["path": "/Users/a/code/dotfiles", "name": "dotfiles", "count": 0],
  ],
  "importable": 75,
]

private let scan: JSONValue = [
  "sources": [
    [
      "agentId": "claude-code", "agentName": "Claude Code", "project": "/Users/a/code/habit-tracker",
      "projectName": "habit-tracker",
      "entries": [
        ["key": "k1", "title": "Prefers small pull requests", "description": "One concern per PR", "aboutUser": true],
        ["key": "k2", "title": "Seed data lives in fixtures", "description": "", "aboutUser": false],
      ],
    ],
    [
      "agentId": "claude-code~work", "agentName": "Work", "project": "/Users/a/code/dotfiles",
      "projectName": "dotfiles",
      "entries": [["key": "k3", "title": "Uses Neovim", "description": "Opens files with nvim", "aboutUser": true]],
    ],
  ]
]

@Suite struct MemoryDecoding {
  @Test func readsTheOverviewWithItsEntriesAndProjects() throws {
    let read: MemoryOverview = try overview.decode()
    #expect(read.enabled)
    #expect(read.importable == 75)
    #expect(read.projects.map(\.name) == ["habit-tracker", "dotfiles"])
    #expect(read.projects.first?.count == 24)
    let entry = try #require(read.global.first)
    #expect(entry.id == "reply-in-simplified-chinese")
    #expect(entry.body.isEmpty)
    #expect(entry.source.agentId == nil && entry.source.sessionId == nil)
    #expect(!entry.changedSinceWritten)
  }

  @Test func readsWhoWroteAnEntryAndWhetherItChangedSince() throws {
    let entry: MemoryEntry = try agentEntry.decode()
    #expect(entry.source == MemorySource(agentId: "claude-code", sessionId: "s_01"))
    #expect(entry.createdAt == 1_763_100_000_000)
    #expect(entry.changedSinceWritten)
  }

  @Test func toleratesMissingOptionalFields() throws {
    let entry: MemoryEntry = try (["id": "a", "title": "A", "updatedAt": 5] as JSONValue).decode()
    #expect(entry.description.isEmpty && entry.body.isEmpty)
    #expect(entry.createdAt == 5)
    #expect(entry.source == MemorySource())
    let bare: MemoryOverview = try (["enabled": false] as JSONValue).decode()
    #expect(!bare.enabled && bare.global.isEmpty && bare.projects.isEmpty && bare.importable == 0)
  }

  @Test func readsTheImportScanAndItsResult() throws {
    let read: MemoryImportScan = try scan.decode()
    #expect(read.count == 3)
    #expect(read.sources.map(\.agentName) == ["Claude Code", "Work"])
    #expect(read.sources.flatMap(\.entries).filter(\.aboutUser).map(\.key) == ["k1", "k3"])
    let result: MemoryImportResult = try (["imported": 72, "skipped": 3, "global": 1] as JSONValue).decode()
    #expect(result.imported == 72 && result.skipped == 3 && result.global == 1)
  }

  @Test func namesTheHostsRefusals() {
    let secret = HostRequestError(code: "invalid_params", message: "This seems to hold a key.", reason: "memory_secret")
    #expect(MemoryRefusal(secret) == .secret)
    #expect(MemoryRefusal(HostRequestError(code: "conflict", message: "", reason: "memory_full")) == .full)
    #expect(MemoryRefusal(HostRequestError(code: "not_found", message: "")) == nil)
    #expect(MemoryRefusal(CancellationError()) == nil)
  }
}

@Suite struct MemoryRequests {
  @Test func readsTheOverviewAndALayerByScope() async throws {
    let channel = RecordingChannel(["memory.overview": overview, "memory.list": [agentEntry]])
    let client = HostClient(channel: channel)
    _ = try await client.memoryOverview()
    let entries = try await client.memoryEntries(.project("/Users/a/code/habit-tracker"))
    _ = try await client.memoryEntries(.global)
    #expect(entries.map(\.id) == ["report-tests-need-a-fresh-database"])
    #expect(channel.requests.map(\.method) == ["memory.overview", "memory.list", "memory.list"])
    #expect(channel.requests[1].params == ["scope": ["layer": "project", "project": "/Users/a/code/habit-tracker"]])
    #expect(channel.requests[2].params == ["scope": ["layer": "global"]])
  }

  @Test func savesANewEntryWithANullIdAndAnExistingOneByItsId() async throws {
    let channel = RecordingChannel(["memory.save": agentEntry])
    let client = HostClient(channel: channel)
    let draft = MemoryDraft(title: "Prefers pnpm", description: "Never npm or yarn", body: "Use `pnpm`.")
    let saved = try await client.saveMemory(.global, id: nil, draft: draft)
    #expect(saved.id == "report-tests-need-a-fresh-database")
    _ = try await client.saveMemory(.project("/p"), id: "prefers-pnpm", draft: draft)
    let body: JSONValue = ["title": "Prefers pnpm", "description": "Never npm or yarn", "body": "Use `pnpm`."]
    #expect(channel.requests.map(\.method) == ["memory.save", "memory.save"])
    #expect(channel.requests[0].params == ["scope": ["layer": "global"], "id": nil, "draft": body])
    #expect(
      channel.requests[1].params == [
        "scope": ["layer": "project", "project": "/p"], "id": "prefers-pnpm", "draft": body,
      ])
  }

  @Test func removesMovesAndSwitches() async throws {
    let channel = RecordingChannel(["memory.moveToGlobal": agentEntry])
    let client = HostClient(channel: channel)
    try await client.removeMemory(.project("/p"), id: "a")
    let moved = try await client.moveMemoryToGlobal(project: "/p", id: "b")
    try await client.setMemoryEnabled(false)
    #expect(moved.title == "Report tests need a fresh database")
    #expect(channel.requests.map(\.method) == ["memory.remove", "memory.moveToGlobal", "memory.setEnabled"])
    #expect(channel.requests[0].params == ["scope": ["layer": "project", "project": "/p"], "id": "a"])
    #expect(channel.requests[1].params == ["project": "/p", "id": "b"])
    #expect(channel.requests[2].params == ["enabled": false])
  }

  @Test func importsTheSourcesGivenWithTheKeysTickedForGlobal() async throws {
    let channel = RecordingChannel([
      "memory.importScan": scan, "memory.import": ["imported": 2, "skipped": 0, "global": 1],
    ])
    let client = HostClient(channel: channel)
    let read = try await client.memoryImportScan()
    let result = try await client.importMemory([read.sources[0]], global: ["k1"])
    #expect(result.imported == 2 && result.global == 1)
    #expect(channel.requests.map(\.method) == ["memory.importScan", "memory.import"])
    #expect(channel.requests[0].params == .null)
    #expect(
      channel.requests[1].params == [
        "sources": [["agentId": "claude-code", "project": "/Users/a/code/habit-tracker"]], "global": ["k1"],
      ])
  }
}
