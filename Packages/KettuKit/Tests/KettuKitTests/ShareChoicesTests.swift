import Foundation
import Testing

@testable import KettuKit

@Suite struct ShareChoicesTests {
  private let mac = HostInfo(id: "mac", name: "Mac", kind: .laptop, system: "macOS")
  private let box = HostInfo(id: "box", name: "Box", kind: .server, system: "Linux")
  private let agents = [
    ShareChoices.Agent(id: "claude-code", name: "Claude Code"),
    ShareChoices.Agent(id: "codex", name: "Codex"),
  ]

  private func project(_ path: String, name: String, openedAt: Double = 100) throws -> Project {
    let json: JSONValue = [
      "path": .string(path),
      "name": .string(name),
      "missing": false,
      "lastOpenedAt": .double(openedAt),
    ]
    return try json.decode(as: Project.self)
  }

  private func summary(
    _ id: String,
    agent: String,
    path: String,
    updatedAt: Double,
    createdAt: Double? = nil,
    origin: String = "user",
    scratch: Bool = false,
    parentId: String? = nil,
    archivedAt: Double? = nil,
    prepared: Bool = false
  ) throws -> SessionSummary {
    var json: JSONObject = [
      "id": .string(id),
      "agentId": .string(agent),
      "projectPath": .string(path),
      "scratch": .bool(scratch),
      "status": "ready",
      "attention": "none",
      "permissionCount": 0,
      "createdAt": .double(createdAt ?? updatedAt),
      "updatedAt": .double(updatedAt),
      "origin": .string(origin),
      "missing": false,
    ]
    if let parentId { json["parentId"] = .string(parentId) }
    if let archivedAt { json["archivedAt"] = .double(archivedAt) }
    if prepared { json["prepared"] = .object(["config": .array([]), "openedAt": .double(updatedAt)]) }
    return try JSONValue.object(json).decode(as: SessionSummary.self)
  }

  @Test func keepsProjectAgentBeyondTenRecentSessions() throws {
    let target = try project("/work/target", name: "target")
    let other = try project("/work/other", name: "other")
    let old = try summary("old", agent: "codex", path: target.path, updatedAt: 1)
    let newer = try (2...13).map { index in
      try summary("s\(index)", agent: "claude-code", path: other.path, updatedAt: Double(index))
    }
    let allSummaries = [old] + newer
    let shareSessions = allSummaries.map {
      ShareChoices.Session(hostId: mac.id, summary: $0, projectName: $0.projectPath == target.path ? "target" : "other")
    }

    let choices = ShareChoices(
      hosts: [(mac, ([target, other], shareSessions, agents, ShareChoices.projectAgents(from: allSummaries)), false)],
      previous: nil)

    #expect(choices.sessions.count == ShareChoices.recent)
    #expect(!choices.sessions.contains { $0.id == "old" })
    #expect(choices.agentId(hostId: mac.id, projectPath: target.path, projectName: "target") == "codex")
    #expect(choices.agentId(hostId: mac.id, projectPath: other.path, projectName: "other") == "claude-code")
  }

  @Test func distinguishesSameNamedProjectsByPathAndHost() throws {
    let workApp = try project("/work/app", name: "app")
    let personalApp = try project("/personal/app", name: "app")
    let boxApp = try project("/work/app", name: "app")
    let macSummaries = [
      try summary("m1", agent: "codex", path: workApp.path, updatedAt: 10),
      try summary("m2", agent: "claude-code", path: personalApp.path, updatedAt: 20),
    ]
    let boxSummaries = [
      try summary("b1", agent: "gemini", path: boxApp.path, updatedAt: 30)
    ]
    let boxAgents = agents + [ShareChoices.Agent(id: "gemini", name: "Gemini")]

    let choices = ShareChoices(
      hosts: [
        (
          mac,
          (
            [workApp, personalApp],
            macSummaries.map { ShareChoices.Session(hostId: mac.id, summary: $0, projectName: "app") },
            agents,
            ShareChoices.projectAgents(from: macSummaries)
          ),
          false
        ),
        (
          box,
          (
            [boxApp],
            boxSummaries.map { ShareChoices.Session(hostId: box.id, summary: $0, projectName: "app") },
            boxAgents,
            ShareChoices.projectAgents(from: boxSummaries)
          ),
          false
        ),
      ],
      previous: nil)

    #expect(choices.agentId(hostId: mac.id, projectPath: workApp.path, projectName: "app") == "codex")
    #expect(choices.agentId(hostId: mac.id, projectPath: personalApp.path, projectName: "app") == "claude-code")
    #expect(choices.agentId(hostId: box.id, projectPath: boxApp.path, projectName: "app") == "gemini")
  }

