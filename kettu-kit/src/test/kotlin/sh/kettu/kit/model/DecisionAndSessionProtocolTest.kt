package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.answerDecision
import sh.kettu.kit.client.branches
import sh.kettu.kit.client.cancelContinue
import sh.kettu.kit.client.delegate
import sh.kettu.kit.client.delegateAgents
import sh.kettu.kit.client.forkSession
import sh.kettu.kit.client.outline
import sh.kettu.kit.client.recordRemoteDelegation
import sh.kettu.kit.client.sessionContinuesAt
import sh.kettu.kit.client.switchBranch
import sh.kettu.kit.client.undoDecision
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str

class DecisionAndSessionProtocolTest {

    private fun parseObj(raw: String): JsonObject =
        KettuJson.parseToJsonElement(raw).jsonObject

    // ========================================================================
    // 1. Visual Decision Entry Decoding & Helpers
    // ========================================================================

    @Test
    fun `decodes visual decision entry with current-first ordering, letters, previews, and pending request`() {
        val raw = """
            {
              "kind": "decision",
              "id": "dec-1",
              "at": 1730000000000,
              "title": "Pick header layout",
              "prompt": "Compare the current layout against two proposals.",
              "compare": "swipe",
              "status": "waiting",
              "options": [
                {
                  "id": "opt-a",
                  "label": "Branch badge",
                  "summary": "Compact subtitle pill",
                  "then": "Will update SessionTopBar.kt",
                  "recommended": true,
                  "preview": { "kind": "image", "blobId": "blob-a", "mime": "image/png", "width": 800, "height": 400 }
                },
                {
                  "id": "opt-cur",
                  "label": "Current",
                  "summary": "Existing header",
                  "role": "current",
                  "preview": { "kind": "artifact", "artifactId": "art-1", "version": 2, "path": "index.html" }
                },
                {
                  "id": "opt-b",
                  "label": "Two-line title",
                  "summary": "Larger breadcrumb",
                  "preview": { "kind": "html", "html": "<div>B</div>" }
                },
                {
                  "id": "opt-c",
                  "label": "Future preview",
                  "summary": "Unknown preview kind",
                  "preview": { "kind": "webgl" }
                }
              ]
            }
        """.trimIndent()

        val decoded = ThreadEntry.fromJson(parseObj(raw))
        assertTrue(decoded is ThreadEntry.Decision)
        val entry = (decoded as ThreadEntry.Decision).entry

        assertEquals("dec-1", entry.id)
        assertEquals(DecisionCompareMode.SWIPE, entry.compare)
        assertTrue(entry.isWaiting)
        assertTrue(entry.hasVisualPreviews)

        val ordered = entry.orderedOptions
        assertEquals(listOf("opt-cur", "opt-a", "opt-b", "opt-c"), ordered.map { it.id })
        assertNull(entry.optionLetter("opt-cur"))
        assertEquals("A", entry.optionLetter("opt-a"))
        assertEquals("B", entry.optionLetter("opt-b"))
        assertEquals("C", entry.optionLetter("opt-c"))
        assertEquals("Current", entry.shortLabel(ordered[0]))
        assertEquals("A", entry.shortLabel(ordered[1]))
        assertEquals("opt-a", entry.defaultOptionId)
        assertEquals("art-1" to 2, entry.artifactPreview())
        assertTrue(ordered[0].preview is DecisionOptionPreview.Artifact)
        assertTrue(ordered[1].preview is DecisionOptionPreview.Image)
        assertTrue(ordered[2].preview is DecisionOptionPreview.Html)
        assertEquals(DecisionOptionPreview.Unsupported("webgl"), ordered[3].preview)

        val req = decoded.toPendingRequest()
        assertTrue(req is ThreadRequest.Decision)
        assertEquals("dec-1", req?.id)
    }

