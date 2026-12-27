package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.time.Instant
import java.time.ZoneOffset
import java.time.ZonedDateTime

/**
 * Unit tests for Swarm member palette, post parsing, lanes timeline derivation, activity counts,
 * board message derivation, and sidebar member rows — ported from desktop `src/shared/swarm.test.ts`.
 */
class SwarmLanesTest {

    private fun at(h: Int, m: Int, s: Int = 0): Long =
        ZonedDateTime.of(2026, 12, 13, h, m, s, 0, ZoneOffset.UTC).toInstant().toEpochMilli()

    private fun iso(h: Int, m: Int, s: Int = 0): String =
        Instant.ofEpochMilli(at(h, m, s)).toString()

    private fun makeMember(
        name: String,
        role: SwarmMemberRole = inferSwarmMemberRole(name),
        state: SwarmMemberState = SwarmMemberState.WAITING,
        model: String? = "gemini-4-neon",
        summary: String? = null,
        sessionId: String? = null,
    ): SwarmMember = SwarmMember(
        name = name,
        role = role,
        state = state,
        model = model,
        conversationId = "conv-$name",
        sessionId = sessionId,
        workspace = SwarmWorkspaceMode.INHERIT,
        channels = listOf(DEFAULT_SWARM_CHANNEL),
        summary = summary,
    )

    private fun makePost(
        seq: Int,
        agent: String,
        text: String,
        time: String = "2026-12-08 12:00:00",
        kind: SwarmPostKind? = null,
        channel: String = DEFAULT_SWARM_CHANNEL,
    ): SwarmPost = SwarmPost(
        seq = seq,
        from = agent,
        text = text,
        time = time,
        kind = inferSwarmPostKind(text, kind?.rawValue),
        channel = channel,
        mentions = parseSwarmMentions(text),
        refs = parseSwarmRefs(text),
    )

    private fun makeSnapshot(
        members: List<SwarmMember>,
        posts: List<SwarmPost>,
        createdAt: String? = iso(11, 41),
    ): SwarmSnapshot = SwarmSnapshot(
        id = "swarm-1",
        title = "Refactor ACP stream parser",
        status = if (members.any { it.state == SwarmMemberState.WORKING }) SwarmStatus.ACTIVE else SwarmStatus.IDLE,
        source = SwarmSource.DISK,
        members = members,
        posts = posts,
        channels = listOf(DEFAULT_SWARM_CHANNEL),
        createdAtIso = createdAt,
    )

    @Test
    fun `infers member roles and normalizes workspace modes`() {
        assertEquals(SwarmMemberRole.COORDINATOR, inferSwarmMemberRole("coordinator"))
        assertEquals(SwarmMemberRole.COORDINATOR, inferSwarmMemberRole("coordinator-1"))
        assertEquals(SwarmMemberRole.VERIFIER, inferSwarmMemberRole("verifier"))
        assertEquals(SwarmMemberRole.VERIFIER, inferSwarmMemberRole("ui-verifier"))
        assertEquals(SwarmMemberRole.VERIFIER, inferSwarmMemberRole("api_verifier-2"))
        assertEquals(SwarmMemberRole.MONITOR, inferSwarmMemberRole("monitor"))
        assertEquals(SwarmMemberRole.MONITOR, inferSwarmMemberRole("monitor-1"))
        assertEquals(SwarmMemberRole.MONITOR, inferSwarmMemberRole("monitor-health"))
        assertEquals(SwarmMemberRole.MONITOR, inferSwarmMemberRole("swarm-monitor"))
        assertEquals(SwarmMemberRole.WORKER, inferSwarmMemberRole("auditor"))
        assertEquals(SwarmMemberRole.WORKER, inferSwarmMemberRole("worker-1"))
        assertEquals(SwarmMemberRole.VERIFIER, inferSwarmMemberRole("custom", "verifier"))
        assertEquals(SwarmMemberRole.MONITOR, inferSwarmMemberRole("custom", "monitor"))
        assertEquals(SwarmMemberRole.WORKER, inferSwarmWorkerRole("coordinator"))
        assertEquals(SwarmMemberRole.VERIFIER, inferSwarmWorkerRole("ui-verifier"))

        assertEquals(SwarmWorkspaceMode.SHARE, normalizeSwarmWorkspaceMode("share"))
        assertEquals(SwarmWorkspaceMode.BRANCH, normalizeSwarmWorkspaceMode("BRANCH"))
        assertEquals(SwarmWorkspaceMode.INHERIT, normalizeSwarmWorkspaceMode("inherit"))
        assertEquals(SwarmWorkspaceMode.INHERIT, normalizeSwarmWorkspaceMode("unknown"))
        assertEquals(SwarmWorkspaceMode.INHERIT, normalizeSwarmWorkspaceMode(null))
    }

