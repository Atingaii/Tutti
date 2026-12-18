import Foundation
import Testing

@testable import KettuKit

@Suite struct RewindTests {
  private func makeAgent(
    id: String,
    rewind: Bool? = nil,
    rewindFiles: Bool? = nil,
    omitCapabilities: Bool = false
  ) throws -> AgentStatus {
    var json: JSONObject = [
      "id": .string(id),
      "name": .string(id),
      "state": "ready",
      "limits": [],
    ]
    if !omitCapabilities {
      var caps: JSONObject = [:]
      if let rewind { caps["rewind"] = .bool(rewind) }
      if let rewindFiles { caps["rewindFiles"] = .bool(rewindFiles) }
      json["capabilities"] = .object(caps)
    }
    return try JSONValue.object(json).decode()
  }

  private func makeSessionJSON(
    agentId: String = "claude-code",
    status: String = "ready",
    origin: String = "user",
    noRewind: Bool? = nil,
    rewoundTurns: Int? = nil,
    background: [JSONValue]? = nil
  ) -> JSONObject {
    var json: JSONObject = [
      "id": "s-1",
      "agentId": .string(agentId),
      "projectPath": "/repo",
      "status": .string(status),
      "title": nil,
      "config": [],
      "commands": [],
      "usage": nil,
      "error": nil,
      "turnStartedAt": nil,
      "turnStartUsed": nil,
      "createdAt": 1,
      "updatedAt": 1,
      "parentId": nil,
      "origin": .string(origin),
      "subagent": nil,
      "queue": [],
      "queuePaused": false,
    ]
    if let noRewind { json["noRewind"] = .bool(noRewind) }
    if let rewoundTurns { json["rewound"] = ["turns": .int(rewoundTurns)] }
    if let background { json["background"] = .array(background) }
    return json
  }

  private func makeSession(
    agentId: String = "claude-code",
    status: String = "ready",
    origin: String = "user",
    noRewind: Bool? = nil,
    rewoundTurns: Int? = nil,
    background: [JSONValue]? = nil
  ) throws -> SessionView {
    try JSONValue.object(
      makeSessionJSON(
        agentId: agentId,
        status: status,
        origin: origin,
        noRewind: noRewind,
        rewoundTurns: rewoundTurns,
        background: background
      )
    ).decode()
  }

  private func userEntry(
    _ id: String,
    text: String = "hello",
    steered: Bool? = nil,
    from: FromSession? = nil,
    approval: Bool? = nil,
    kettu: Bool? = nil
  ) -> ThreadEntry {
    .user(
      UserEntry(
        id: id,
        content: [.text(text)],
        steered: steered,
        from: from,
        approval: approval,
        kettu: kettu
      )
    )
  }

  private func toolEntry(
    id: String,
    kind: String,
    status: String = "completed",
    locations: [String] = [],
    content: [JSONValue] = []
  ) -> ThreadEntry {
    ThreadEntry(
      json: [
        "kind": "tool",
        "id": .string(id),
        "title": "Tool",
        "toolKind": .string(kind),
        "status": .string(status),
        "content": .array(content),
        "locations": .array(locations.map { ["path": .string($0)] }),
      ]
    )
  }

  @Test func decodesCapabilitiesRewoundNoRewindAndTurnEndUsedWithLegacyDefaults() throws {
    let opencode = try makeAgent(id: "opencode", rewind: true, rewindFiles: true)
    #expect(opencode.capabilities?.rewind == true)
    #expect(opencode.capabilities?.rewindFiles == true)

    let legacyAgent = try makeAgent(id: "claude-code", omitCapabilities: true)
    #expect(legacyAgent.capabilities == nil)

    let snapshot = SessionSnapshot(
      session: makeSessionJSON(agentId: "codex", noRewind: true, rewoundTurns: 2),
      entries: [
        ["kind": "turn_end", "id": "te-1", "stopReason": "end_turn", "durationMs": 1200, "used": 18_500],
        ["kind": "turn_end", "id": "te-legacy", "stopReason": "end_turn", "durationMs": 800],
      ],
      seq: 1
    )
    var thread = try ThreadState(snapshot: snapshot)
    #expect(thread.session.rewound == RewoundView(turns: 2))
    #expect(thread.session.noRewind == true)
    if case .turnEnd(let first)? = thread.byId["te-1"] {
      #expect(first.used == 18_500)
    } else {
      Issue.record("Expected turn_end entry te-1")
    }
    if case .turnEnd(let legacy)? = thread.byId["te-legacy"] {
      #expect(legacy.used == nil)
    } else {
      Issue.record("Expected turn_end entry te-legacy")
    }

    // Applying session.update with rewound: null clears the pending rewind banner.
    try thread.apply([.sessionUpdate(["rewound": .null])])
    #expect(thread.session.rewound == nil)

    // Legacy session JSON omitting rewound and noRewind decodes cleanly to nil.
    let legacySession = try makeSession()
    #expect(legacySession.rewound == nil)
    #expect(legacySession.noRewind == nil)
  }