    @Test
    fun `settled decision does not produce a pending request and computes canUndo window`() {
        val raw = """
            {
              "kind": "decision",
              "id": "dec-2",
              "title": "Pick card radius",
              "compare": "side",
              "status": "answered",
              "options": [
                { "id": "a", "label": "16dp", "summary": "Rounded" }
              ],
              "answer": {
                "kind": "pick",
                "optionId": "a",
                "at": 1000,
                "undoUntil": 5000,
                "device": { "clientId": "dev-1", "name": "Pixel 9" }
              }
            }
        """.trimIndent()

        val decoded = ThreadEntry.fromJson(parseObj(raw)) as ThreadEntry.Decision
        assertFalse(decoded.entry.isWaiting)
        assertNull(decoded.toPendingRequest())
        assertTrue(decoded.entry.canUndo(nowMs = 4000.0))
        assertFalse(decoded.entry.canUndo(nowMs = 5000.0))
        assertEquals("Pixel 9", decoded.entry.answer?.device?.name)
    }

    @Test
    fun `decisions answer and undo send exact RPC payloads`() = runTest {
        val channel = FixtureChannel { method, params ->
            when (method) {
                "decisions.answer" -> {
                    val obj = params as JsonObject
                    assertEquals("s-1", obj.str("sessionId"))
                    assertEquals("dec-1", obj.str("entryId"))
                    assertEquals("pick", obj.str("kind"))
                    assertEquals("opt-a", obj.str("optionId"))
                    assertEquals("Ship it", obj.str("note"))
                    buildJsonObject {
                        put("answeredAt", 12345.0)
                        put("undoUntil", 13545.0)
                    }
                }
                "decisions.undo" -> {
                    val obj = params as JsonObject
                    assertEquals("s-1", obj.str("sessionId"))
                    assertEquals("dec-1", obj.str("entryId"))
                    buildJsonObject { put("dispatched", true) }
                }
                else -> JsonNull
            }
        }
        val client = HostClient(channel)

        val answer = client.answerDecision(
            sessionId = "s-1",
            entryId = "dec-1",
            kind = DecisionAnswerKind.PICK,
            optionId = "opt-a",
            note = "Ship it",
        )
        assertEquals(12345.0, answer.answeredAt)
        assertEquals(13545.0, answer.undoUntil)

        val undo = client.undoDecision("s-1", "dec-1")
        assertTrue(undo.dispatched)
    }

    // ========================================================================
    // 2. FromKettuEvent on UserEntry
    // ========================================================================

    @Test
    fun `decodes UserEntry with from kettu event without breaking FromSession`() {
        val raw = """
            {
              "kind": "user",
              "id": "u-kettu-1",
              "content": [{ "type": "text", "text": "Continue from where you stopped." }],
              "from": {
                "kind": "kettu",
                "event": { "kind": "resumed", "reason": "update", "waiting": "turn", "version": "0.2.0" }
              }
            }
        """.trimIndent()

        val decoded = ThreadEntry.fromJson(parseObj(raw)) as ThreadEntry.User
        assertNull(decoded.entry.from)
        assertEquals(true, decoded.entry.kettu)
        val ev = decoded.entry.kettuEvent
        assertTrue(ev is FromKettuEvent.Resumed)
        assertEquals(FromKettuEvent.Resumed(reason = "update", waiting = "turn", version = "0.2.0"), ev)
        assertTrue(ev!!.isKettuDivider)
    }

    @Test
    fun `decodes UserEntry with FromSession and top-level retried event`() {
        val raw = """
            {
              "kind": "user",
              "id": "u-retry-1",
              "content": [{ "type": "text", "text": "Retrying turn" }],
              "kettu": true,
              "event": { "kind": "retried" }
            }
        """.trimIndent()

        val decoded = ThreadEntry.fromJson(parseObj(raw)) as ThreadEntry.User
        assertEquals(FromKettuEvent.Retried, decoded.entry.kettuEvent)
        assertTrue(decoded.entry.kettuEvent!!.isKettuDivider)
    }

