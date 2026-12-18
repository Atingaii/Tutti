import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// Recording channel for verifying host-admin diagnostics RPC names, params, and decoded results.
private final class DiagnosticsChannel: HostChannel {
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

private let desktopDiagnosticsJSON: JSONValue = [
  "recording": ["startedAt": 1_762_000_000_000, "endsAt": 1_762_001_800_000],
  "debug": [
    "on": true,
    "cdp": 9222,
    "inspectors": [
      ["name": "main", "url": "ws://127.0.0.1:9229/main"],
      ["name": "agent-host", "url": "ws://127.0.0.1:9230/agent"],
    ],
    "file": "/Users/studio/Library/Logs/Kettu/debug-ports.json",
  ],
  "canRecord": true,
  "canClearVerbose": true,
  "canRestartNormally": true,
]

@Suite struct HostDiagnosticsProtocolTests {
  @Test func decodesHostDetailsDiagnosticsCapabilityAndDegradesOnOlderHosts() throws {
    let newerJSON: JSONValue = [
      "name": "Kettu", "version": "0.1.34", "system": "macOS 15 (arm64)", "sharing": true, "updates": true,
      "remoteSwitch": true, "remoteReset": true, "logsPath": "/Users/studio/Library/Logs/Kettu", "diagnostics": true,
    ]
    let newer = try newerJSON.decode(as: HostDetails.self)
    #expect(newer.diagnostics == true)
    #expect(newer.logsPath == "/Users/studio/Library/Logs/Kettu")

    let olderJSON: JSONValue = [
      "name": "Kettu", "version": "0.1.30", "system": "macOS 15 (arm64)", "sharing": true, "updates": true,
      "remoteSwitch": true, "remoteReset": true,
    ]
    let older = try olderJSON.decode(as: HostDetails.self)
    #expect(older.diagnostics == nil)
    #expect(older.logsPath == nil)
  }

  @Test func decodesAndPatchesDiagnosticsVerboseUntilSetting() async throws {
    let base: JSONObject = [
      "general": ["sessionTitles": true],
      "agents": [:],
      "addedAgents": [],
      "disabledAgents": [],
      "proxy": ["mode": "environment"],
      "terminal": [:],
      "git": ["backgroundFetch": false],
      "mcp": ["kettu": ["off": []]],
      "startModes": [:],
      "updates": ["automatic": "download"],
      "usage": ["fromComputer": false],
      "remote": [
        "enabled": true, "name": nil, "direct": ["enabled": true, "port": 51760, "addresses": []], "terminal": false,
        "relay": true,
      ],
    ]

    // Older host without diagnostics section decodes cleanly.
    let older = try JSONValue.object(base).decode(as: HostSettings.self)
    #expect(older.diagnostics == nil)

    // Newer host with verboseUntil set.
    var withVerbose = base
    withVerbose["diagnostics"] = ["verboseUntil": 1_762_086_400_000]
    let active = try JSONValue.object(withVerbose).decode(as: HostSettings.self)
    #expect(active.diagnostics?.verboseUntil == 1_762_086_400_000)

    // Newer host with verboseUntil null.
    var cleared = base
    cleared["diagnostics"] = ["verboseUntil": nil]
    let off = try JSONValue.object(cleared).decode(as: HostSettings.self)
    #expect(off.diagnostics?.verboseUntil == nil)

    // Patch serialization for enabling and disabling detailed records.
    let channel = DiagnosticsChannel(["settings.update": .object(withVerbose)])
    let client = HostClient(channel: channel)
    _ = try await client.updateHostSettings(HostSettingsPatch().verboseUntil(1_762_086_400_000.4))
    _ = try await client.updateHostSettings(HostSettingsPatch().verboseUntil(nil))
    #expect(
      channel.requests.map(\.params) == [
        ["patch": ["diagnostics": ["verboseUntil": 1_762_086_400_000]]],
        ["patch": ["diagnostics": ["verboseUntil": nil]]],
      ])
  }

