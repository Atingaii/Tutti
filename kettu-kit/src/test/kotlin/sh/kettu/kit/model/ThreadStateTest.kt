package sh.kettu.kit.model

import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNotSame
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.core.KettuJson
import java.io.File

class ThreadStateTest {

    private fun obj(raw: String): JsonObject = KettuJson.parseToJsonElement(raw).jsonObject

    private fun sampleSessionJson(id: String = "s-1", status: String = "ready"): JsonObject = obj(
        """
        {
          "id": "$id",
          "agentId": "claude-code",
          "projectPath": "/workspace/app",
          "status": "$status",
          "title": "初始标题",
          "config": [],
          "commands": [],
          "createdAt": 1000,
          "updatedAt": 1000,
          "origin": "user",
          "queue": [],
          "queuePaused": false
        }
        """.trimIndent(),
    )

    @Test
    fun `所有核心 ThreadEntry 种类解码与待办请求转换准确`() {
        val entries = listOf(
            obj("""{ "id": "u1", "kind": "user", "content": [{ "kind": "text", "text": "你好" }], "at": 1000 }"""),
            obj("""{ "id": "a1", "kind": "agent", "markdown": "回复内容", "streaming": true }"""),
            obj("""{ "id": "t1", "kind": "thought", "markdown": "思考中...", "streaming": false, "durationMs": 320 }"""),
            obj(
                """
                {
                  "id": "tool-perm",
                  "kind": "tool",
                  "toolCallId": "tc-1",
                  "title": "Run shell",
                  "toolKind": "execute",
                  "status": "running",
                  "inputDigest": { "size": 4096, "lines": 80 },
                  "content": [{ "kind": "digest", "of": "diff", "size": 2048, "path": "App.kt", "added": 12, "removed": 3 }],
                  "permission": {
                    "requestId": "req-1",
                    "options": [{ "id": "allow", "name": "Allow", "kind": "allow_once" }],
                    "plan": { "markdown": "# 计划", "previous": "# 旧计划" }
                  }
                }
                """.trimIndent(),
            ),
            obj(
                """
                {
                  "id": "tool-q",
                  "kind": "tool",
                  "toolCallId": "tc-2",
                  "title": "AskUser",
                  "toolKind": "other",
                  "status": "running",
                  "permission": {
                    "requestId": "req-2",
                    "options": [],
                    "questions": [{ "header": "Scope", "question": "选择方案", "options": [{ "label": "A", "description": "方案A" }], "multiSelect": false }]
                  }
                }
                """.trimIndent(),
            ),
            obj(
                """
                {
                  "id": "tool-mcp",
                  "kind": "tool",
                  "toolCallId": "tc-3",
                  "title": "MCP Auth",
                  "toolKind": "other",
                  "status": "running",
                  "permission": {
                    "requestId": "req-3",
                    "options": [],
                    "elicitation": { "kind": "form", "server": "linear", "message": "输入团队", "fields": [{ "key": "team", "type": "text", "title": "Team", "required": true }] }
                  }
                }
                """.trimIndent(),
            ),
            obj("""{ "id": "dev1", "kind": "device_access", "deviceId": "ios-sim:1", "deviceName": "iPhone 17" }"""),
            obj("""{ "id": "mcp1", "kind": "project_mcp", "servers": [{ "name": "linear", "target": "https://mcp.linear.app" }] }"""),
            obj("""{ "id": "site1", "kind": "browser_origin", "origin": "https://example.com" }"""),
            obj("""{ "id": "mem1", "kind": "memory", "layer": "global", "action": "remember", "title": "规则", "status": "proposed", "draft": { "title": "规则", "description": "中文", "body": "全中文" } }"""),
            obj("""{ "id": "ask1", "kind": "control_ask", "surface": "browser", "step": "sign_in", "reason": "请完成登录" }"""),
            obj("""{ "id": "hook1", "kind": "project_hooks", "hooks": [{ "event": "PreToolUse", "target": "echo hi" }] }"""),
            obj("""{ "id": "rpt1", "kind": "problem_report", "title": "连接中断", "details": "详细日志" }"""),
            obj("""{ "id": "pub1", "kind": "market_publish", "action": "publish", "item": { "name": "my-skill", "slug": "my-skill", "kind": "skill", "description": "desc" }, "visibility": "public", "version": "1.0.0", "folder": "/p", "files": [{ "path": "SKILL.md", "size": 100 }], "bytes": 100 }"""),
            obj("""{ "id": "set1", "kind": "settings_change", "asked": true, "items": [{ "id": "i1", "place": "Git", "name": "后台拉取", "from": { "value": false, "text": "Off" }, "to": { "value": true, "text": "On" }, "section": "git", "row": "backgroundFetch" }] }"""),
            obj("""{ "id": "surf1", "kind": "surface_access", "surface": "terminal", "targetId": "term-1", "targetName": "zsh" }"""),
            obj("""{ "id": "sm1", "kind": "session_message", "content": [{ "kind": "text", "text": "子会话完成" }], "senderId": "child-1" }"""),
            obj("""{ "id": "future1", "kind": "quantum_beam", "foo": 123 }"""),
        )

        val decoded = entries.map { ThreadEntry.fromJson(it) }
        assertTrue(decoded[0] is ThreadEntry.User)
        assertTrue(decoded[1] is ThreadEntry.Agent)
        assertTrue(decoded[2] is ThreadEntry.Thought)
        assertTrue(decoded[3].toPendingRequest() is ThreadRequest.PlanApproval)
        assertTrue(decoded[4].toPendingRequest() is ThreadRequest.Questions)
        assertTrue(decoded[5].toPendingRequest() is ThreadRequest.Elicitation)
        assertTrue(decoded[6].toPendingRequest() is ThreadRequest.DeviceAccess)
        assertTrue(decoded[7].toPendingRequest() is ThreadRequest.ProjectMcp)
        assertTrue(decoded[8].toPendingRequest() is ThreadRequest.HostAccess)
        assertTrue(decoded[9].toPendingRequest() is ThreadRequest.MemoryProposal)
        assertTrue(decoded[10].toPendingRequest() is ThreadRequest.ControlStep)
        assertTrue(decoded[11].toPendingRequest() is ThreadRequest.ProjectHooks)
        assertTrue(decoded[12].toPendingRequest() is ThreadRequest.ProblemReport)
        assertTrue(decoded[13].toPendingRequest() is ThreadRequest.MarketPublish)
        assertTrue(decoded[14].toPendingRequest() is ThreadRequest.SettingsChange)
        assertTrue(decoded[15].toPendingRequest() is ThreadRequest.SurfaceAccess)
        assertEquals("child-1", (decoded[16] as ThreadEntry.User).entry.from?.sessionId)
        assertEquals(ThreadEntry.Unsupported("future1", "quantum_beam"), decoded[17])
    }