    // ========================================================================
    // 3. Swarm Snapshot & ThreadState.swarm
    // ========================================================================

    @Test
    fun `decodes session swarm snapshot, ignores legacy swarm_receipt entry safely, and updates on patch`() {
        val sessionObj = parseObj(
            """
            {
              "id": "s-swarm",
              "agentId": "claude",
              "projectPath": "/tmp/app",
              "status": "running",
              "swarm": {
                "swarmId": "sw-1",
                "title": "Android Hi-Fi",
                "status": "active",
                "members": [
                  { "name": "coordinator", "role": "coordinator", "state": "working", "model": "opus" },
                  { "name": "w1", "role": "worker", "state": "working", "model": "sonnet" },
                  { "name": "w2", "role": "worker", "state": "waiting", "model": "sonnet" }
                ],
                "posts": [
                  { "seq": 1, "agent": "coordinator", "text": "Go", "time": "10:00" }
                ],
                "overview": { "doneCount": 1, "totalCount": 2 }
              }
            }
            """.trimIndent(),
        )
        val userEntry = parseObj(
            """
            {
              "kind": "user",
              "id": "u-1",
              "content": [{ "type": "text", "text": "/swarm align Android screens" }]
            }
            """.trimIndent(),
        )
        val state = ThreadState.fromSnapshot(
            SessionSnapshot(session = sessionObj, entries = listOf(userEntry), seq = 1),
        )
        val swarm = state.swarm
        assertNotNull(swarm)
        assertEquals("Android Hi-Fi", swarm!!.title)
        assertEquals(SwarmStatus.ACTIVE, swarm.status)
        assertEquals(2, swarm.workerCount)
        assertEquals(1, swarm.posts.size)
        assertEquals("coordinator", swarm.posts[0].from)
        assertEquals("10:00", swarm.posts[0].time)
        assertEquals(50, swarm.overview?.progressPercent)

        state.applyPatch(
            Patch.SessionUpdate(
                parseObj(
                    """
                    {
                      "swarm": {
                        "swarmId": "sw-1",
                        "title": "Android Hi-Fi",
                        "status": "done",
                        "members": [
                          { "name": "w1", "role": "worker", "state": "waiting" },
                          { "name": "w2", "role": "worker", "state": "waiting" }
                        ],
                        "posts": [
                          { "seq": 1, "agent": "w1", "text": "[done] Done", "time": "10:05" }
                        ],
                        "overview": { "doneCount": 2, "totalCount": 2 }
                      }
                    }
                    """.trimIndent(),
                ),
            ),
        )
        assertEquals(SwarmStatus.DONE, state.swarm?.status)
        assertEquals(100, state.swarm?.overview?.progressPercent)

        val explicit = ThreadEntry.fromJson(
            parseObj(
                """
                {
                  "kind": "swarm_receipt",
                  "id": "sr-1",
                  "swarmId": "sw-1",
                  "title": "Shipped",
                  "status": "done"
                }
                """.trimIndent(),
            ),
        )
        assertTrue(explicit is ThreadEntry.SwarmReceipt)
        assertEquals("sr-1", explicit.id)
    }

    // ========================================================================
    // 4. Branches, Fork Worktree, Outline, Auto-Continue & Delegation RPCs
    // ========================================================================