  @Test func computesVerboseWindowActivityAndRemainingHours() {
    let now: Double = 1_762_000_000_000
    let hour: Double = 60 * 60 * 1000

    #expect(!HostSettings.Diagnostics(verboseUntil: nil).isVerboseActive(at: now))
    #expect(HostSettings.Diagnostics(verboseUntil: nil).verboseHoursLeft(at: now) == nil)

    #expect(!HostSettings.Diagnostics(verboseUntil: now).isVerboseActive(at: now))
    #expect(HostSettings.Diagnostics(verboseUntil: now).verboseHoursLeft(at: now) == nil)

    // Rounds partial hours up to at least 1 hour, matching the desktop UI.
    #expect(HostSettings.Diagnostics(verboseUntil: now + 1_000).isVerboseActive(at: now))
    #expect(HostSettings.Diagnostics(verboseUntil: now + 1_000).verboseHoursLeft(at: now) == 1)

    #expect(HostSettings.Diagnostics(verboseUntil: now + 2.1 * hour).verboseHoursLeft(at: now) == 3)
    #expect(
      HostSettings.Diagnostics(verboseUntil: now + HostSettings.Diagnostics.verboseDurationMs).verboseHoursLeft(at: now)
        == 24)

    #expect(!HostSettings.Diagnostics(verboseUntil: .nan).isVerboseActive(at: now))
  }

  @Test func decodesDiagnosticsStatusVariantsAndPortVisibility() throws {
    let desktop = try desktopDiagnosticsJSON.decode(as: HostDiagnosticsStatus.self)
    #expect(desktop.recording == ReportRecording(startedAt: 1_762_000_000_000, endsAt: 1_762_001_800_000))
    #expect(desktop.debug.on == true)
    #expect(desktop.debug.cdp == .port(9222))
    #expect(desktop.debug.cdpAddress == "127.0.0.1:9222")
    #expect(desktop.debug.inspectors.map(\.name) == ["main", "agent-host"])
    #expect(desktop.canRecord && desktop.canClearVerbose && desktop.canRestartNormally)
    #expect(desktop.showsCDP && desktop.showsDebugPorts)

    // Round-trip through Foundation JSONEncoder / JSONDecoder as well.
    let encoded = try JSONEncoder().encode(desktop)
    let roundTripped = try JSONDecoder().decode(HostDiagnosticsStatus.self, from: encoded)
    #expect(roundTripped == desktop)

    // Pipe and failed CDP variants.
    let pipe = try JSONValue.object(["on": true, "cdp": "pipe", "inspectors": [], "file": nil])
      .decode(as: HostDebugStatus.self)
    #expect(pipe.cdp == .pipe && pipe.cdpAddress == nil)

    let failed = try JSONValue.object(["on": true, "cdp": "failed", "inspectors": [], "file": nil])
      .decode(as: HostDebugStatus.self)
    #expect(failed.cdp == .failed && failed.cdpAddress == nil)

    let unknownCDP = try JSONValue.object(["on": true, "cdp": "future", "inspectors": [], "file": nil])
      .decode(as: HostDebugStatus.self)
    #expect(unknownCDP.cdp == nil)

    // Daemon host: no recording, no CDP, no remote restart, inspectors still visible.
    let daemonJSON: JSONValue = [
      "recording": nil,
      "debug": [
        "on": true,
        "cdp": nil,
        "inspectors": [["name": "daemon", "url": "ws://127.0.0.1:9230/daemon"]],
        "file": "/var/log/kettu/debug-ports.json",
      ],
      "canRecord": false,
      "canClearVerbose": true,
      "canRestartNormally": false,
    ]
    let daemon = try daemonJSON.decode(as: HostDiagnosticsStatus.self)
    #expect(!daemon.canRecord && daemon.canClearVerbose && !daemon.canRestartNormally)
    #expect(!daemon.showsCDP)
    #expect(daemon.showsDebugPorts)

    // Debug mode off never shows debug ports.
    let off = HostDiagnosticsStatus(debug: .off, canRecord: true, canClearVerbose: true, canRestartNormally: true)
    #expect(!off.showsDebugPorts)
  }

  @Test func decodesDiagnosticsChangedEventsAndRejectsMalformedPayloads() throws {
    let expected = try desktopDiagnosticsJSON.decode(as: HostDiagnosticsStatus.self)
    let event = HostAdminEvent(json: ["type": "diagnostics.changed", "status": desktopDiagnosticsJSON])
    #expect(event == .diagnosticsChanged(expected))

    #expect(HostAdminEvent(json: ["type": "diagnostics.changed", "status": [:]]) == nil)
    #expect(HostAdminEvent(json: ["type": "diagnostics.changed"]) == nil)
  }

  @Test func callsDiagnosticsRPCsWithExactWireContract() async throws {
    let stoppedStatus: JSONValue = [
      "recording": nil,
      "debug": ["on": false, "cdp": nil, "inspectors": [], "file": nil],
      "canRecord": true,
      "canClearVerbose": true,
      "canRestartNormally": true,
    ]
    let channel = DiagnosticsChannel([
      "diagnostics.status": desktopDiagnosticsJSON,
      "diagnostics.startRecording": desktopDiagnosticsJSON,
      "diagnostics.stopRecording": [
        "status": stoppedStatus,
        "span": ["from": 1_762_000_000_000, "to": 1_762_000_045_000],
      ],
      "diagnostics.clearVerbose": .null,
      "diagnostics.restartNormally": .null,
    ])
    let client = HostClient(channel: channel)

    let current = try await client.diagnosticsStatus()
    #expect(current.debug.cdp == .port(9222))

    let started = try await client.startDiagnosticsRecording()
    #expect(started.recording != nil)

    let stopped = try await client.stopDiagnosticsRecording()
    #expect(stopped.status.recording == nil)
    #expect(stopped.span == RecordedSpan(from: 1_762_000_000_000, to: 1_762_000_045_000))

    try await client.clearVerboseRecords()
    try await client.restartNormally()

    #expect(
      channel.requests.map(\.method) == [
        "diagnostics.status",
        "diagnostics.startRecording",
        "diagnostics.stopRecording",
        "diagnostics.clearVerbose",
        "diagnostics.restartNormally",
      ])
    #expect(channel.requests.map(\.params) == [.null, .null, .null, .null, .null])
  }

  @Test func buildsReportWithRecordedSpanRange() async throws {
    let zip = Data("PK".utf8)
    let channel = DiagnosticsChannel([
      "host.report": [
        "ok": true, "zip": .string(zip.base64EncodedString()), "files": [["path": "logs/verbose.log", "size": 256]],
        "size": 2, "ref": "r-span",
      ]
    ])
    let client = HostClient(channel: channel)

    let report = try await client.buildReport(
      description: "Reproduced freeze",
      range: .span(from: 1_762_000_000_000, to: 1_762_000_045_000),
      extras: [.verbose])
    #expect(report.ref == "r-span")
    #expect(
      channel.requests.first?.params == [
        "request": [
          "description": "Reproduced freeze",
          "range": ["kind": "span", "from": 1_762_000_000_000, "to": 1_762_000_045_000],
          "extras": ["verbose"],
          "context": nil,
        ]
      ])
  }

  @Test func formatsRecordingElapsedTimeSafely() {
    let recording = ReportRecording(startedAt: 100_000, endsAt: 1_900_000)
    // Clamps negative clock skew to 0:00.
    #expect(recording.elapsedText(at: 90_000) == "0:00")
    #expect(recording.elapsedText(at: 100_000) == "0:00")
    #expect(recording.elapsedText(at: 105_900) == "0:05")
    #expect(recording.elapsedText(at: 165_000) == "1:05")
    #expect(recording.elapsedText(at: 1_900_000) == "30:00")
  }
}