    @Test
    fun `ThreadState 快照、增量文本合并、分页、截断、原子回滚与序号断层检测正确`() {
        val snapshot = SessionSnapshot(
            session = sampleSessionJson(status = "running"),
            entries = listOf(
                obj("""{ "id": "e1", "kind": "user", "content": [{ "kind": "text", "text": "写个函数" }] }"""),
            ),
            seq = 10,
            older = 5,
        )
        val state = ThreadState.fromSnapshot(snapshot)
        assertEquals(1, state.entries.size)
        assertEquals(10, state.seq)
        assertEquals(5, state.older)

        // 批量补丁：新增 Agent 条目 + 多次流式追加文本 + 更新会话标题
        val batches = listOf(
            PatchBatch(
                sessionId = "s-1",
                seq = 11,
                patches = listOf(
                    Patch.EntryAdd(obj("""{ "id": "e2", "kind": "agent", "markdown": "Hello", "streaming": true }""")),
                    Patch.EntryAppendText("e2", ", "),
                    Patch.EntryAppendText("e2", "Kettu!"),
                ),
            ),
            PatchBatch(
                sessionId = "s-1",
                seq = 12,
                patches = listOf(
                    Patch.EntryUpdate("e2", buildJsonObject { put("streaming", false) }),
                    Patch.SessionUpdate(buildJsonObject { put("status", "ready"); put("title", "新标题") }),
                ),
            ),
        )
        state.apply(batches)
        assertEquals(12, state.seq)
        assertEquals("新标题", state.session.title)
        assertEquals(SessionStatus.READY, state.session.status)
        val agent = state.entries[1] as ThreadEntry.Agent
        assertEquals("Hello, Kettu!", agent.entry.markdown)
        assertEquals(false, agent.entry.streaming)

        // 序号断层检测（seq 12 -> 14 缺少 13）
        assertThrows(PatchGapException::class.java) {
            state.apply(listOf(PatchBatch(sessionId = "s-1", seq = 14, patches = emptyList())))
        }

        // 原子回滚：批次中第 2 条补丁失败时，第 1 条修改不得残留
        assertThrows(UnknownEntryException::class.java) {
            state.apply(
                listOf(
                    Patch.SessionUpdate(buildJsonObject { put("title", "不应生效") }),
                    Patch.EntryAppendText("missing-id", "boom"),
                ),
            )
        }
        assertEquals("新标题", state.session.title)

        // 向上加载更早一页（自动去重并置前）
        state.applyPage(
            OlderPage(
                entries = listOf(
                    obj("""{ "id": "e0", "kind": "user", "content": [{ "kind": "text", "text": "更早消息" }] }"""),
                    obj("""{ "id": "e1", "kind": "user", "content": [{ "kind": "text", "text": "重复条目" }] }"""),
                ),
                older = null,
            ),
        )
        assertEquals(listOf("e0", "e1", "e2"), state.order)
        assertNull(state.older)

        // 截断（从 e1 起删除 e1 及之后的 e2）
        state.applyPatch(Patch.ThreadTruncate("e1"))
        assertEquals(listOf("e0"), state.order)

        // 重置
        state.applyPatch(Patch.ThreadReset)
        assertTrue(state.order.isEmpty())
    }

