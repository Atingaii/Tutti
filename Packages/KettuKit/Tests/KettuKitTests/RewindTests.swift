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

  @Test func reconcilesPutBackDraftWhenUserDoesNotEditWhileWaiting() {
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt\n\nSaved draft",
        currentDraft: "Rewound prompt\n\nSaved draft"
      ) == "Saved draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "Rewound prompt",
        currentDraft: "Rewound prompt"
      ) == ""
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "",
        currentDraft: ""
      ) == "Saved draft"
    )
  }

  @Test func preservesAndMergesTextTypedWhilePutBackIsInFlight() {
    // Empty composer at tap: newly typed text survives empty and non-empty restored responses.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "",
        currentDraft: "New message while waiting"
      ) == "New message while waiting"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "",
        currentDraft: "New message while waiting"
      ) == "Saved draft\n\nNew message while waiting"
    )

    // User appends after the rewound text while waiting: strips abandoned rewound prefix and
    // preserves only the newly typed text (merged below any restored pre-rewind draft).
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "Rewound prompt",
        currentDraft: "Rewound prompt\nFollow up"
      ) == "Follow up"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "Rewound prompt",
        currentDraft: "Rewound prompt follow up "
      ) == "follow up "
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt\n\nSaved draft",
        currentDraft: "Rewound prompt\n\nSaved draft\nNew note"
      ) == "Saved draft\n\nNew note"
    )

    // User prepends before the rewound text while waiting.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "Rewound prompt",
        currentDraft: "Before rewound\nRewound prompt"
      ) == "Before rewound"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt",
        currentDraft: "Before rewound Rewound prompt"
      ) == "Saved draft\n\nBefore rewound"
    )

    // User replaces the rewound text completely or edits in the middle while waiting.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "Rewound prompt",
        currentDraft: "Completely new draft"
      ) == "Completely new draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt",
        currentDraft: "Completely new draft"
      ) == "Saved draft\n\nCompletely new draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Hello world",
        currentDraft: "Hello Kettu world"
      ) == "Saved draft\n\nHello Kettu world"
    )

    // Whitespace-only additions or clearing the rewound text still restore the pre-rewind draft.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt",
        currentDraft: ""
      ) == "Saved draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt",
        currentDraft: "Rewound prompt   \n"
      ) == "Saved draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt",
        currentDraft: "   \nRewound prompt"
      ) == "Saved draft"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "",
        draftAtStart: "",
        currentDraft: "  "
      ) == "  "
    )
  }

  @Test func avoidsDuplicatingRestoredDraftWhilePreservingEditsAroundIt() {
    // User manually deleted the rewound header and left the saved draft intact.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt\n\nSaved draft",
        currentDraft: "Saved draft"
      ) == "Saved draft"
    )
    // User manually deleted the rewound header and extended the saved draft at a whitespace boundary.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt\n\nSaved draft",
        currentDraft: "Saved draft\nExtra line"
      ) == "Saved draft\nExtra line"
    )
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "Saved draft",
        draftAtStart: "Rewound prompt\n\nSaved draft",
        currentDraft: "Prefix note\nSaved draft"
      ) == "Prefix note\nSaved draft"
    )
    // Unrelated word sharing a single-letter prefix with the saved draft is NOT mistaken for it.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "a",
        draftAtStart: "Rewound prompt\n\na",
        currentDraft: "apple"
      ) == "a\n\napple"
    )
    // Whitespace-only restored payload never injects blank lines before newly typed text.
    #expect(
      Rewind.reconcilePutBackDraft(
        restored: "   \n",
        draftAtStart: "Rewound prompt",
        currentDraft: "New text"
      ) == "New text"
    )
  }

  @Test func preservesCommentsAttachmentsAndSurfacesAddedWhilePutBackIsInFlight() throws {
    struct StubComment: Equatable {
      let id: UUID
      let note: String
    }
    struct StubAttachmentItem: Equatable {
      let id: UUID
      let record: KettuKit.Attachment?
      let label: String
    }

    let oldCommentId = UUID()
    let newCommentId = UUID()
    let keptComments = Rewind.reconcilePutBackComments(
      current: [
        StubComment(id: oldCommentId, note: "Before put back"),
        StubComment(id: newCommentId, note: "Added while waiting"),
      ],
      commentIdsAtStart: [oldCommentId],
      id: \.id
    )
    #expect(keptComments == [StubComment(id: newCommentId, note: "Added while waiting")])

    let savedRecord: KettuKit.Attachment = try JSONValue.object([
      "id": "att-saved",
      "type": "file",
      "name": "saved.txt",
    ]).decode()
    let rewoundSentRecord: KettuKit.Attachment = try JSONValue.object([
      "id": "att-sent",
      "type": "image",
      "name": "sent.png",
      "sent": "att-sent",
    ]).decode()
    let droppedUnsentRecord: KettuKit.Attachment = try JSONValue.object([
      "id": "att-old-unsent",
      "type": "file",
      "name": "abandoned.txt",
    ]).decode()
    let addedDuringWaitRecord: KettuKit.Attachment = try JSONValue.object([
      "id": "att-new-unsent",
      "type": "image",
      "name": "new.png",
    ]).decode()

    let savedTile = StubAttachmentItem(id: UUID(), record: savedRecord, label: "reused-saved")
    let sentTile = StubAttachmentItem(id: UUID(), record: rewoundSentRecord, label: "rewound-sent")
    let droppedUnsentTile = StubAttachmentItem(id: UUID(), record: droppedUnsentRecord, label: "old-unsent")
    let newReadyTile = StubAttachmentItem(id: UUID(), record: addedDuringWaitRecord, label: "new-ready")
    let newUploadingTile = StubAttachmentItem(id: UUID(), record: nil, label: "new-uploading")

    let merged = Rewind.reconcilePutBackAttachments(
      restored: [savedRecord],
      current: [sentTile, savedTile, droppedUnsentTile, newReadyTile, newUploadingTile],
      attachmentIdsAtStart: [sentTile.id, savedTile.id, droppedUnsentTile.id],
      limit: AttachmentLimits.count,
      itemId: \.id,
      recordOf: \.record,
      makeItem: { StubAttachmentItem(id: UUID(), record: $0, label: "fresh-\($0.id)") }
    )
    #expect(merged.items == [savedTile, newReadyTile, newUploadingTile])
    // Drops only the abandoned unsent upload from before Put back; never deletes sent or in-flight uploads.
    #expect(merged.droppedUnsentRecordIds == ["att-old-unsent"])

    let restoredRef = ContentRef.terminal(id: "term-saved123", name: "zsh")
    let abandonedRef = ContentRef.terminal(id: "term-old12345", name: "bash")
    let inFlightRef = ContentRef.page(tabId: "tab-new12345", name: "Docs")
    let mergedSurfaces = Rewind.reconcilePutBackSurfaces(
      restored: [restoredRef],
      current: [
        ("@terminal:term-old", abandonedRef),
        ("@terminal:term-sav", restoredRef),
        ("@page:tab-new1", inFlightRef),
      ],
      surfaceTokensAtStart: ["@terminal:term-old", "@terminal:term-sav"],
      tokenForRef: { ref in
        switch ref {
        case .terminal(let id, _): "@terminal:\(String(id.prefix(8)))"
        case .page(let id, _): "@page:\(String(id.prefix(8)))"
        default: nil
        }
      }
    )
    #expect(mergedSurfaces.map(\.token) == ["@terminal:term-sav", "@page:tab-new1"])
    #expect(mergedSurfaces.map(\.ref) == [restoredRef, inFlightRef])

    // Enforces attachment count limit and deduplicates matching restored/in-flight records.
    let overflowTile = StubAttachmentItem(id: UUID(), record: addedDuringWaitRecord, label: "overflow-unsent")
    let capped = Rewind.reconcilePutBackAttachments(
      restored: [savedRecord],
      current: [savedTile, overflowTile],
      attachmentIdsAtStart: [savedTile.id],
      limit: 1,
      itemId: \.id,
      recordOf: \.record,
      makeItem: { StubAttachmentItem(id: UUID(), record: $0, label: "fresh-\($0.id)") }
    )
    #expect(capped.items == [savedTile])
    #expect(capped.droppedUnsentRecordIds == ["att-new-unsent"])

    let duplicateNewTile = StubAttachmentItem(id: UUID(), record: savedRecord, label: "duplicate-saved")
    let deduped = Rewind.reconcilePutBackAttachments(
      restored: [savedRecord],
      current: [duplicateNewTile],
      attachmentIdsAtStart: [],
      limit: AttachmentLimits.count,
      itemId: \.id,
      recordOf: \.record,
      makeItem: { StubAttachmentItem(id: UUID(), record: $0, label: "fresh-\($0.id)") }
    )
    #expect(deduped.items == [duplicateNewTile])
    #expect(deduped.droppedUnsentRecordIds.isEmpty)
  }

  @Test func preservesInFlightDraftAcrossSuspendedPutBackRPC() async throws {
    final class SuspendedPutBackChannel: HostChannel, @unchecked Sendable {
      private let lock = NSLock()
      private var requestStarted: CheckedContinuation<Void, Never>?
      private var pendingReply: CheckedContinuation<JSONValue, any Error>?
      private var started = false

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        #expect(method == "sessions.putBack")
        #expect(params == ["sessionId": "sess-1"])
        return try await withCheckedThrowingContinuation { continuation in
          let notify: CheckedContinuation<Void, Never>?
          lock.lock()
          started = true
          pendingReply = continuation
          notify = requestStarted
          requestStarted = nil
          lock.unlock()
          notify?.resume()
        }
      }

      func messages() -> AsyncStream<ChannelMessage> {
        AsyncStream { $0.finish() }
      }

      func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
          let alreadyStarted: Bool
          lock.lock()
          alreadyStarted = started
          if !alreadyStarted { requestStarted = continuation }
          lock.unlock()
          if alreadyStarted { continuation.resume() }
        }
      }

      func complete(with value: JSONValue) {
        let reply: CheckedContinuation<JSONValue, any Error>?
        lock.lock()
        reply = pendingReply
        pendingReply = nil
        lock.unlock()
        reply?.resume(returning: value)
      }
    }

    let channel = SuspendedPutBackChannel()
    let client = HostClient(channel: channel)

    var draft = "Rewound prompt\n\nSaved draft"
    let snapshot = PutBackDraftSnapshot(text: draft)

    let putBackTask = Task {
      let returned = try await client.putBack("sess-1")
      return Rewind.extractDraftPayload(from: returned)
    }

    await channel.waitUntilStarted()
    // User types new CJK text while sessions.putBack is still waiting for the host response.
    draft += "\n继续补充测试说明"

    channel.complete(with: [
      "draft": [
        ["type": "text", "text": "Saved draft"]
      ]
    ])

    let payload = try await putBackTask.value
    draft = Rewind.reconcilePutBackDraft(
      restored: payload.text,
      draftAtStart: snapshot.text,
      currentDraft: draft
    )
    #expect(draft == "Saved draft\n\n继续补充测试说明")
  }
}