  @Test func encodesRewindAndPutBackProtocolRequests() async throws {
    let attachmentJSON: JSONValue = [
      "id": "att-1",
      "type": "image",
      "name": "shot.png",
      "mimeType": "image/png",
      "sent": "att-1",
    ]
    let channel = CallRecorder([
      "sessions.rewind": [
        "content": [
          ["type": "text", "text": "Edited prompt"],
          ["type": "ref", "ref": ["kind": "attachment", "attachment": attachmentJSON]],
        ]
      ],
      "sessions.putBack": [
        "draft": [
          ["type": "text", "text": "Saved draft"],
          ["type": "ref", "ref": ["kind": "terminal", "terminalId": "term-1", "name": "zsh"]],
        ]
      ],
    ])
    let client = HostClient(channel: channel)

    let draft: [UserContent] = [.text("Saved draft")]
    let returned = try await client.rewind("sess-1", entryId: "u-2", draft: draft)
    #expect(returned.count == 2)
    #expect(returned.plainText == "Edited prompt")

    let rewindCall = try #require(channel.requests.first)
    #expect(rewindCall.method == "sessions.rewind")
    #expect(rewindCall.params["sessionId"] == "sess-1")
    #expect(rewindCall.params["entryId"] == "u-2")
    #expect(rewindCall.params["draft"] == [["type": "text", "text": "Saved draft"]])

    let restored = try await client.putBack("sess-1")
    #expect(restored.count == 2)
    #expect(restored.plainText == "Saved draft")

    let putBackCall = try #require(channel.requests.last)
    #expect(putBackCall.method == "sessions.putBack")
    #expect(putBackCall.params == ["sessionId": "sess-1"])
  }