    @Test
    fun `parses mentions and refs while ignoring code spans emails and scoped packages`() {
        val mentionText = "@coordinator @all notify @#frontend and @worker-1 (confirm @Worker-1)"
        assertEquals(listOf("coordinator", "all", "#frontend", "worker-1"), parseSwarmMentions(mentionText))

        val trickyMentions = listOf(
            "Contact dev@example.com or install @types/node, ignore `@fake-inline`.",
            "```ts",
            "// @code-worker @all @#secret",
            "const mail = \"bot@kettu.sh\"",
            "```",
            "~~~md",
            "@tilde-worker",
            "~~~",
            "Real mentions: (@echo), followed by @verifier-1.",
        ).joinToString("\n")
        assertEquals(listOf("echo", "verifier-1"), parseSwarmMentions(trickyMentions))

        val refText = listOf(
            "See #12, #3 and duplicate #12; ignore #0, #123abc, #fff, &#39;, https://a.b/#99 and @#42.",
            "Inline `#77` and fenced code:",
            "```",
            "see #88",
            "```",
            "Finally #105!",
        ).joinToString("\n")
        assertEquals(listOf(12, 3, 105), parseSwarmRefs(refText))

        assertEquals(SwarmPostKind.BRIEF, inferSwarmPostKind("@echo Do work", "brief"))
        assertEquals(SwarmPostKind.DONE, inferSwarmPostKind("@coordinator [done] all green"))
        assertEquals(SwarmPostKind.DONE, inferSwarmPostKind("@coordinator [DONE] all green"))
        assertEquals(SwarmPostKind.STALL, inferSwarmPostKind("[stall] blocked on conflict"))
        assertEquals(SwarmPostKind.NORMAL, inferSwarmPostKind("Mentioned `[done]` in code only"))
    }

    @Test
    fun `assigns deterministic member colors with coordinator blue and join-order cycle`() {
        val colors = assignSwarmMemberColors(
            listOf(
                makeMember("coordinator", role = SwarmMemberRole.COORDINATOR),
                makeMember("parser"),
                makeMember("api"),
                makeMember("verifier"),
                makeMember("monitor"),
                makeMember("extra"),
            ),
        )
        assertEquals(
            mapOf(
                "coordinator" to SwarmMemberColorKey.BLUE,
                "parser" to SwarmMemberColorKey.PURPLE,
                "api" to SwarmMemberColorKey.GREEN,
                "verifier" to SwarmMemberColorKey.CYAN,
                "monitor" to SwarmMemberColorKey.PINK,
                "extra" to SwarmMemberColorKey.PURPLE,
            ),
            colors,
        )
        assertEquals("C", swarmMemberInitial("coordinator"))
        assertEquals("P", swarmMemberInitial("@parser"))
    }

    @Test
    fun `strips markdown syntax and done or stall tags for block titles`() {
        assertEquals(
            "Chunk parsing now lives in parseChunk()",
            stripSwarmPostTitle("[done] **Chunk parsing** now lives in `parseChunk()`"),
        )
        assertEquals(
            "Fix mapper",
            stripSwarmPostTitle("## [done]: [Fix mapper](https://example.com)\nsecond line"),
        )
        assertEquals(
            "Actual title on second line",
            stripSwarmPostTitle("[done]\n- Actual title on second line"),
        )
        assertEquals(
            "Blocked: merge conflict in connection.ts",
            stripSwarmPostTitle("[stall] Blocked: merge conflict in `connection.ts`"),
        )
    }

