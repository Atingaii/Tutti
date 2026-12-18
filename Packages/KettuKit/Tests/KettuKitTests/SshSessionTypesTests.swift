import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// 记录所有发出的 RPC 请求并按方法名返回预设响应的测试通道。
private final class SshRecordingChannel: HostChannel {
  private let results: [String: Result<JSONValue, Error>]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: Result<JSONValue, Error>] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] {
    asked.withLock { $0.map { ($0.0, $0.1) } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    if let outcome = results[method] {
      return try outcome.get()
    }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

/// 构造最小可用会话快照，用于在 `ThreadState` 上演练 `entry.add` / `entry.update` 状态机。
private func makeTestThreadState() throws -> ThreadState {
  let session: JSONObject = [
    "id": "s-ssh",
    "agentId": "claude-code",
    "projectPath": "/tmp/demo",
    "status": "running",
    "title": "SSH test",
    "config": [],
    "commands": [],
    "usage": nil,
    "error": nil,
    "turnStartedAt": nil,
    "turnStartUsed": nil,
    "createdAt": 1_000,
    "updatedAt": 1_000,
    "parentId": nil,
    "origin": "user",
    "subagent": nil,
    "queue": [],
    "queuePaused": false,
  ]
  return try ThreadState(snapshot: SessionSnapshot(session: session, entries: [], seq: 0))
}

@Suite("Managed SSH session cards and RPCs")
struct SshSessionTypesTests {
  @Test func roundTripsSshAccessExecAndAlertEntries() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    // 1. ssh_access 各种 outcome 双向往返（含 kind 判别字段与可选字段）
    let targetA = SshEntryTarget(
      id: "srv-1", alias: "prod-api-1", endpoint: "ops@10.0.0.10", tier: .production, jumpAlias: "bastion")
    let targetB = SshEntryTarget(
      id: "srv-2", alias: "staging-1", endpoint: "ops@10.0.1.20:2222", tier: .standard)

    let accessOutcomes: [SshAccessOutcome?] = [
      nil,
      .granted(leaseId: "lease-1", level: .exec, durationMinutes: 30, revoked: nil, closedConnections: nil),
      .granted(leaseId: "lease-2", level: .read, durationMinutes: 0, revoked: true, closedConnections: 3),
      .denied,
      .expired,
      .ended,
    ]
    for (idx, outcome) in accessOutcomes.enumerated() {
      let original = SshAccessEntry(
        id: "acc-\(idx)",
        targets: [targetA, targetB],
        groupLabel: "group:prod",
        requestedLevel: .exec,
        reason: "Inspect service logs",
        defaultDurationMinutes: 15,
        expiresAt: 1_800_000_000_000,
        outcome: outcome,
        device: FromDevice(id: "dev-1", name: "iPhone"),
        after: "m-1"
      )
      let data = try encoder.encode(original)
      let rawValue = try decoder.decode(JSONValue.self, from: data)
      guard case .object(let rawObj) = rawValue else {
        Issue.record("Expected JSON object for SshAccessEntry")
        return
      }
      #expect(rawObj["kind"] == .string("ssh_access"))
      let viaThread = ThreadEntry(json: rawObj)
      guard case .sshAccess(let decoded) = viaThread else {
        Issue.record("Expected ThreadEntry.sshAccess, got \(viaThread)")
        return
      }
      #expect(decoded == original)
    }

    // 2. ssh_exec 各种 outcome 双向往返
    let nodeOk = SshExecNodeOutcome(
      serverId: "srv-1", alias: "prod-api-1", status: .ok, exitCode: 0, durationMs: 145,
      stdout: "active (running)", stderr: nil, truncated: false, error: nil)
    let nodeFail = SshExecNodeOutcome(
      serverId: "srv-2", alias: "staging-1", status: .failed, exitCode: 1, durationMs: 320,
      stdout: "", stderr: "permission denied", truncated: true, error: "exit status 1")
    let execOutcomes: [SshExecOutcome?] = [
      nil,
      .finished(kind: .done, nodes: [nodeOk], stoppedAtAlias: nil, durationMs: 145),
      .finished(kind: .stoppedOnError, nodes: [nodeOk, nodeFail], stoppedAtAlias: "staging-1", durationMs: 465),
      .finished(kind: .canaryStopped, nodes: [nodeFail], stoppedAtAlias: "staging-1", durationMs: 320),
      .finished(kind: .cancelled, nodes: [nodeOk], stoppedAtAlias: nil, durationMs: 145),
      .denied,
      .expired,
      .ended,
    ]
    for (idx, outcome) in execOutcomes.enumerated() {
      let original = SshExecEntry(
        id: "exec-\(idx)",
        targets: [targetA, targetB],
        command: "systemctl restart nginx",
        cwd: "/etc/nginx",
        hasProduction: true,
        highRiskMatches: [SshHighRiskMatch(id: "service_restart", label: "Restart production service")],
        defaultCanary: true,
        canaryTargetAlias: "prod-api-1",
        fullAccessOverride: true,
        expiresAt: outcome == nil ? 1_800_000_000_000 : nil,
        phase: outcome == nil ? .pendingExec : .settled,
        canaryResult: nodeOk,
        progress: SshExecProgress(completed: 1, total: 2, currentAlias: "staging-1"),
        outcome: outcome,
        device: FromDevice(id: "dev-1", name: "iPhone"),
        after: "m-2"
      )
      let data = try encoder.encode(original)
      let rawValue = try decoder.decode(JSONValue.self, from: data)
      guard case .object(let rawObj) = rawValue else {
        Issue.record("Expected JSON object for SshExecEntry")
        return
      }
      #expect(rawObj["kind"] == .string("ssh_exec"))
      guard case .sshExec(let decoded) = ThreadEntry(json: rawObj) else {
        Issue.record("Expected ThreadEntry.sshExec")
        return
      }
      #expect(decoded == original)
    }

    // 3. ssh_alert 两种阻断卡片双向往返
    let alerts = [
      SshAlertEntry(
        id: "alert-1",
        alertKind: .hostKeyMismatch,
        serverId: "srv-1",
        alias: "prod-api-1",
        endpoint: "ops@10.0.0.10",
        expectedAlgorithm: "ssh-ed25519",
        expectedFingerprint: "SHA256:expected123",
        receivedAlgorithm: "ssh-ed25519",
        receivedFingerprint: "SHA256:received456",
        after: "m-3"
      ),
      SshAlertEntry(
        id: "alert-2",
        alertKind: .unverifiedHost,
        serverId: "srv-2",
        alias: "staging-1",
        endpoint: "ops@10.0.1.20:2222",
        after: nil
      ),
    ]
    for alert in alerts {
      let data = try encoder.encode(alert)
      let rawValue = try decoder.decode(JSONValue.self, from: data)
      guard case .object(let rawObj) = rawValue else {
        Issue.record("Expected JSON object for SshAlertEntry")
        return
      }
      #expect(rawObj["kind"] == .string("ssh_alert"))
      guard case .sshAlert(let decoded) = ThreadEntry(json: rawObj) else {
        Issue.record("Expected ThreadEntry.sshAlert")
        return
      }
      #expect(decoded == alert)
    }

    // 4. 未知 outcome kind 安全降级为 unsupported
    let unknownOutcome: JSONObject = [
      "kind": "ssh_access",
      "id": "acc-unknown",
      "targets": [],
      "requestedLevel": "read",
      "reason": "",
      "defaultDurationMinutes": 99,
      "expiresAt": 100,
      "outcome": ["kind": "future_state"],
      "after": nil,
    ]
    #expect(ThreadEntry(json: unknownOutcome) == .unsupported(id: "acc-unknown", kind: "ssh_access"))
  }

  @Test func evolvesSshAccessStateMachineViaEntryUpdates() throws {
    var thread = try makeTestThreadState()

    // pending -> granted -> revoked
    let initial: JSONObject = [
      "kind": "ssh_access",
      "id": "e-acc",
      "targets": [
        ["id": "s1", "alias": "prod-1", "endpoint": "root@10.0.0.1", "tier": "production"],
        ["id": "s2", "alias": "prod-2", "endpoint": "root@10.0.0.2", "tier": "production"],
      ],
      "groupLabel": "group:prod",
      "requestedLevel": "exec",
      "reason": "Check nginx error logs",
      "defaultDurationMinutes": 30,
      "expiresAt": 1_900_000_000_000,
      "outcome": nil,
      "after": nil,
    ]
    try thread.apply([.entryAdd(initial)])

    guard case .sshAccess(let pending) = thread.byId["e-acc"] else {
      Issue.record("Expected pending ssh_access")
      return
    }
    #expect(pending.outcome == nil)
    #expect(pending.hasProduction)
    #expect(pending.activeLeaseId == nil)

    // 审批通过
    try thread.apply([
      .entryUpdate(
        id: "e-acc",
        changes: [
          "outcome": [
            "kind": "granted",
            "leaseId": "lease-42",
            "level": "read",
            "durationMinutes": 15,
          ],
          "device": ["id": "ios-1", "name": "iPhone"],
        ])
    ])

    guard case .sshAccess(let granted) = thread.byId["e-acc"] else {
      Issue.record("Expected granted ssh_access")
      return
    }
    #expect(granted.activeLeaseId == "lease-42")
    #expect(granted.device?.name == "iPhone")
    #expect(granted.targets.count == 2)
    #expect(granted.groupLabel == "group:prod")

    // 手动撤销租约
    try thread.apply([
      .entryUpdate(
        id: "e-acc",
        changes: [
          "outcome": [
            "kind": "granted",
            "leaseId": "lease-42",
            "level": "read",
            "durationMinutes": 15,
            "revoked": true,
            "closedConnections": 2,
          ]
        ])
    ])

    guard case .sshAccess(let revoked) = thread.byId["e-acc"] else {
      Issue.record("Expected revoked ssh_access")
      return
    }
    #expect(revoked.activeLeaseId == nil)
    #expect(
      revoked.outcome
        == .granted(leaseId: "lease-42", level: .read, durationMinutes: 15, revoked: true, closedConnections: 2))
    #expect(revoked.reason == "Check nginx error logs")
  }

  @Test func evolvesSshExecStateMachineViaEntryUpdates() throws {
    var thread = try makeTestThreadState()

    let initial: JSONObject = [
      "kind": "ssh_exec",
      "id": "e-exec",
      "targets": [
        ["id": "s1", "alias": "web-1", "endpoint": "ops@10.0.0.1", "tier": "production"],
        ["id": "s2", "alias": "web-2", "endpoint": "ops@10.0.0.2", "tier": "production"],
        ["id": "s3", "alias": "web-3", "endpoint": "ops@10.0.0.3", "tier": "production"],
      ],
      "command": "rm -rf /var/cache/app/*",
      "cwd": "/var/cache/app",
      "hasProduction": true,
      "highRiskMatches": [["id": "destructive_rm", "label": "Recursive deletion (rm -rf)"]],
      "defaultCanary": true,
      "canaryTargetAlias": "web-1",
      "fullAccessOverride": true,
      "expiresAt": 1_900_000_000_000,
      "phase": "pending_exec",
      "outcome": nil,
      "after": nil,
    ]
    try thread.apply([.entryAdd(initial)])

    guard case .sshExec(let step1) = thread.byId["e-exec"] else {
      Issue.record("Expected pending_exec")
      return
    }
    #expect(step1.phase == .pendingExec)
    #expect(step1.isHighRisk)
    #expect(step1.supportsCanary)

    // 阶段 2：canary_running
    try thread.apply([
      .entryUpdate(id: "e-exec", changes: ["phase": "canary_running", "expiresAt": nil])
    ])
    guard case .sshExec(let step2) = thread.byId["e-exec"] else {
      Issue.record("Expected canary_running")
      return
    }
    #expect(step2.phase == .canaryRunning)
    #expect(step2.expiresAt == nil)

    // 阶段 3：pending_rollout（试跑失败，验证 canaryFailed == true）
    try thread.apply([
      .entryUpdate(
        id: "e-exec",
        changes: [
          "phase": "pending_rollout",
          "expiresAt": 1_900_000_600_000,
          "canaryResult": [
            "serverId": "s1",
            "alias": "web-1",
            "status": "failed",
            "exitCode": 1,
            "durationMs": 210,
            "stderr": "permission denied",
            "error": "exit code 1",
          ],
        ])
    ])
    guard case .sshExec(let step3) = thread.byId["e-exec"] else {
      Issue.record("Expected pending_rollout")
      return
    }
    #expect(step3.phase == .pendingRollout)
    #expect(step3.canaryFailed)
    #expect(step3.remainingAfterCanary == 2)
    #expect(step3.canaryResult?.stderr == "permission denied")

    // 阶段 4：rolling（批量推开进度更新）
    try thread.apply([
      .entryUpdate(
        id: "e-exec",
        changes: [
          "phase": "rolling",
          "expiresAt": nil,
          "progress": ["completed": 2, "total": 3, "currentAlias": "web-3"],
        ])
    ])
    guard case .sshExec(let step4) = thread.byId["e-exec"] else {
      Issue.record("Expected rolling")
      return
    }
    #expect(step4.phase == .rolling)
    #expect(step4.progress == SshExecProgress(completed: 2, total: 3, currentAlias: "web-3"))

    // 阶段 5：settled（触发自动熔断）
    try thread.apply([
      .entryUpdate(
        id: "e-exec",
        changes: [
          "phase": "settled",
          "outcome": [
            "kind": "stopped_on_error",
            "stoppedAtAlias": "web-2",
            "durationMs": 890,
            "nodes": [
              ["serverId": "s1", "alias": "web-1", "status": "ok", "exitCode": 0, "durationMs": 210, "stdout": "ok"],
              [
                "serverId": "s2", "alias": "web-2", "status": "failed", "exitCode": 2, "durationMs": 680,
                "stderr": "disk full",
              ],
              ["serverId": "s3", "alias": "web-3", "status": "skipped", "exitCode": nil, "durationMs": 0],
            ],
          ],
        ])
    ])
    guard case .sshExec(let step5) = thread.byId["e-exec"] else {
      Issue.record("Expected settled")
      return
    }
    #expect(step5.phase == .settled)
    #expect(step5.command == "rm -rf /var/cache/app/*")
    #expect(step5.cwd == "/var/cache/app")
    if case .finished(let kind, let nodes, let stoppedAt, let durationMs) = step5.outcome {
      #expect(kind == .stoppedOnError)
      #expect(stoppedAt == "web-2")
      #expect(durationMs == 890)
      #expect(nodes.count == 3)
      #expect(nodes[2].status == .skipped && nodes[2].exitCode == nil)
    } else {
      Issue.record("Expected finished outcome")
    }
  }

  @Test func decodesSshLeasesHostEvent() throws {
    let raw: JSONValue = [
      "type": "ssh.leases",
      "leases": [
        [
          "id": "lease-1",
          "sessionId": "s1",
          "agentName": "Claude Code",
          "serverIds": ["srv-1"],
          "serverAliases": ["prod-1"],
          "groupLabel": "group:prod",
          "tier": "production",
          "level": "exec",
          "createdAt": 1_700_000_000_000,
          "expiresAt": nil,
          "approvedByDevice": "iPhone",
        ]
      ],
    ]
    let event = try HostEvent(json: raw)
    guard case .sshLeases(let leases) = event else {
      Issue.record("Expected HostEvent.sshLeases")
      return
    }
    #expect(leases.count == 1)
    #expect(leases[0].id == "lease-1")
    #expect(leases[0].tier == .production)
    #expect(leases[0].level == .exec)
    #expect(leases[0].expiresAt == nil)
  }

  @Test func sendsExpectedRpcParametersForSshSessionMethods() async throws {
    let leaseJSON: JSONValue = [
      [
        "id": "lease-9",
        "sessionId": "s1",
        "agentName": "Codex",
        "serverIds": ["srv-1"],
        "serverAliases": ["api-1"],
        "tier": "standard",
        "level": "read",
        "createdAt": 1_700_000_000_000,
        "expiresAt": 1_700_000_900_000,
        "approvedByDevice": "Mac",
      ]
    ]
    let channel = SshRecordingChannel([
      "ssh.listLeases": .success(leaseJSON),
      "ssh.revokeLease": .success(["revoked": 1]),
    ])
    let client = HostClient(channel: channel)

    // answerSshAccess：allow / allowReadOnly 带 durationMinutes；deny 不带 durationMinutes
    try await client.answerSshAccess("s1", entryId: "e1", decision: .allow, durationMinutes: 15)
    try await client.answerSshAccess("s1", entryId: "e2", decision: .allowReadOnly, durationMinutes: 0)
    try await client.answerSshAccess("s1", entryId: "e3", decision: .deny, durationMinutes: 30)

    // answerSshExec：run 带 canary/canaryAlias；deny 不带 canary/canaryAlias
    try await client.answerSshExec("s1", entryId: "e4", decision: .run, canary: true, canaryAlias: "api-1")
    try await client.answerSshExec("s1", entryId: "e5", decision: .deny, canary: true, canaryAlias: "api-1")

    // answerSshRollout
    try await client.answerSshRollout("s1", entryId: "e4", decision: .continue)
    try await client.answerSshRollout("s1", entryId: "e4", decision: .stop)

    // listSshLeases & revokeSshLease
    let allLeases = try await client.listSshLeases()
    let sessionLeases = try await client.listSshLeases(sessionId: "s1")
    let revokedOne = try await client.revokeSshLease(leaseId: "lease-9")
    let revokedAll = try await client.revokeSshLease(all: true)

    #expect(allLeases.count == 1 && allLeases[0].id == "lease-9")
    #expect(sessionLeases.count == 1)
    #expect(revokedOne == 1 && revokedAll == 1)

    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "sessions.answerSshAccess",
        "sessions.answerSshAccess",
        "sessions.answerSshAccess",
        "sessions.answerSshExec",
        "sessions.answerSshExec",
        "sessions.answerSshRollout",
        "sessions.answerSshRollout",
        "ssh.listLeases",
        "ssh.listLeases",
        "ssh.revokeLease",
        "ssh.revokeLease",
      ])
    #expect(asked[0].params == ["sessionId": "s1", "entryId": "e1", "decision": "allow", "durationMinutes": 15])
    #expect(
      asked[1].params == ["sessionId": "s1", "entryId": "e2", "decision": "allow_readonly", "durationMinutes": 0])
    #expect(asked[2].params == ["sessionId": "s1", "entryId": "e3", "decision": "deny"])
    #expect(
      asked[3].params == [
        "sessionId": "s1", "entryId": "e4", "decision": "run", "canary": true, "canaryAlias": "api-1",
      ])
    #expect(asked[4].params == ["sessionId": "s1", "entryId": "e5", "decision": "deny"])
    #expect(asked[5].params == ["sessionId": "s1", "entryId": "e4", "decision": "continue"])
    #expect(asked[6].params == ["sessionId": "s1", "entryId": "e4", "decision": "stop"])
    #expect(asked[7].params == [:])
    #expect(asked[8].params == ["sessionId": "s1"])
    #expect(asked[9].params == ["leaseId": "lease-9"])
    #expect(asked[10].params == ["all": true])

    // 旧主机不支持 ssh.listLeases 时返回空数组不抛错
    let legacyChannel = SshRecordingChannel([
      "ssh.listLeases": .failure(HostRequestError(code: "unknown_method", message: "Unknown method"))
    ])
    let legacyClient = HostClient(channel: legacyChannel)
    #expect(try await legacyClient.listSshLeases(sessionId: "s1").isEmpty)
  }

  @Test func turnSettlementDefersClosingWhileSshEntriesAreActive() {
    let turnEnd = ThreadEntry.turnEnd(TurnEndEntry(id: "end-1", stopReason: .endTurn, durationMs: 1200))
    let pendingAccess = ThreadEntry.sshAccess(
      SshAccessEntry(
        id: "acc-1", targets: [], requestedLevel: .read, reason: "Read logs",
        defaultDurationMinutes: 30, expiresAt: 1000, outcome: nil, after: nil))
    let settledAccess = ThreadEntry.sshAccess(
      SshAccessEntry(
        id: "acc-1", targets: [], requestedLevel: .read, reason: "Read logs",
        defaultDurationMinutes: 30, expiresAt: 1000, outcome: .denied, after: nil))
    let runningExec = ThreadEntry.sshExec(
      SshExecEntry(
        id: "exec-1", targets: [], command: "uptime", hasProduction: false,
        highRiskMatches: [], defaultCanary: false, canaryTargetAlias: "",
        fullAccessOverride: false, expiresAt: nil, phase: .rolling, outcome: nil, after: nil))
    let settledExec = ThreadEntry.sshExec(
      SshExecEntry(
        id: "exec-1", targets: [], command: "uptime", hasProduction: false,
        highRiskMatches: [], defaultCanary: false, canaryTargetAlias: "",
        fullAccessOverride: false, expiresAt: nil, phase: .settled, outcome: .denied, after: nil))

    #expect(!TurnSettlement.allowsClosingItems(in: [turnEnd, pendingAccess][...], runState: .idle))
    #expect(TurnSettlement.allowsClosingItems(in: [turnEnd, settledAccess][...], runState: .idle))
    #expect(!TurnSettlement.allowsClosingItems(in: [turnEnd, runningExec][...], runState: .idle))
    #expect(TurnSettlement.allowsClosingItems(in: [turnEnd, settledExec][...], runState: .idle))
  }
}