    @Test
    fun `StreamBuffer 批量合并与 ToolTimes 耗时计算与 DeviceCache 磁盘持久化正常`(@TempDir tempDir: File) = runTest {
        val batched = flowOf(1, 2, 3, 4).batched().toList()
        assertEquals(listOf(1, 2, 3, 4), batched.flatten())

        val times = ToolTimes()
        val toolThread = ThreadState.fromSnapshot(SessionSnapshot(session = sampleSessionJson(), entries = emptyList(), seq = 1))
        // 首次 observe 标记已初始化
        times.observe(toolThread, nowMillis = 900L)
        toolThread.applyPatch(
            Patch.EntryAdd(obj("""{ "id": "t1", "kind": "tool", "toolCallId": "c1", "title": "Read", "toolKind": "read", "status": "in_progress" }""")),
        )
        times.observe(toolThread, nowMillis = 1000L)
        assertEquals(1000L, times.startMillis("t1"))
        assertNull(times.durationMillis("t1"))
        toolThread.applyPatch(
            Patch.EntryUpdate("t1", buildJsonObject { put("status", "completed") }),
        )
        times.observe(toolThread, nowMillis = 1450L)
        assertEquals(450L, times.durationMillis("t1"))

        // DeviceCache 写盘、恢复与超出 threadsPerHost 的 LRU 淘汰
        val cache = DeviceCache(
            folder = tempDir,
            limits = DeviceCache.Limits(threadsPerHost = 2, entriesPerThread = 50, bytesPerThread = 64 * 1024),
            delayMillis = 10L,
        )
        val lists = CachedLists(savedAt = 1000L, projects = listOf(Project("/p", "p")))
        cache.save(lists, hostId = "host-1")

        for (idx in 1..3) {
            val st = ThreadState.fromSnapshot(
                SessionSnapshot(
                    session = sampleSessionJson(id = "s-$idx"),
                    entries = listOf(obj("""{ "id": "m-$idx", "kind": "user", "content": [{ "kind": "text", "text": "msg $idx" }] }""")),
                    seq = idx,
                ),
            )
            cache.save(st, hostId = "host-1", savedAtMillis = 1000L * idx)
        }
        cache.flushNow()

        assertEquals(1, cache.lists("host-1")?.projects?.size)
        // s-1 最旧应被淘汰，仅保留 s-2 和 s-3
        assertNull(cache.thread("s-1", hostId = "host-1"))
        assertNotNull(cache.thread("s-2", hostId = "host-1"))
        assertNotNull(cache.thread("s-3", hostId = "host-1"))
        assertTrue(cache.size() > 0L)
        cache.close()
    }