    @Test
    fun `derives done blocks handoff curves and running blocks with idle coordinator omitted`() {
        val members = listOf(
            makeMember("coordinator", state = SwarmMemberState.WAITING, model = "Gemini 4 Neon"),
            makeMember("parser", state = SwarmMemberState.WORKING, model = "Gemini 4 Neon", summary = "Tidying chunk types"),
            makeMember("api", state = SwarmMemberState.WAITING, model = "Gemini 4 Carbon"),
            makeMember("verifier", state = SwarmMemberState.WAITING, model = "Claude Opus 5.5"),
        )
        val posts = listOf(
            makePost(
                seq = 1,
                agent = "coordinator",
                kind = SwarmPostKind.BRIEF,
                time = iso(11, 42),
                text = "@parser Split stream chunk parsing out of mapToolCall.",
            ),
            makePost(
                seq = 2,
                agent = "coordinator",
                kind = SwarmPostKind.BRIEF,
                time = iso(11, 43),
                text = "@api Own session/fork in connection.ts.",
            ),
            makePost(
                seq = 3,
                agent = "parser",
                time = iso(11, 48),
                text = "[done] **Chunk parsing** now lives in `parseChunk()`\ncommit 8f31c9a\n18 new tests pass @verifier",
            ),
            makePost(
                seq = 4,
                agent = "verifier",
                time = iso(11, 52),
                text = "Edge case in #3: empty chunk returns early.",
            ),
            makePost(
                seq = 5,
                agent = "parser",
                time = iso(11, 54),
                text = "@verifier Fixed. Empty chunks now fall through.",
            ),
        )
        val now = at(12, 4)
        val lanes = deriveSwarmLanes(makeSnapshot(members, posts), emptyList(), now, zoneId = ZoneOffset.UTC)

        // Coordinator is waiting for teammates -> idle, no running block.
        assertTrue(lanes.tasks.none { it.agentId == "coordinator" && it.status == SwarmLaneTaskStatus.RUNNING })
        assertEquals(1, lanes.workingCount)
        assertEquals(0, lanes.needsYouCount)

        // Brief -> Done for parser (#1 -> #3), stripped Markdown & [done], plus tooltip summary lines.
        val parserDone1 = lanes.tasks.firstOrNull { it.id == "p-3" }
        assertNotNull(parserDone1)
        assertEquals("parser", parserDone1!!.agentId)
        assertEquals(SwarmLaneTaskStatus.DONE, parserDone1.status)
        assertEquals("Chunk parsing now lives in parseChunk()", parserDone1.title)
        assertEquals(at(11, 42), parserDone1.start)
        assertEquals(at(11, 48), parserDone1.end)
        assertEquals(listOf("commit 8f31c9a", "18 new tests pass @verifier"), parserDone1.summary)
        assertEquals(listOf("p-4"), parserDone1.handoffTo)

        // Coordinator brief #1 connects to parser's first block #3.
        val brief1 = lanes.tasks.firstOrNull { it.id == "p-1" }
        assertEquals(listOf("p-3"), brief1?.handoffTo)

        // Verifier's post #4 starts from parser's @verifier post #3 and hands off via #3 ref to parser #5.
        val verifierReview = lanes.tasks.firstOrNull { it.id == "p-4" }
        assertNotNull(verifierReview)
        assertEquals("verifier", verifierReview!!.agentId)
        assertEquals(SwarmLaneTaskStatus.DONE, verifierReview.status)
        assertEquals(at(11, 48), verifierReview.start)
        assertEquals(at(11, 52), verifierReview.end)
        assertEquals(listOf("p-5"), verifierReview.handoffTo)

        // Parser's post #5 was triggered by verifier's #3 reference at 11:52.
        val parserFix = lanes.tasks.firstOrNull { it.id == "p-5" }
        assertNotNull(parserFix)
        assertEquals(at(11, 52), parserFix!!.start)
        assertEquals(at(11, 54), parserFix.end)

        // Parser's ongoing work extends to now (end null) with member summary title.
        val parserRun = lanes.tasks.firstOrNull { it.id == "run-parser" }
        assertNotNull(parserRun)
        assertEquals("parser", parserRun!!.agentId)
        assertEquals(SwarmLaneTaskStatus.RUNNING, parserRun.status)
        assertEquals("Tidying chunk types", parserRun.title)
        assertEquals(at(11, 54), parserRun.start)
        assertNull(parserRun.end)
    }

