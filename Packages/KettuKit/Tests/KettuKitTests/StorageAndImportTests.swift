import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// Answers each method with a fixed value and keeps what was asked.
private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue]) { self.results = results }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite("Host storage and session import")
struct StorageAndImportTests {
  private static let scan: JSONValue = [
    "scannedAt": 1_795_361_000_000, "totalBytes": 900, "cleanableBytes": 300,
    "categories": [
      ["id": "threads", "bytes": 600, "fileCount": 4, "protected": true, "cleanable": false],
      ["id": "caches", "bytes": 300, "fileCount": 9, "protected": false, "cleanable": true],
      ["id": "searchIndex", "bytes": 0, "fileCount": 0, "protected": false, "cleanable": true, "rebuilds": true],
      ["id": "somethingNew", "bytes": 0, "fileCount": 0, "protected": true, "cleanable": false],
    ],
  ]

  @Test func scanKeepsKindsItDoesNotKnowAndOffersOnlyWhatIsSafe() async throws {
    let scan = try await HostClient(channel: RecordingChannel(["storage.scan": Self.scan])).scanStorage()
    #expect(scan.categories.map(\.kind) == [.sessions, .caches, .searchIndex, .other("somethingNew")])
    #expect(scan.cleanable == ["caches"])
  }

  @Test func cleaningNamesTheCategories() async throws {
    let channel = RecordingChannel([
      "storage.clean": ["freedBytes": 300, "items": [["id": "caches", "ok": true]], "scan": Self.scan]
    ])
    let cleanup = try await HostClient(channel: channel).cleanStorage(["caches"])
    #expect(cleanup.freedBytes == 300)
    #expect(channel.requests.first?.params == ["categories": ["caches"]])
  }

  @Test func importSendsWhatTheHostFoundAndForksAHeldSession() async throws {
    let found: JSONValue = [
      "sessions": [
        [
          "dedupeKey": "codex:1", "harnessId": "codex", "acpSessionId": "a1", "cwd": "/Users/me/code/site",
          "updatedAt": "2026-12-20T08:00:00.000Z", "held": true, "imported": false,
        ]
      ],
      "projects": [["path": "/Users/me/code/site", "registered": false]], "total": 1, "nextCursor": nil,
    ]
    let channel = RecordingChannel([
      "sessions.discoverImportable": found, "sessions.importBatch": ["importedCount": 1, "failedCount": 0],
    ])
    let client = HostClient(channel: channel)
    let list = try await client.findSessions()
    #expect(list.sessions.first?.updated != nil)
    #expect(try await client.importSessions(list.sessions).importedCount == 1)
    let sent = channel.requests.last?.params
    #expect(sent?["autoAddProject"] == true)
    guard case .array(let items)? = sent?["items"] else {
      Issue.record("no items were sent")
      return
    }
    #expect(items.first?["clientKey"] == "codex:1")
    #expect(items.first?["projectPath"] == "/Users/me/code/site")
    #expect(items.first?["fork"] == true)
  }
}