    @Test
    fun `branches, switchBranch, forkSession, cancelContinue, outline, and delegate RPCs decode cleanly`() = runTest {
        var cancelledId: String? = null
        val channel = FixtureChannel { method, params ->
            when (method) {
                "sessions.branches" -> parseObj(
                    """
                    {
                      "activeLeafId": "b-2",
                      "branchCount": 2,
                      "hasBranches": true,
                      "nodes": [
                        { "id": "b-1", "preview": "Main path", "turnCount": 3, "depth": 0, "isLeaf": true, "isCurrent": false, "onActivePath": false },
                        { "id": "b-2", "parentId": "b-1", "label": "Retry", "preview": "Alt fix", "turnCount": 2, "depth": 1, "isLeaf": true, "isCurrent": true, "onActivePath": true }
                      ]
                    }
                    """.trimIndent(),
                )
                "sessions.switchBranch" -> {
                    val obj = params as JsonObject
                    assertEquals("s-1", obj.str("sessionId"))
                    assertEquals("b-1", obj.str("branchId"))
                    parseObj("""{ "activeLeafId": "b-1", "branchCount": 2, "hasBranches": true, "nodes": [] }""")
                }
                "sessions.fork" -> {
                    val obj = params as JsonObject
                    assertEquals("s-1", obj.str("sessionId"))
                    assertEquals("a-5", obj.str("entryId"))
                    assertEquals("new", obj.str("worktree"))
                    parseObj(
                        """
                        {
                          "id": "s-forked",
                          "agentId": "claude",
                          "projectPath": "/tmp/app",
                          "status": "ready"
                        }
                        """.trimIndent(),
                    )
                }
                "sessions.outline" -> parseObj(
                    """
                    {
                      "entries": [
                        { "pos": 0, "entryId": "u-1", "text": "Fix image bug", "title": "Image fix", "body": "Full prompt", "at": 1730000100000 }
                      ]
                    }
                    """.trimIndent(),
                )
                "sessions.list" -> JsonArray(
                    listOf(
                        parseObj(
                            """
                            {
                              "id": "s-1",
                              "lastTurn": { "reason": "limit", "endedAt": 1000, "continuesAt": 99999999 }
                            }
                            """.trimIndent(),
                        ),
                    ),
                )
                "sessions.cancelContinue" -> {
                    cancelledId = (params as JsonObject).str("sessionId")
                    JsonNull
                }
                "sessions.delegateAgents" -> parseObj(
                    """
                    {
                      "canDelegate": true,
                      "agents": [
                        { "id": "codex", "name": "Codex", "harnessId": "codex", "harnessName": "Codex", "status": "ready", "modes": [] }
                      ]
                    }
                    """.trimIndent(),
                )
                "sessions.delegate" -> {
                    val obj = params as JsonObject
                    assertEquals("s-1", obj.str("sessionId"))
                    assertEquals("codex", obj.str("agentId"))
                    assertEquals(1, obj["content"]!!.jsonArray.size)
                    parseObj("""{ "id": "s-del", "agentId": "codex", "projectPath": "/tmp/app", "status": "running" }""")
                }
                "sessions.recordRemoteDelegation" -> {
                    val obj = params as JsonObject
                    assertEquals("started", obj.str("phase"))
                    assertEquals("Mac Studio", obj.str("targetHostName"))
                    buildJsonObject { put("entryId", "e-del-1") }
                }
                else -> JsonNull
            }
        }
        val client = HostClient(channel)

        val branches = client.branches("s-1")
        assertTrue(branches.hasBranches)
        assertEquals(2, branches.nodes.size)
        assertEquals("b-2", branches.activeLeafId)

        assertEquals("b-1", client.switchBranch("s-1", "b-1").activeLeafId)

        val forked = client.forkSession("s-1", entryId = "a-5", worktree = ForkWorktreeMode.NEW)
        assertEquals("s-forked", forked.id)

        val outline = client.outline("s-1")
        assertEquals(1, outline.size)
        assertEquals("Full prompt", outline[0].body)
        assertEquals(1730000100000.0, outline[0].at)

        assertEquals(99999999.0, client.sessionContinuesAt("s-1"))

        client.cancelContinue("s-1")
        assertEquals("s-1", cancelledId)

        val delAgents = client.delegateAgents("s-1")
        assertTrue(delAgents.canDelegate)
        assertEquals("codex", delAgents.agents.single().id)

        assertEquals("s-del", client.delegate("s-1", "codex", listOf(UserContent.Text("Carry on"))).id)

        val entryId = client.recordRemoteDelegation(
            RemoteDelegationRecord(
                sessionId = "s-1",
                delegationId = "d-1",
                targetHostId = "h-2",
                targetHostName = "Mac Studio",
                targetSessionId = "s-remote",
                targetProjectPath = "/work/app",
                targetProjectName = "app",
                targetAgentId = "claude",
                targetAgentName = "Claude Code",
                targetTitle = "Continued",
            ),
        )
        assertEquals("e-del-1", entryId)
    }