    @Test
    fun `supports @all triggers and unprompted fallback window`() {
        val members = listOf(
            makeMember("coordinator", state = SwarmMemberState.WAITING),
            makeMember("monitor", state = SwarmMemberState.WAITING),
            makeMember("worker", state = SwarmMemberState.WAITING),
        )
        val posts = listOf(
            makePost(seq = 1, agent = "monitor", time = iso(11, 50), text = "Watch started."),
            makePost(seq = 2, agent = "monitor", time = iso(11, 50, 30), text = "Heartbeat ok."),
            makePost(seq = 3, agent = "monitor", time = iso(11, 55, 30), text = "Still quiet."),
            makePost(seq = 4, agent = "coordinator", time = iso(11, 56), text = "@all Wrap up now."),
            makePost(seq = 5, agent = "worker", time = iso(11, 58), text = "[done] Wrapped up."),
        )
        val lanes = deriveSwarmLanes(makeSnapshot(members, posts), emptyList(), at(12, 0), zoneId = ZoneOffset.UTC)

        val p1 = lanes.tasks.first { it.id == "p-1" }
        assertEquals(at(11, 49), p1.start)
        assertEquals(at(11, 50), p1.end)

        val p2 = lanes.tasks.first { it.id == "p-2" }
        assertEquals(at(11, 50), p2.start)
        assertEquals(at(11, 50, 30), p2.end)

        val p3 = lanes.tasks.first { it.id == "p-3" }
        assertEquals(at(11, 54, 30), p3.start)
        assertEquals(at(11, 55, 30), p3.end)

        assertEquals(listOf("p-5"), lanes.tasks.first { it.id == "p-4" }.handoffTo)
        val p5 = lanes.tasks.first { it.id == "p-5" }
        assertEquals(at(11, 56), p5.start)
        assertEquals(at(11, 58), p5.end)
    }

    @Test
    fun `derives red stalled blocks until next post or now without counting as working`() {
        val members = listOf(
            makeMember("coordinator", state = SwarmMemberState.WAITING),
            makeMember("api", state = SwarmMemberState.WAITING),
            makeMember("parser", state = SwarmMemberState.WAITING),
        )
        val posts = listOf(
            makePost(
                seq = 1,
                agent = "api",
                time = iso(11, 45),
                text = "[stall] Blocked: merge conflict in connection.ts",
            ),
            makePost(
                seq = 2,
                agent = "api",
                time = iso(11, 52),
                text = "Resolved conflict and continued.",
            ),
            makePost(
                seq = 3,
                agent = "parser",
                time = iso(11, 50),
                text = "[stall] Waiting on fixture schema",
            ),
        )
        val lanes = deriveSwarmLanes(makeSnapshot(members, posts), emptyList(), at(12, 0), zoneId = ZoneOffset.UTC)

        val closedStall = lanes.tasks.firstOrNull { it.id == "stall-1" }
        assertNotNull(closedStall)
        assertEquals("api", closedStall!!.agentId)
        assertEquals(SwarmLaneTaskStatus.FAILED, closedStall.status)
        assertEquals("Blocked: merge conflict in connection.ts", closedStall.title)
        assertEquals(at(11, 45), closedStall.start)
        assertEquals(at(11, 52), closedStall.end)

        val openStall = lanes.tasks.firstOrNull { it.id == "stall-3" }
        assertNotNull(openStall)
        assertEquals("parser", openStall!!.agentId)
        assertEquals(SwarmLaneTaskStatus.FAILED, openStall.status)
        assertEquals("Waiting on fixture schema", openStall.title)
        assertEquals(at(11, 50), openStall.start)
        assertNull(openStall.end)

        assertEquals(0, lanes.workingCount)
        assertEquals(0, lanes.needsYouCount)
    }

