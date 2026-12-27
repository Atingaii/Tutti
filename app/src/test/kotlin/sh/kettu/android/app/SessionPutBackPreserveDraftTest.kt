package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.PluginMentionRef
import sh.kettu.kit.model.RewoundView
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.remote.KnownHost
import java.io.File

class SessionPutBackPreserveDraftTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun sampleHost(
        channel: FixtureChannel,
        drafts: DraftStore,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkMac",
            publicKey = ByteArray(32) { 42 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        drafts = drafts,
    )

    private fun attachment(id: String, name: String): Attachment = Attachment(
        id = id,
        type = "file",
        name = name,
        mimeType = "text/plain",
        size = 12,
    )

    private fun pluginMention(id: String, item: String): PluginMentionRef = PluginMentionRef(
        pluginId = id,
        source = "issues",
        item = item,
        word = "$id:$item",
        name = "Item $item",
    )

    private fun pageRef(tabId: String, name: String): ContentRef.Page = ContentRef.Page(
        tabId = tabId,
        name = name,
    )

    private fun draftResponseJson(content: List<UserContent>): JsonObject = buildJsonObject {
        put("draft", KettuJson.encodeToJsonElement(content))
    }

    private fun contentResponseJson(content: List<UserContent>): JsonObject = buildJsonObject {
        put("content", KettuJson.encodeToJsonElement(content))
    }

    private fun sessionSnapshotJson(
        sessionId: String,
        rewound: RewoundView? = RewoundView(turns = 1),
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = "claude-code",
            projectPath = "/work/kettu",
            status = SessionStatus.READY,
            title = "Put Back Draft Preservation",
            origin = SessionOrigin.USER,
            rewound = rewound,
        )
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", buildJsonArray {})
            put("seq", 1)
        }
    }

    private fun baseChannel(
        sessionId: String,
        rewound: RewoundView? = RewoundView(turns = 1),
        onPutBack: suspend (JsonObject) -> JsonObject,
        onAddAttachment: (suspend (JsonObject) -> Attachment)? = null,
        onRewind: (suspend (JsonObject) -> JsonObject)? = null,
    ): FixtureChannel {
        val channel = FixtureChannel()
            .handle("sessions.open") { sessionSnapshotJson(sessionId = sessionId, rewound = rewound) }
            .handle("sessions.snapshot") { sessionSnapshotJson(sessionId = sessionId, rewound = rewound) }
            .handle("sessions.watch") { JsonNull }
            .respondOk("sessions.unwatch")
            .respondOk("sessions.attachEarly")
            .respondOk("sessions.prompt")
            .respondOk("attachments.remove")
            .handle("attachments.held") { params ->
                params["ids"] as? JsonArray ?: buildJsonArray {}
            }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }
            .handle("sessions.putBack") { params -> onPutBack(params) }
        if (onAddAttachment != null) {
            channel.handle("attachments.add") { params ->
                KettuJson.encodeToJsonElement(onAddAttachment(params))
            }
        }
        if (onRewind != null) {
            channel.handle("sessions.rewind") { params -> onRewind(params) }
        }
        return channel
    }

    @Test
    fun `putBackRewound restores saved draft payload when no edits occur while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val savedAttachment = attachment("att-old", "old.txt")
        val rewoundAttachment = attachment("att-rewound", "rewound.txt")
        val savedPlugin = pluginMention("github", "old-1")
        val rewoundPlugin = pluginMention("github", "rewound-1")
        val savedPage = pageRef("tab-old", "Old Tab")
        val rewoundPage = pageRef("tab-rewound", "Rewound Tab")
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-normal",
                onRewind = {
                    contentResponseJson(
                        listOf(
                            UserContent.Text("rewound prompt"),
                            UserContent.Ref(ContentRef.AttachmentRef(rewoundAttachment)),
                            UserContent.Ref(ContentRef.Link("src/Rewound.kt", "Rewound.kt")),
                            UserContent.Ref(ContentRef.Plugin(rewoundPlugin)),
                            UserContent.Ref(rewoundPage),
                        ),
                    )
                },
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-normal")
            session.open()
            session.updateDraft("old")
            session.addPaste("long pre-rewind paste")
            session.addAnnotation("quoted line", "pre-rewind note")
            session.addSharedFile("src/Old.kt")
            session.addPluginMention(savedPlugin)
            session.addPageRef(savedPage)

            session.editFromMessage("u-1")
            assertEquals("rewound prompt\n\nold", session.state.value.draft)
            assertEquals(listOf(rewoundAttachment), session.state.value.attachments)

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            putBackGate.complete(
                listOf(
                    UserContent.Text("old"),
                    UserContent.Ref(ContentRef.AttachmentRef(savedAttachment)),
                    UserContent.Ref(ContentRef.Link("src/Old.kt", "Old.kt")),
                    UserContent.Ref(ContentRef.Plugin(savedPlugin)),
                    UserContent.Ref(savedPage),
                ),
            )

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("old", after.draft)
            assertTrue(after.pasted.isEmpty())
            assertTrue(after.annotations.isEmpty())
            assertEquals(listOf(savedAttachment), after.attachments)
            assertEquals(listOf("src/Old.kt"), after.pendingFiles)
            assertEquals(listOf(savedPlugin), after.pendingPluginMentions)
            assertEquals(listOf(savedPage), after.pendingPages)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound preserves newly typed draft text while waiting and persists across cold start`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val putBackGate = CompletableDeferred<List<UserContent>>()
        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-typed-draft",
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-typed-draft")
            session.open()
            session.updateDraft("rewound message")
            session.addPaste("kept paste")
            session.addAnnotation("kept quote", "kept note")

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            // User types a new draft while sessions.putBack is still in flight.
            session.updateDraft("typed while waiting")

            // Host resolves with the pre-rewind draft payload ("old").
            putBackGate.complete(listOf(UserContent.Text("old")))

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("typed while waiting", after.draft)
            assertEquals(listOf("kept paste"), after.pasted.map { it.text })
            assertEquals(listOf("kept note"), after.annotations.map { it.note })

            // Verify persisted draft also retains the newly typed text across cold start.
            drafts.flushNow()
            val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
            val coldHost = sampleHost(
                channel = baseChannel(
                    sessionId = "sess-typed-draft",
                    rewound = null,
                    onPutBack = { draftResponseJson(emptyList()) },
                ),
                drafts = coldDrafts,
            )
            try {
                val restored = coldHost.sessionModel("sess-typed-draft").state.value
                assertEquals("typed while waiting", restored.draft)
                assertEquals(listOf("kept paste"), restored.pasted.map { it.text })
                assertEquals(listOf("kept note"), restored.annotations.map { it.note })
            } finally {
                coldHost.stop()
                coldDrafts.flushNow()
            }
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound preserves attachments, refs, pastes, and annotations added while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val savedAttachment = attachment("att-old", "old.txt")
        val rewoundAttachment = attachment("att-rewound", "rewound.txt")
        val newAttachment = attachment("att-new", "new.txt")
        val savedPlugin = pluginMention("github", "old-1")
        val newPlugin = pluginMention("github", "new-2")
        val savedPage = pageRef("tab-old", "Old Tab")
        val newPage = pageRef("tab-new", "New Tab")
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-concurrent-attachments",
                onRewind = {
                    contentResponseJson(
                        listOf(
                            UserContent.Text("rewound turn"),
                            UserContent.Ref(ContentRef.AttachmentRef(rewoundAttachment)),
                            UserContent.Ref(ContentRef.Link("src/Rewound.kt", "Rewound.kt")),
                        ),
                    )
                },
                onAddAttachment = { newAttachment },
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-concurrent-attachments")
            session.open()
            session.addPaste("pre-rewind paste")
            session.addAnnotation("pre-rewind quote", "pre-rewind note")
            session.editFromMessage("u-1")
            assertEquals("rewound turn", session.state.value.draft)
            assertEquals(listOf(rewoundAttachment), session.state.value.attachments)

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            // User adds an attachment, file, plugin mention, page ref, paste, and annotation while waiting,
            // without changing the draft text itself.
            session.attach(load = { Triple("hello".toByteArray(), "text/plain", "new.txt") })
            session.addSharedFile("src/New.kt")
            session.addPluginMention(newPlugin)
            session.addPageRef(newPage)
            session.addPaste("new paste while waiting")
            session.addAnnotation("new quote", "new note")

            putBackGate.complete(
                listOf(
                    UserContent.Text("old"),
                    UserContent.Ref(ContentRef.AttachmentRef(savedAttachment)),
                    UserContent.Ref(ContentRef.Link("src/Old.kt", "Old.kt")),
                    UserContent.Ref(ContentRef.Plugin(savedPlugin)),
                    UserContent.Ref(savedPage),
                ),
            )

            val after = session.state.value
            assertFalse(after.puttingBack)
            // Untouched text restores from payload, while all concurrently added attachments/refs/pastes/annotations survive.
            assertEquals("old", after.draft)
            assertEquals(listOf(savedAttachment, newAttachment), after.attachments)
            assertEquals(listOf("src/Old.kt", "src/New.kt"), after.pendingFiles)
            assertEquals(listOf(savedPlugin, newPlugin), after.pendingPluginMentions)
            assertEquals(listOf(savedPage, newPage), after.pendingPages)
            assertEquals(listOf("new paste while waiting"), after.pasted.map { it.text })
            assertEquals(listOf("new note"), after.annotations.map { it.note })
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound preserves in-flight attachment upload that finishes while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val uploadedAttachment = attachment("att-inflight", "photo.txt")
        val uploadGate = CompletableDeferred<Attachment>()
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-inflight-upload",
                onAddAttachment = { uploadGate.await() },
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-inflight-upload")
            session.open()
            session.updateDraft("rewound text")

            // Attachment upload starts before Put back, then completes while Put back is still in flight.
            session.attach(load = { Triple("data".toByteArray(), "text/plain", "photo.txt") })
            assertEquals(1, session.state.value.uploading)

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            uploadGate.complete(uploadedAttachment)
            assertEquals(0, session.state.value.uploading)
            assertEquals(listOf(uploadedAttachment), session.state.value.attachments)

            // Host returns empty pre-rewind draft.
            putBackGate.complete(emptyList())

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("", after.draft)
            assertEquals(listOf(uploadedAttachment), after.attachments)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound does not resurrect attachment or ref explicitly removed while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val savedAttachment = attachment("att-old", "old.txt")
        val savedPlugin = pluginMention("github", "old-1")
        val savedPage = pageRef("tab-old", "Old Tab")
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-remove-while-waiting",
                onAddAttachment = { savedAttachment },
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-remove-while-waiting")
            session.open()
            session.attach(load = { Triple("old".toByteArray(), "text/plain", "old.txt") })
            session.addSharedFile("src/Old.kt")
            session.addPluginMention(savedPlugin)
            session.addPageRef(savedPage)

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            // User removes the pre-rewind items while Put back is in flight.
            session.removeAttachment(savedAttachment.id)
            session.removeSharedFile("src/Old.kt")
            session.removePluginMention(savedPlugin)
            session.removePageRef(savedPage.tabId)

            putBackGate.complete(
                listOf(
                    UserContent.Text("old"),
                    UserContent.Ref(ContentRef.AttachmentRef(savedAttachment)),
                    UserContent.Ref(ContentRef.Link("src/Old.kt", "Old.kt")),
                    UserContent.Ref(ContentRef.Plugin(savedPlugin)),
                    UserContent.Ref(savedPage),
                ),
            )

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertTrue(after.attachments.isEmpty())
            assertTrue(after.pendingFiles.isEmpty())
            assertTrue(after.pendingPluginMentions.isEmpty())
            assertTrue(after.pendingPages.isEmpty())
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound does not inject stale draft when send clears composer while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val savedAttachment = attachment("att-old", "old.txt")
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-send-while-waiting",
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-send-while-waiting")
            session.open()
            session.updateDraft("message to send")

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            // User sends the current composer message and begins drafting another while Put back is in flight.
            session.send()
            assertEquals("", session.state.value.draft)
            session.updateDraft("fresh draft after send")

            putBackGate.complete(
                listOf(
                    UserContent.Text("old"),
                    UserContent.Ref(ContentRef.AttachmentRef(savedAttachment)),
                    UserContent.Ref(ContentRef.Link("src/Old.kt", "Old.kt")),
                ),
            )

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("fresh draft after send", after.draft)
            assertTrue(after.attachments.isEmpty())
            assertTrue(after.pendingFiles.isEmpty())
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound ignores duplicate calls while in flight and keeps edits on RPC failure`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val newAttachment = attachment("att-new", "new.txt")
        val putBackGate = CompletableDeferred<JsonObject>()
        var putBackCalls = 0

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-fail-and-dedupe",
                onAddAttachment = { newAttachment },
                onPutBack = {
                    putBackCalls += 1
                    putBackGate.await()
                },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-fail-and-dedupe")
            session.open()
            session.updateDraft("rewound text")

            session.putBackRewound()
            session.putBackRewound()
            assertEquals(1, putBackCalls)
            assertTrue(session.state.value.puttingBack)

            session.updateDraft("typed while failing")
            session.attach(load = { Triple("hi".toByteArray(), "text/plain", "new.txt") })

            putBackGate.completeExceptionally(HostRpcException("internal", "Temporary error"))

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("typed while failing", after.draft)
            assertEquals(listOf(newAttachment), after.attachments)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound preserves edited text together with newly added attachment and refs`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val rewoundAttachment = attachment("att-rewound", "rewound.txt")
        val newAttachment = attachment("att-new", "new.txt")
        val newPlugin = pluginMention("github", "new-9")
        val newPage = pageRef("tab-new", "Docs Tab")
        val putBackGate = CompletableDeferred<List<UserContent>>()

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-text-and-attachments",
                onRewind = {
                    contentResponseJson(
                        listOf(
                            UserContent.Text("rewound prompt"),
                            UserContent.Ref(ContentRef.AttachmentRef(rewoundAttachment)),
                        ),
                    )
                },
                onAddAttachment = { newAttachment },
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-text-and-attachments")
            session.open()
            session.editFromMessage("u-1")
            assertEquals("rewound prompt", session.state.value.draft)
            assertEquals(listOf(rewoundAttachment), session.state.value.attachments)

            session.putBackRewound()
            assertTrue(session.state.value.puttingBack)

            // User replaces draft text AND attaches new items while Put back is still pending.
            session.updateDraft("brand new question")
            session.attach(load = { Triple("new".toByteArray(), "text/plain", "new.txt") })
            session.addSharedFile("src/Fresh.kt")
            session.addPluginMention(newPlugin)
            session.addPageRef(newPage)
            session.addPaste("pasted while waiting")
            session.addAnnotation("reply quote", "reply note")

            putBackGate.complete(listOf(UserContent.Text("old")))

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("brand new question", after.draft)
            assertEquals(listOf(newAttachment), after.attachments)
            assertEquals(listOf("src/Fresh.kt"), after.pendingFiles)
            assertEquals(listOf(newPlugin), after.pendingPluginMentions)
            assertEquals(listOf(newPage), after.pendingPages)
            assertEquals(listOf("pasted while waiting"), after.pasted.map { it.text })
            assertEquals(listOf("reply note"), after.annotations.map { it.note })
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `putBackRewound preserves intentionally cleared draft text while waiting`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val putBackGate = CompletableDeferred<List<UserContent>>()
        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-cleared-draft",
                onPutBack = { draftResponseJson(putBackGate.await()) },
            ),
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-cleared-draft")
            session.open()
            session.updateDraft("rewound message")

            session.putBackRewound()
            session.updateDraft("")

            putBackGate.complete(listOf(UserContent.Text("old")))

            val after = session.state.value
            assertFalse(after.puttingBack)
            assertEquals("", after.draft)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }
}
