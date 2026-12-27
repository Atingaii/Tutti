import Foundation
import Testing

@testable import KettuKit

@Suite struct AutoCompactionProtocolTests {
  // MARK: IdleSessions decoding & patching

  @Test func decodesIdleSessionsWithAndWithoutCompactionFields() throws {
    let newer: JSONValue = [
      "release": "custom",
      "outOfView": 15,
      "inView": 30,
      "limit": 3,
      "compact": true,
      "compactMinPercent": 60,
      "compactLeadMinutes": 10,
      "compactShortCache": true,
    ]
    let decoded = try newer.decode(as: HostSettings.IdleSessions.self)
    #expect(decoded.release == "custom")
    #expect(decoded.outOfView == 15)
    #expect(decoded.inView == 30)
    #expect(decoded.limit == 3)
    #expect(decoded.compact == true)
    #expect(decoded.compactMinPercent == 60)
    #expect(decoded.compactLeadMinutes == 10)
    #expect(decoded.compactShortCache == true)

    let older: JSONValue = [
      "release": "auto",
      "outOfView": 30,
      "inView": 30,
      "limit": nil,
    ]
    let olderDecoded = try older.decode(as: HostSettings.IdleSessions.self)
    #expect(olderDecoded.release == "auto")
    #expect(olderDecoded.limit == nil)
    #expect(olderDecoded.compact == nil)
    #expect(olderDecoded.compactMinPercent == nil)
    #expect(olderDecoded.compactLeadMinutes == nil)
    #expect(olderDecoded.compactShortCache == nil)

    let malformed: JSONValue = [
      "release": "never",
      "outOfView": 5,
      "inView": 15,
      "limit": nil,
      "compact": "yes",
      "compactMinPercent": "50%",
      "compactLeadMinutes": 5.5,
      "compactShortCache": 1,
    ]
    let lenient = try malformed.decode(as: HostSettings.IdleSessions.self)
    #expect(lenient.release == "never")
    #expect(lenient.compact == nil)
    #expect(lenient.compactMinPercent == nil)
    #expect(lenient.compactLeadMinutes == nil)
    #expect(lenient.compactShortCache == nil)

    #expect(HostSettings.IdleSessions.compactMinPercents == [30, 40, 50, 60, 70, 80, 90])
    #expect(HostSettings.IdleSessions.compactLeadMinutesOptions == [2, 5, 10, 15])
  }

  @Test func encodesIdleSessionPatchesWithoutLeakingOmittedCompactionKeys() {
    let legacyIdle = HostSettings.IdleSessions(release: "auto", outOfView: 15, inView: 30, limit: nil)
    let legacyPatch = HostSettingsPatch().idleSessions(legacyIdle)
    #expect(
      legacyPatch.json == [
        "idleSessions": [
          "release": "auto",
          "outOfView": 15,
          "inView": 30,
          "limit": nil,
        ]
      ])