    @Test
    fun `resolves inherited boolean defaultValue for ConfigOption`() {
        val inheritedOn = KettuJson.decodeFromString<ConfigOption>(
            """{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":true}""",
        )
        val inheritedOff = KettuJson.decodeFromString<ConfigOption>(
            """{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":false}""",
        )
        val inheritedUnknown = KettuJson.decodeFromString<ConfigOption>(
            """{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":null}""",
        )
        val explicitOffOverDefaultOn = KettuJson.decodeFromString<ConfigOption>(
            """{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":false,"defaultValue":true}""",
        )

        assertEquals(true, inheritedOn.defaultValue)
        assertEquals(true, inheritedOn.booleanValue)
        assertTrue(inheritedOn.isBooleanOn)
        assertEquals("On", inheritedOn.valueName)

        assertEquals(false, inheritedOff.defaultValue)
        assertEquals(false, inheritedOff.booleanValue)
        assertFalse(inheritedOff.isBooleanOn)
        assertEquals("Off", inheritedOff.valueName)

        assertNull(inheritedUnknown.defaultValue)
        assertNull(inheritedUnknown.booleanValue)
        assertFalse(inheritedUnknown.isBooleanOn)

        assertEquals(false, explicitOffOverDefaultOn.booleanValue)
        assertFalse(explicitOffOverDefaultOn.isBooleanOn)
    }