    @Test
    fun `derives amber needs-you blocks only from pending approvals and keeps top-bar count identical`() {
        val members = listOf(
            makeMember("coordinator", state = SwarmMemberState.WAITING),
            makeMember("parser", state = SwarmMemberState.WORKING, summary = "Tidying chunk types"),
            makeMember("verifier", state = SwarmMemberState.WORKING, summary = "Running tests"),
            makeMember("api", state = SwarmMemberState.WAITING),
        )
        val posts = listOf(
            makePost(
                seq = 1,
                agent = "verifier",
                time = iso(11, 57),
                text = "@you Can I run the integration suite? It opens a local port on 4319.",
            ),
        )
        val approvals = listOf(
            SwarmPendingApproval(
                memberName = "verifier",
                sessionId = "sess-verifier",
                entryId = "entry-42",
                requestId = "req-42",
                title = "Run the integration suite",
                ask = "pnpm vitest --project acp-integration opens a local port on 4319.",
                requestedAt = at(11, 57, 30),
                approveOptionId = "allow_once",
                rejectOptionId = "reject_once",
            ),
        )
        val snapshot = makeSnapshot(members, posts)
        val lanes = deriveSwarmLanes(snapshot, approvals, at(12, 4), zoneId = ZoneOffset.UTC)

        assertEquals(1, lanes.workingCount)
        assertEquals(1, lanes.needsYouCount)
        assertEquals(SwarmActivityCount(workingCount = 1, needsYouCount = 1), countSwarmActivity(snapshot, approvals))

        val waitingTask = lanes.tasks.firstOrNull { it.status == SwarmLaneTaskStatus.WAITING }
        assertNotNull(waitingTask)
        assertEquals("verifier", waitingTask!!.agentId)
        assertEquals("Run the integration suite", waitingTask.title)
        assertEquals("pnpm vitest --project acp-integration opens a local port on 4319.", waitingTask.ask)
        assertEquals(at(11, 57, 30), waitingTask.start)
        assertNull(waitingTask.end)
        assertFalse(lanes.tasks.any { it.agentId == "verifier" && it.status == SwarmLaneTaskStatus.RUNNING })

        // Board question to `you` carries QUESTION while pending, and flips to ASK once settled.
        val boardPending = deriveSwarmBoardMessages(snapshot, approvals, zoneId = ZoneOffset.UTC)
        assertEquals("verifier", boardPending[0].from)
        assertEquals(listOf("you"), boardPending[0].to)
        assertEquals(SwarmBoardMessageKind.QUESTION, boardPending[0].kind)
        assertEquals("11:57", boardPending[0].at)

        val boardSettled = deriveSwarmBoardMessages(snapshot, emptyList(), zoneId = ZoneOffset.UTC)
        assertEquals(SwarmBoardMessageKind.ASK, boardSettled[0].kind)
    }

    @Test
    fun `computes timeline span for compact 12m and wide 10m to 2h bounds`() {
        assertEquals(SWARM_PANEL_SPAN_MS, computeSwarmTimelineSpan(at(11, 41), at(12, 4), wide = false))
        assertEquals(23L * 60_000L, computeSwarmTimelineSpan(at(11, 41), at(12, 4), wide = true))
        assertEquals(SWARM_MAX_MIN_SPAN_MS, computeSwarmTimelineSpan(at(12, 0), at(12, 3), wide = true))
        assertEquals(SWARM_MAX_MAX_SPAN_MS, computeSwarmTimelineSpan(at(9, 0), at(12, 30), wide = true))
    }

    @Test
    fun `derives sidebar member rows matching lane palette and running or needs-you status`() {
        val snapshot = makeSnapshot(
            members = listOf(
                makeMember("coordinator", state = SwarmMemberState.WAITING),
                makeMember("parser", state = SwarmMemberState.WORKING, sessionId = "s-parser"),
                makeMember("api", state = SwarmMemberState.WAITING, sessionId = "s-api"),
                makeMember("verifier", state = SwarmMemberState.WORKING, sessionId = "s-verifier"),
                makeMember("monitor", state = SwarmMemberState.WAITING, sessionId = "s-monitor"),
            ),
            posts = emptyList(),
        )
        val subagents = listOf(
            SessionSummary(id = "s-parser", agentId = "antigravity", projectPath = "/repo", status = SessionStatus.RUNNING, title = "@parser", parentId = "s-coord", origin = SessionOrigin.SUBAGENT),
            SessionSummary(id = "s-verifier", agentId = "claude-code", projectPath = "/repo", status = SessionStatus.AWAITING_PERMISSION, attention = SessionAttention.PERMISSION, permissionCount = 1, title = "@verifier", parentId = "s-coord", origin = SessionOrigin.SUBAGENT),
        )
        val rows = deriveSwarmSidebarMembers(hasSwarm = true, snapshot = snapshot, subagents = subagents)
        assertEquals(listOf("parser", "api", "verifier", "monitor"), rows.map { it.name })
        assertEquals(
            listOf(SwarmMemberColorKey.PURPLE, SwarmMemberColorKey.GREEN, SwarmMemberColorKey.CYAN, SwarmMemberColorKey.PINK),
            rows.map { it.colorKey },
        )
        assertTrue(rows[0].working && !rows[0].needsYou)
        assertTrue(!rows[1].working && !rows[1].needsYou)
        assertTrue(rows[2].needsYou && !rows[2].working)
        assertTrue(!rows[3].working && !rows[3].needsYou)
    }
}