  @Test func fallsBackWhenRememberedAgentIsUnavailable() throws {
    let workApp = try project("/work/app", name: "app")
    let personalApp = try project("/personal/app", name: "app")
    let otherAgents = [
      ShareChoices.Agent(id: "claude-code", name: "Claude Code"),
      ShareChoices.Agent(id: "gemini", name: "Gemini"),
    ]
    let choices = ShareChoices(
      hosts: [
        ShareChoices.Host(
          info: mac,
          projects: [workApp, personalApp],
          agents: otherAgents,
          projectAgents: [workApp.path: "codex", personalApp.path: "gemini"])
      ],
      sessions: [
        ShareChoices.Session(
          hostId: mac.id,
          summary: try summary("s1", agent: "gemini", path: personalApp.path, updatedAt: 50),
          projectName: "app")
      ])

    #expect(choices.agentId(hostId: mac.id, projectPath: workApp.path, projectName: "app") == "claude-code")

    let noAgents = ShareChoices(
      hosts: [
        ShareChoices.Host(
          info: mac, projects: [workApp], agents: [], projectAgents: [workApp.path: "codex"])
      ],
      sessions: [])
    #expect(noAgents.agentId(hostId: mac.id, projectPath: workApp.path, projectName: "app") == nil)
  }

  @Test func fallsBackWhenNoRecordExists() throws {
    let fresh = try project("/work/fresh", name: "fresh")
    let choices = ShareChoices(
      hosts: [(mac, ([fresh], [], agents, [:]), false)],
      previous: nil)

    #expect(choices.agentId(hostId: mac.id, projectPath: fresh.path, projectName: "fresh") == "claude-code")
    #expect(choices.agentId(hostId: "unknown", projectPath: fresh.path, projectName: "fresh") == nil)
  }

  @Test func decodesOlderFileWithoutProjectAgents() throws {
    let oldJSON = """
      {
        "hosts": [
          {
            "info": { "id": "mac", "name": "Mac", "kind": "laptop", "system": "macOS" },
            "projects": [],
            "agents": [
              { "id": "claude-code", "name": "Claude Code" },
              { "id": "codex", "name": "Codex" }
            ],
            "offline": false
          }
        ],
        "sessions": [
          {
            "hostId": "mac",
            "id": "s1",
            "agentId": "codex",
            "title": "Old session",
            "projectName": "app",
            "waiting": false,
            "updatedAt": 10
          }
        ]
      }
      """
    let decoded = try JSONDecoder().decode(ShareChoices.self, from: Data(oldJSON.utf8))
    #expect(decoded.host(mac.id)?.projectAgents == nil)
    #expect(decoded.agentId(hostId: mac.id, projectPath: "/work/app", projectName: "app") == "codex")
    #expect(decoded.agentId(hostId: mac.id, projectPath: "/work/other", projectName: "other") == "claude-code")

    let oldWithoutAgentsJSON = """
      {
        "hosts": [
          {
            "info": { "id": "mac", "name": "Mac", "kind": "laptop", "system": "macOS" },
            "projects": []
          }
        ],
        "sessions": [
          {
            "hostId": "mac",
            "id": "s1",
            "agentId": "codex",
            "projectName": "app",
            "waiting": false,
            "updatedAt": 10
          }
        ]
      }
      """
    let legacy = try JSONDecoder().decode(ShareChoices.self, from: Data(oldWithoutAgentsJSON.utf8))
    #expect(legacy.agentId(hostId: mac.id, projectPath: "/work/app", projectName: "app") == "codex")
  }

  @Test func preservesProjectAgentsWhileHostIsUnloadedAndIgnoresNonUserSessions() throws {
    let app = try project("/work/app", name: "app")
    let previous = ShareChoices(
      hosts: [
        (
          mac,
          (
            [app], [], agents,
            ShareChoices.projectAgents(from: [
              try summary("u1", agent: "codex", path: app.path, updatedAt: 10),
              try summary("b1", agent: "claude-code", path: app.path, updatedAt: 50, origin: "bot_work"),
              try summary("sub1", agent: "claude-code", path: app.path, updatedAt: 60, origin: "subagent"),
              try summary("kid1", agent: "claude-code", path: app.path, updatedAt: 70, parentId: "u1"),
              try summary("arch1", agent: "claude-code", path: app.path, updatedAt: 80, archivedAt: 80),
              try summary("prep1", agent: "claude-code", path: app.path, updatedAt: 90, prepared: true),
              try summary("scr1", agent: "claude-code", path: app.path, updatedAt: 100, scratch: true),
            ])
          ),
          false
        )
      ],
      previous: nil)

    #expect(previous.agentId(hostId: mac.id, projectPath: app.path, projectName: "app") == "codex")

    let unloaded = ShareChoices(hosts: [(mac, nil, false)], previous: previous)
    #expect(unloaded.agentId(hostId: mac.id, projectPath: app.path, projectName: "app") == "codex")

    let emptyReload = ShareChoices(hosts: [(mac, ([app], [], agents, [:]), false)], previous: previous)
    #expect(emptyReload.agentId(hostId: mac.id, projectPath: app.path, projectName: "app") == "codex")

    let removedProject = ShareChoices(hosts: [(mac, ([], [], agents, [:]), false)], previous: previous)
    #expect(removedProject.host(mac.id)?.projectAgents == [:])
  }
}