    let newerIdle = HostSettings.IdleSessions(
      release: "custom", outOfView: 15, inView: 30, limit: 2,
      compact: true, compactMinPercent: 70, compactLeadMinutes: nil, compactShortCache: false)
    let newerPatch = HostSettingsPatch().idleSessions(newerIdle)
    #expect(
      newerPatch.json == [
        "idleSessions": [
          "release": "custom",
          "outOfView": 15,
          "inView": 30,
          "limit": 2,
          "compact": true,
          "compactMinPercent": 70,
          "compactShortCache": false,
        ]
      ])

    #expect(HostSettingsPatch().idleCompact(true).json == ["idleSessions": ["compact": true]])
    #expect(HostSettingsPatch().idleCompactMinPercent(80).json == ["idleSessions": ["compactMinPercent": 80]])
    #expect(HostSettingsPatch().idleCompactLeadMinutes(5).json == ["idleSessions": ["compactLeadMinutes": 5]])
    #expect(HostSettingsPatch().idleCompactShortCache(false).json == ["idleSessions": ["compactShortCache": false]])

    let chained = HostSettingsPatch()
      .idleCompact(true)
      .idleCompactMinPercent(60)
      .idleCompactLeadMinutes(10)
      .idleCompactShortCache(true)
    #expect(
      chained.json == [
        "idleSessions": [
          "compact": true,
          "compactMinPercent": 60,
          "compactLeadMinutes": 10,
          "compactShortCache": true,
        ]
      ])
  }

  // MARK: Harness.AutoCompactThreshold decoding, patching & version gate

  @Test func decodesAutoCompactThresholdLenientlyAcrossBothDecoders() throws {
    let off = try JSONValue.object(["autoCompactThreshold": false]).decode(as: HostSettings.Harness.self)
    #expect(off.autoCompactThreshold == .off)

    let percent = try JSONValue.object(["autoCompactThreshold": 80]).decode(as: HostSettings.Harness.self)
    #expect(percent.autoCompactThreshold == .percent(80))

    let lowBound = try JSONValue.object(["autoCompactThreshold": 10]).decode(as: HostSettings.Harness.self)
    #expect(lowBound.autoCompactThreshold == .percent(10))

    let highBound = try JSONValue.object(["autoCompactThreshold": 100]).decode(as: HostSettings.Harness.self)
    #expect(highBound.autoCompactThreshold == .percent(100))

    let explicitNull = try JSONValue.object(["autoCompactThreshold": nil]).decode(as: HostSettings.Harness.self)
    #expect(explicitNull.autoCompactThreshold == nil)

    let omitted = try JSONValue.object(["enabled": true]).decode(as: HostSettings.Harness.self)
    #expect(omitted.autoCompactThreshold == nil)

    for invalid in [JSONValue.bool(true), .int(9), .int(101), .double(80.5), .string("80")] {
      let decoded = try JSONValue.object(["autoCompactThreshold": invalid]).decode(as: HostSettings.Harness.self)
      #expect(decoded.autoCompactThreshold == nil)
    }

    let foundationOff = try JSONDecoder().decode(
      HostSettings.Harness.self, from: Data(#"{"autoCompactThreshold":false}"#.utf8))
    #expect(foundationOff.autoCompactThreshold == .off)

    let foundationPercent = try JSONDecoder().decode(
      HostSettings.Harness.self, from: Data(#"{"autoCompactThreshold":80}"#.utf8))
    #expect(foundationPercent.autoCompactThreshold == .percent(80))

    let foundationNull = try JSONDecoder().decode(
      HostSettings.Harness.self, from: Data(#"{"autoCompactThreshold":null}"#.utf8))
    #expect(foundationNull.autoCompactThreshold == nil)
  }

  @Test func encodesAutoCompactThresholdPatches() {
    #expect(
      HostSettingsPatch().autoCompactThreshold("antigravity", .off).json
        == ["agents": ["antigravity": ["autoCompactThreshold": false]]])
    #expect(
      HostSettingsPatch().autoCompactThreshold("antigravity", .percent(80)).json
        == ["agents": ["antigravity": ["autoCompactThreshold": 80]]])
    #expect(
      HostSettingsPatch().autoCompactThreshold("antigravity", nil).json
        == ["agents": ["antigravity": ["autoCompactThreshold": nil]]])

    let merged = HostSettingsPatch()
      .autoUpdate("antigravity", false)
      .autoCompactThreshold("antigravity", .percent(75))
    #expect(
      merged.json == [
        "agents": [
          "antigravity": [
            "autoUpdate": false,
            "autoCompactThreshold": 75,
          ]
        ]
      ])
  }

  @Test func gatesAutoCompactThresholdByHostVersionOrPresence() {
    typealias Threshold = HostSettings.Harness.AutoCompactThreshold
    #expect(Threshold.isSupported(hostVersion: "0.0.0", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.0.0-dev", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.1.109", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "v0.1.109", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.1.109-beta.1", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.1.110", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.2.0", reported: nil))
    #expect(!Threshold.isSupported(hostVersion: "0.1.108", reported: nil))
    #expect(!Threshold.isSupported(hostVersion: "0.1.9", reported: nil))
    #expect(!Threshold.isSupported(hostVersion: nil, reported: nil))
    #expect(!Threshold.isSupported(hostVersion: "", reported: nil))
    #expect(!Threshold.isSupported(hostVersion: "unknown", reported: nil))
    #expect(Threshold.isSupported(hostVersion: "0.1.100", reported: .off))
    #expect(Threshold.isSupported(hostVersion: nil, reported: .percent(80)))
  }

  // MARK: CompactionEntry.trigger decoding

  @Test func decodesCompactionEntryTriggerAndOmittedFallback() throws {
    for trigger in ["idle", "threshold", "user"] {
      let entry = ThreadEntry(json: [
        "kind": "compaction",
        "id": .string("c-\(trigger)"),
        "status": "completed",
        "summary": "Summary",
        "trigger": .string(trigger),
      ])
      guard case .compaction(let compaction) = entry else {
        Issue.record("Expected compaction entry for trigger \(trigger)")
        return
      }
      #expect(compaction.id == "c-\(trigger)")
      #expect(compaction.status == "completed")
      #expect(compaction.summary == "Summary")
      #expect(compaction.trigger == trigger)
    }

    let omitted = ThreadEntry(json: [
      "kind": "compaction",
      "id": "c-legacy",
      "status": "in_progress",
      "summary": "",
    ])
    guard case .compaction(let legacyCompaction) = omitted else {
      Issue.record("Expected compaction entry when trigger is omitted")
      return
    }
    #expect(legacyCompaction.trigger == nil)

    let malformed = ThreadEntry(json: [
      "kind": "compaction",
      "id": "c-bad-trigger",
      "status": "completed",
      "summary": "Kept",
      "trigger": 42,
    ])
    guard case .compaction(let lenientCompaction) = malformed else {
      Issue.record("Expected compaction entry to tolerate malformed trigger")
      return
    }
    #expect(lenientCompaction.trigger == nil)
    #expect(lenientCompaction.summary == "Kept")

    let backwardsCompatibleInit = CompactionEntry(id: "c1", status: "completed", summary: "Done")
    #expect(backwardsCompatibleInit.trigger == nil)
  }

  @Test func threadStatePreservesCompactionTriggerAcrossUpdatesAndTextAppends() throws {
    let session: JSONObject = [
      "id": "s1", "agentId": "antigravity", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "ready",
      "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil,
      "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil,
      "routine": nil, "queue": [], "queuePaused": false,
    ]
    let entry: JSONObject = [
      "kind": "compaction",
      "id": "c1",
      "status": "in_progress",
      "summary": "",
      "trigger": "threshold",
    ]
    var thread = try ThreadState(
      snapshot: SessionSnapshot(session: session, entries: [entry], seq: 0, older: nil, plan: nil))
    try thread.apply([
      .entryAppendText(id: "c1", text: "Key facts"),
      .entryUpdate(id: "c1", changes: ["status": "completed"]),
    ])
    guard case .compaction(let compaction) = thread.byId["c1"] else {
      Issue.record("Expected compaction entry")
      return
    }
    #expect(compaction.status == "completed")
    #expect(compaction.summary == "Key facts")
    #expect(compaction.trigger == "threshold")
  }
}