    @Test
    fun `entries 快照缓存、原地增量应用 revision 递增与失败精准回滚`() {
        val state = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(status = "running"),
                entries = listOf(
                    obj("""{ "id": "u1", "kind": "user", "content": [{ "kind": "text", "text": "你好" }] }"""),
                    obj("""{ "id": "a1", "kind": "agent", "markdown": "开头", "streaming": true }"""),
                ),
                seq = 1,
            ),
        )

        // 连续多次读取 entries 应命中缓存，返回同一不可变实例
        val firstSnapshot = state.entries
        val secondSnapshot = state.entries
        assertSame(firstSnapshot, secondSnapshot)
        val rev0 = state.revision

        // 常规流式追加原地生效：revision 递增且 entries 生成新快照，旧快照引用不受后续修改污染
        state.applyPatch(
            PatchBatch(
                sessionId = "s-1",
                seq = 2,
                patches = listOf(
                    Patch.EntryAppendText("a1", "，继续输出"),
                ),
            ),
        )
        assertNotEquals(rev0, state.revision)
        val afterAppend = state.entries
        assertNotSame(firstSnapshot, afterAppend)
        assertSame(afterAppend, state.entries)
        assertEquals("开头", (firstSnapshot[1] as ThreadEntry.Agent).entry.markdown)
        assertEquals("开头，继续输出", (afterAppend[1] as ThreadEntry.Agent).entry.markdown)

        // 原地事务回滚：同一批次先新增条目 + 追加已有条目 + 更新会话，再遇到非法补丁时必须全部恢复原状
        val revBeforeFailure = state.revision
        assertThrows(UnknownEntryException::class.java) {
            state.apply(
                listOf(
                    Patch.EntryAdd(obj("""{ "id": "temp-added", "kind": "agent", "markdown": "临时", "streaming": true }""")),
                    Patch.EntryAppendText("a1", "不该保留"),
                    Patch.SessionUpdate(buildJsonObject { put("title", "不该生效") }),
                    Patch.EntryAppendText("non-existent", "boom"),
                ),
            )
        }
        assertEquals(revBeforeFailure, state.revision)
        assertEquals(listOf("u1", "a1"), state.order)
        assertEquals("初始标题", state.session.title)
        assertEquals("开头，继续输出", (state.entries[1] as ThreadEntry.Agent).entry.markdown)
        assertNull(state.raw["temp-added"])
        assertSame(afterAppend, state.entries)
    }

    @Test
    fun `DeviceCache 缓存未变条目字节数，静默防抖与最长等待上限及后台 flush 均正确`(@TempDir tempDir: File) {
        val clock = java.util.concurrent.atomic.AtomicLong(10_000L)
        val cache = DeviceCache(
            folder = tempDir,
            limits = DeviceCache.Limits(threadsPerHost = 4, entriesPerThread = 50, bytesPerThread = 64 * 1024),
            delayMillis = 120L,
            maxWaitMillis = 300L,
            nowMs = { clock.get() },
        )
        try {
            val thread = ThreadState.fromSnapshot(
                SessionSnapshot(
                    session = sampleSessionJson(id = "s-stream", status = "running"),
                    entries = listOf(
                        obj("""{ "id": "u1", "kind": "user", "content": [{ "kind": "text", "text": "写代码" }] }"""),
                        obj("""{ "id": "t1", "kind": "tool", "toolCallId": "c1", "title": "Read", "toolKind": "read", "status": "completed" }"""),
                        obj("""{ "id": "a1", "kind": "agent", "markdown": "第一句", "streaming": true }"""),
                    ),
                    seq = 1,
                ),
            )
            // 首次落盘：3 条条目全部首次编码计长
            cache.save(thread, hostId = "host-1", savedAtMillis = 10_000L)
            cache.flushNow()
            assertEquals(3, cache.encodedEntryCountForTest)

            // 仅修改最后一条 a1：u1 与 t1 引用不变，第二次落盘应只重算 1 条
            thread.applyPatch(
                PatchBatch(
                    sessionId = "s-stream",
                    seq = 2,
                    patches = listOf(Patch.EntryAppendText("a1", "，第二句")),
                ),
            )
            clock.set(20_000L)
            cache.save(thread, hostId = "host-1", savedAtMillis = 20_000L)
            cache.flushNow()
            assertEquals(4, cache.encodedEntryCountForTest)

            // 持续高频写入推迟静默防抖，但达到 maxWaitMillis 后立即允许落盘
            val threadFile = File(File(File(tempDir, DeviceCache.hashId("host-1")), "threads"), "${DeviceCache.hashId("s-stream")}.json")
            assertTrue(threadFile.isFile)
            assertEquals(20_000L, threadFile.lastModified())

            clock.set(30_000L)
            cache.save(thread, hostId = "host-1", savedAtMillis = 30_000L)
            // 超过 maxWaitMillis 后再次写入，waitMs 被钳位为 0 立即写盘
            clock.set(30_500L)
            cache.save(thread, hostId = "host-1", savedAtMillis = 30_500L)
            val deadline = System.currentTimeMillis() + 2_000L
            // The atomic move precedes setting the saved timestamp.
            while (threadFile.lastModified() != 30_500L && System.currentTimeMillis() < deadline) {
                Thread.sleep(15L)
            }
            assertEquals(30_500L, threadFile.lastModified())
        } finally {
            cache.close()
        }
    }

    @Test
    fun `preserveOlderPrefixFrom keeps loaded history prefix and earlier cursor on overlapping snapshot`() {
        val previous = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-hist"),
                entries = listOf(
                    obj("""{ "id": "e4", "kind": "user", "content": [{ "kind": "text", "text": "four" }] }"""),
                    obj("""{ "id": "e5", "kind": "agent", "markdown": "five", "streaming": false }"""),
                ),
                seq = 10,
                older = 30,
            ),
        )
        previous.applyPage(
            OlderPage(
                entries = listOf(
                    obj("""{ "id": "e2", "kind": "user", "content": [{ "kind": "text", "text": "two" }] }"""),
                    obj("""{ "id": "e3", "kind": "agent", "markdown": "three", "streaming": false }"""),
                ),
                older = 10,
            ),
        )

        val fresh = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-hist"),
                entries = listOf(
                    obj("""{ "id": "e4", "kind": "user", "content": [{ "kind": "text", "text": "four" }] }"""),
                    obj("""{ "id": "e5", "kind": "agent", "markdown": "five updated", "streaming": false }"""),
                    obj("""{ "id": "e6", "kind": "user", "content": [{ "kind": "text", "text": "six" }] }"""),
                ),
                seq = 12,
                older = 30,
            ),
        )

        val preserved = fresh.preserveOlderPrefixFrom(previous)
        assertTrue(preserved)
        assertEquals(listOf("e2", "e3", "e4", "e5", "e6"), fresh.order)
        assertEquals(10, fresh.older)
        assertEquals("five updated", (fresh.byId["e5"] as ThreadEntry.Agent).entry.markdown)
    }

    @Test
    fun `preserveOlderPrefixFrom clears older cursor when previous reached thread start`() {
        val previous = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-start"),
                entries = listOf(
                    obj("""{ "id": "e3", "kind": "user", "content": [{ "kind": "text", "text": "three" }] }"""),
                ),
                seq = 5,
                older = 2,
            ),
        )
        previous.applyPage(
            OlderPage(
                entries = listOf(
                    obj("""{ "id": "e1", "kind": "user", "content": [{ "kind": "text", "text": "one" }] }"""),
                    obj("""{ "id": "e2", "kind": "agent", "markdown": "two", "streaming": false }"""),
                ),
                older = null,
            ),
        )

        val fresh = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-start"),
                entries = listOf(
                    obj("""{ "id": "e3", "kind": "user", "content": [{ "kind": "text", "text": "three" }] }"""),
                ),
                seq = 6,
                older = 2,
            ),
        )

        assertTrue(fresh.preserveOlderPrefixFrom(previous))
        assertEquals(listOf("e1", "e2", "e3"), fresh.order)
        assertNull(fresh.older)
    }

    @Test
    fun `preserveOlderPrefixFrom skips when snapshot has no older page or does not overlap`() {
        val previous = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-gap"),
                entries = listOf(
                    obj("""{ "id": "e1", "kind": "user", "content": [{ "kind": "text", "text": "one" }] }"""),
                    obj("""{ "id": "e2", "kind": "agent", "markdown": "two", "streaming": false }"""),
                ),
                seq = 4,
                older = null,
            ),
        )

        // Full snapshot (older == null) must not prepend stale entries.
        val fullReset = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-gap"),
                entries = listOf(
                    obj("""{ "id": "e2", "kind": "agent", "markdown": "two", "streaming": false }"""),
                ),
                seq = 5,
                older = null,
            ),
        )
        assertEquals(false, fullReset.preserveOlderPrefixFrom(previous))
        assertEquals(listOf("e2"), fullReset.order)

        // Disjoint snapshot with a gap must not stitch across missing entries.
        val disjoint = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = sampleSessionJson(id = "s-gap"),
                entries = listOf(
                    obj("""{ "id": "e9", "kind": "user", "content": [{ "kind": "text", "text": "nine" }] }"""),
                ),
                seq = 12,
                older = 8,
            ),
        )
        assertEquals(false, disjoint.preserveOlderPrefixFrom(previous))
        assertEquals(listOf("e9"), disjoint.order)
        assertEquals(8, disjoint.older)
    }
}