  @Test func allowsEditFromHereOnlyForNativeRewindDriversAndBlocksRestrictedSessions() throws {
    let nativeDrivers = [
      try makeAgent(id: "claude-code", rewind: true),
      try makeAgent(id: "codex", rewind: true),
      try makeAgent(id: "opencode", rewind: true, rewindFiles: true),
      try makeAgent(id: "pi", rewind: true),
      try makeAgent(id: "cline", rewind: true),
    ]
    for driver in nativeDrivers {
      #expect(Rewind.canEditSession(try makeSession(agentId: driver.id), agent: driver, archived: false))
    }

    // Drivers without native rewind stay hidden (ACP, DeepSeek Harness, older hosts without capabilities).
    #expect(
      !Rewind.canEditSession(
        try makeSession(agentId: "antigravity"), agent: try makeAgent(id: "antigravity"), archived: false))
    #expect(
      !Rewind.canEditSession(
        try makeSession(agentId: "deepseek"),
        agent: try makeAgent(id: "deepseek", rewind: false),
        archived: false
      )
    )
    #expect(
      !Rewind.canEditSession(
        try makeSession(agentId: "claude-code"),
        agent: try makeAgent(id: "claude-code", omitCapabilities: true),
        archived: false
      )
    )
    #expect(!Rewind.canEditSession(try makeSession(agentId: "claude-code"), agent: nil, archived: false))

    // Session-level blocks match desktop useEditable.
    let claude = try makeAgent(id: "claude-code", rewind: true)
    #expect(!Rewind.canEditSession(try makeSession(noRewind: true), agent: claude, archived: false))
    #expect(!Rewind.canEditSession(try makeSession(origin: "subagent"), agent: claude, archived: false))
    #expect(!Rewind.canEditSession(try makeSession(status: "starting"), agent: claude, archived: false))
    #expect(!Rewind.canEditSession(try makeSession(), agent: claude, archived: true))
    #expect(!Rewind.canEditSession(nil, agent: claude, archived: false))
  }

  @Test func filtersEditableEntriesByTakeoverBoundaryAndPromptEligibility() throws {
    let takeover = ThreadEntry(
      json: ["kind": "takeover", "id": "tk-1", "agentId": "pi", "turns": 1]
    )
    let entries: [ThreadEntry] = [
      userEntry("u-before-switch"),
      takeover,
      userEntry("u-own-1"),
      userEntry("u-steered", steered: true),
      userEntry("u-from", from: FromSession(sessionId: "other", title: "Other")),
      userEntry("u-approval", approval: true),
      userEntry("u-kettu", kettu: true),
      userEntry("\(PendingOptimisticSend.idPrefix)1"),
      userEntry(Rewind.startedOptimisticEntryId),
      userEntry("u-own-2"),
    ]
    let pi = try makeAgent(id: "pi", rewind: true)
    let editable = Rewind.editableEntryIds(
      in: entries, session: try makeSession(agentId: "pi"), agent: pi, archived: false)

    #expect(editable == ["u-own-1", "u-own-2"])
    #expect(Rewind.lastUserEntryId(in: entries) == "u-own-2")
  }

  @Test func computesEditFromFactsForConversationOnlyAndFileRevertingDrivers() throws {
    let entries: [ThreadEntry] = [
      userEntry("u-1", text: "first"),
      .turnEnd(TurnEndEntry(id: "te-1", stopReason: .endTurn, durationMs: 900, used: 12_400)),
      userEntry("u-2", text: "edit files"),
      userEntry("u-2-steered", text: "extra hint", steered: true),
      toolEntry(id: "t-read", kind: "read", status: "completed", locations: ["/repo/a.swift"]),
      toolEntry(
        id: "t-edit-1",
        kind: "edit",
        status: "completed",
        locations: ["/repo/a.swift"],
        content: [
          ["type": "diff", "path": "/repo/a.swift", "oldText": "a", "newText": "b"],
          ["type": "digest", "of": "diff", "size": 100, "path": "/repo/b.swift"],
        ]
      ),
      toolEntry(id: "t-edit-failed", kind: "edit", status: "failed", locations: ["/repo/c.swift"]),
      toolEntry(id: "t-exec", kind: "execute", status: "completed"),
      userEntry("u-3", text: "follow up"),
      .turnEnd(TurnEndEntry(id: "te-3", stopReason: .cancelled, durationMs: 400)),
    ]

    let runningSession = try makeSession(
      agentId: "opencode",
      status: "awaiting_permission",
      background: [
        ["id": "bg-1", "kind": "shell", "title": "dev server", "status": "running", "startedAt": 10],
        ["id": "bg-2", "kind": "shell", "title": "old build", "status": "completed", "startedAt": 5, "endedAt": 9],
      ]
    )
    let openCodeFacts = try #require(
      Rewind.facts(
        in: entries,
        session: runningSession,
        agent: try makeAgent(id: "opencode", rewind: true, rewindFiles: true),
        entryId: "u-2"
      )
    )
    #expect(openCodeFacts.turns == 2)
    #expect(openCodeFacts.files == 2)
    #expect(openCodeFacts.filesBack)
    #expect(openCodeFacts.commands)
    #expect(openCodeFacts.running)
    #expect(openCodeFacts.tasks == 1)
    #expect(openCodeFacts.keptTokens == 12_400)
    #expect(openCodeFacts.needsConfirmation)

    // Latest message with no file edits, no commands, and nothing running skips confirmation.
    let piFacts = try #require(
      Rewind.facts(
        in: entries,
        session: try makeSession(agentId: "pi"),
        agent: try makeAgent(id: "pi", rewind: true),
        entryId: "u-3"
      )
    )
    #expect(piFacts.turns == 1)
    #expect(piFacts.files == 0)
    #expect(!piFacts.filesBack)
    #expect(!piFacts.commands)
    #expect(!piFacts.running)
    #expect(piFacts.tasks == 0)
    #expect(piFacts.keptTokens == 12_400)
    #expect(!piFacts.needsConfirmation)
    #expect(Rewind.lastTurnEndId(in: entries) == "te-3")

    // First message has 0 kept tokens before it.
    let firstFacts = try #require(
      Rewind.facts(
        in: entries,
        session: try makeSession(agentId: "pi"),
        agent: try makeAgent(id: "pi", rewind: true),
        entryId: "u-1"
      )
    )
    #expect(firstFacts.keptTokens == 0)
    #expect(firstFacts.turns == 3)
  }

  @Test func extractsDraftPayloadAndPrependsRewoundText() throws {
    let attachment: KettuKit.Attachment = try JSONValue.object([
      "id": "att-1",
      "type": "file",
      "name": "README.md",
    ]).decode()
    let surface = ContentRef.terminal(id: "term-12345678", name: "zsh")
    let plugin = ContentRef.plugin(
      PluginMentionRef(pluginId: "gh", source: "issues", item: "15", word: "gh:15", name: "#15")
    )
    let content: [UserContent] = [
      .text("<kettu-bot-context>\nRole instructions\n</kettu-bot-context>\n\nFirst paragraph"),
      .text("Second paragraph"),
      .ref(.attachment(attachment)),
      .ref(surface),
      .ref(plugin),
    ]

    let payload = Rewind.extractDraftPayload(from: content)
    #expect(payload.text == "First paragraph\n\nSecond paragraph")
    #expect(payload.attachments == [attachment])
    #expect(payload.surfaces == [surface, plugin])

    #expect(Rewind.prependMessage("Hello", to: "") == "Hello")
    #expect(Rewind.prependMessage("Hello", to: "   \n ") == "Hello")
    #expect(Rewind.prependMessage("Hello", to: "Existing draft") == "Hello\n\nExisting draft")
    #expect(Rewind.prependMessage("", to: "Existing draft") == "Existing draft")
  }
}