    @Test
    fun `decodes ConfigOption pending state, tracks ThreadState patches, and reconciles showing overlay`() {
        val turnPending = KettuJson.decodeFromString<ConfigOption>(
            """
            {
              "id": "mode",
              "name": "Permission mode",
              "category": "mode",
              "type": "select",
              "value": "default",
              "choices": [
                {"value": "default", "name": "Ask"},
                {"value": "dangerously-skip-permissions", "name": "Full access"}
              ],
              "pending": {"value": "dangerously-skip-permissions", "wait": "turn"}
            }
            """.trimIndent(),
        )
        val bgPending = KettuJson.decodeFromString<ConfigOption>(
            """
            {
              "id": "mode",
              "name": "Permission mode",
              "category": "mode",
              "type": "select",
              "value": "default",
              "pending": {"value": "dangerously-skip-permissions", "wait": "background"}
            }
            """.trimIndent(),
        )
        val restartingPending = KettuJson.decodeFromString<ConfigOption>(
            """
            {
              "id": "mode",
              "name": "Permission mode",
              "category": "mode",
              "type": "select",
              "value": "default",
              "pending": {"value": "dangerously-skip-permissions", "wait": "restarting"}
            }
            """.trimIndent(),
        )
        val unknownWaitPending = KettuJson.decodeFromString<ConfigOption>(
            """
            {
              "id": "mode",
              "name": "Permission mode",
              "category": "mode",
              "type": "select",
              "value": "default",
              "pending": {"value": "dangerously-skip-permissions", "wait": "future_wait"}
            }
            """.trimIndent(),
        )
        val noPending = KettuJson.decodeFromString<ConfigOption>(
            """{"id":"mode","name":"Permission mode","category":"mode","type":"select","value":"default"}""",
        )

        assertEquals(
            ConfigOption.Pending(value = "dangerously-skip-permissions", wait = ConfigOption.PendingWait.TURN),
            turnPending.pending,
        )
        assertEquals("Full access", turnPending.pendingValueName)
        assertTrue(turnPending.matchesPending(ConfigValue.Text("dangerously-skip-permissions")))
        assertFalse(turnPending.matchesPending(ConfigValue.Text("default")))
        assertEquals(ConfigOption.PendingWait.BACKGROUND, bgPending.pending?.wait)
        assertEquals(ConfigOption.PendingWait.RESTARTING, restartingPending.pending?.wait)
        assertEquals(ConfigOption.PendingWait.TURN, unknownWaitPending.pending?.wait)
        assertNull(noPending.pending)
        assertNull(noPending.pendingValueName)

        // showing() preserves host pending metadata when an in-flight pick matches pending.value,
        // and clears pending optimistically when cancelling back to the active value.
        val matchingOverlay = listOf(turnPending).showing(
            picks = mapOf("mode" to ConfigValue.Text("dangerously-skip-permissions")),
        ).single()
        assertEquals(ConfigValue.Text("default"), matchingOverlay.value)
        assertEquals(turnPending.pending, matchingOverlay.pending)

        val cancelOverlay = listOf(turnPending).showing(
            picks = mapOf("mode" to ConfigValue.Text("default")),
        ).single()
        assertEquals(ConfigValue.Text("default"), cancelOverlay.value)
        assertNull(cancelOverlay.pending)

        // ThreadState preserves pending from snapshot and transitions across session.update patches.
        val snap = KettuJson.decodeFromString<SessionSnapshot>(
            """
            {
              "session": {
                "id": "s-agy-1",
                "agentId": "antigravity",
                "projectPath": "/work/demo",
                "status": "running",
                "config": [
                  {
                    "id": "mode",
                    "name": "Permission mode",
                    "category": "mode",
                    "type": "select",
                    "value": "default",
                    "choices": [
                      {"value": "default", "name": "Ask"},
                      {"value": "dangerously-skip-permissions", "name": "Full access"}
                    ],
                    "pending": {"value": "dangerously-skip-permissions", "wait": "turn"}
                  }
                ]
              },
              "entries": [],
              "seq": 4
            }
            """.trimIndent(),
        )
        val thread = ThreadState.fromSnapshot(snap)
        assertEquals(
            ConfigOption.Pending("dangerously-skip-permissions", ConfigOption.PendingWait.TURN),
            thread.session.config.single().pending,
        )

        thread.applyPatch(
            Patch.SessionUpdate(
                parseObj(
                    """
                    {
                      "config": [
                        {
                          "id": "mode",
                          "name": "Permission mode",
                          "category": "mode",
                          "type": "select",
                          "value": "default",
                          "choices": [
                            {"value": "default", "name": "Ask"},
                            {"value": "dangerously-skip-permissions", "name": "Full access"}
                          ],
                          "pending": {"value": "dangerously-skip-permissions", "wait": "restarting"}
                        }
                      ]
                    }
                    """.trimIndent(),
                ),
            ),
        )
        assertEquals(
            ConfigOption.Pending("dangerously-skip-permissions", ConfigOption.PendingWait.RESTARTING),
            thread.session.config.single().pending,
        )

        thread.applyPatch(
            Patch.SessionUpdate(
                parseObj(
                    """
                    {
                      "config": [
                        {
                          "id": "mode",
                          "name": "Permission mode",
                          "category": "mode",
                          "type": "select",
                          "value": "dangerously-skip-permissions",
                          "choices": [
                            {"value": "default", "name": "Ask"},
                            {"value": "dangerously-skip-permissions", "name": "Full access"}
                          ]
                        }
                      ]
                    }
                    """.trimIndent(),
                ),
            ),
        )
        val settled = thread.session.config.single()
        assertEquals(ConfigValue.Text("dangerously-skip-permissions"), settled.value)
        assertNull(settled.pending)
    }
}
