package cn.sparkon.tutti.ui.swarm

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.SwarmMemberState
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost

class SwarmSessionObserverTest {

    private fun testKnownHost(seed: Byte): KnownHost = KnownHost(
        name = "Studio-$seed",
        publicKey = ByteArray(32) { seed },
    )

    private fun swarmJson(
        id: String = "sw-42",
        title: String = "Fix Swarm",
        workerState: String = "waiting",
        posts: List<Pair<Int, String>> = listOf(1 to "Kickoff"),
        progress: Double = 0.25,
    ): JsonObject = buildJsonObject {
        put("id", id)
        put("title", title)
        put("status", "active")
        put("coordinatorSessionId", "sess-coord")
        put(
            "overview",
            buildJsonObject {
                put("goal", "Ship fix")
                put("progress", progress)
            },
        )
        put(
            "members",
            buildJsonArray {
                add(
                    buildJsonObject {
                        put("name", "coordinator")
                        put("role", "coordinator")
                        put("state", "working")
                        put("sessionId", "sess-coord")
                    },
                )
                add(
                    buildJsonObject {
                        put("name", "atlas")
                        put("role", "worker")
                        put("state", workerState)
                        put("sessionId", "sess-worker")
                    },
                )
            },
        )
        put(
            "posts",
            buildJsonArray {
                for ((seq, text) in posts) {
                    add(
                        buildJsonObject {
                            put("seq", seq)
                            put("from", if (seq == 1) "coordinator" else "atlas")
                            put("text", text)
                            put("at", 1_700_000_000_000.0 + seq * 1_000.0)
                        },
                    )
                }
            },
        )
    }

    private fun desktopSessionPatchesEvent(
        sessionId: String,
        seq: Int,
        swarm: JsonObject?,
    ): JsonObject = buildJsonObject {
        put("type", "session.patches")
        put(
            "batch",
            buildJsonObject {
                put("sessionId", sessionId)
                put("seq", seq)
                put(
                    "patches",
                    buildJsonArray {
                        add(
                            buildJsonObject {
                                put("op", "session.update")
                                put(
                                    "changes",
                                    buildJsonObject {
                                        put("swarm", swarm ?: JsonNull)
                                    },
                                )
                            },
                        )
                    },
                )
            },
        )
    }

    private fun coordinatorSnapshotPayload(swarm: JsonObject?, seq: Int = 1): JsonObject = buildJsonObject {
        put(
            "session",
            buildJsonObject {
                put("id", "sess-coord")
                put("agentId", "antigravity")
                put("projectPath", "/work/repo")
                put("status", "ready")
                put("title", "Coordinator")
                if (swarm != null) put("swarm", swarm) else put("swarm", JsonNull)
            },
        )
        put("entries", JsonArray(emptyList()))
        put("seq", seq)
    }

    private fun workerSnapshotPayload(): JsonObject = buildJsonObject {
        put(
            "session",
            buildJsonObject {
                put("id", "sess-worker")
                put("parentId", "sess-coord")
                put("agentId", "antigravity")
                put("projectPath", "/work/repo")
                put("status", "running")
                put("title", "atlas")
                put(
                    "subagent",
                    buildJsonObject {
                        put(
                            "swarmMember",
                            buildJsonObject {
                                put("swarmId", "sw-42")
                                put("coordinatorSessionId", "sess-coord")
                                put("name", "atlas")
                                put("role", "worker")
                            },
                        )
                    },
                )
            },
        )
        put("entries", JsonArray(emptyList()))
        put("seq", 1)
    }

    @Test
    fun `worker observer watches coordinator, refreshes on desktop session patches, clears on null, and unwatches on stop`() =
        runBlocking {
            val rpcOrder = mutableListOf<String>()
            val channel = FixtureChannel()
                .handle("sessions.list") { JsonArray(emptyList()) }
                .handle("projects.list") { JsonArray(emptyList()) }
                .handle("agents.list") { JsonArray(emptyList()) }
                .handle("agents.options") { JsonArray(emptyList()) }
                .handle("tasks.list") { JsonArray(emptyList()) }
                .handle("sessions.watch") { params ->
                    rpcOrder += "watch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.unwatch") { params ->
                    rpcOrder += "unwatch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.snapshot") { params ->
                    val sid = params.str("sessionId") ?: ""
                    rpcOrder += "snapshot:$sid"
                    when (sid) {
                        "sess-coord" -> coordinatorSnapshotPayload(swarmJson(workerState = "waiting"))
                        else -> workerSnapshotPayload()
                    }
                }

            val host = HostModel(
                knownHost = testKnownHost(0x31),
                channel = channel,
                deviceCache = null,
                dispatcher = Dispatchers.Unconfined,
            )
            val observer = SwarmSessionObserver(host = host, sessionId = "sess-worker")
            try {
                observer.start(coordinatorSessionId = "sess-coord", liveThreadSwarm = null)
                host.sessionWatches.flush()

                // Watch must be established on coordinator BEFORE initial snapshot fetch.
                assertEquals(listOf("watch:sess-coord", "snapshot:sess-coord"), rpcOrder)
                assertEquals("sess-coord", observer.activeWatchedCoordinatorId)
                assertEquals(SwarmMemberState.WAITING, observer.state.value.fetchedSnapshot?.member("atlas")?.state)
                assertEquals(1, observer.state.value.fetchedSnapshot?.posts?.size)
                assertEquals(
                    SwarmMemberState.WAITING,
                    SwarmUiCoordinator.cachedSnapshot(host.id, "sess-coord")?.member("atlas")?.state,
                )

                // Desktop pushes session.patches for coordinator: panel refreshes in real time.
                channel.emitEvent(
                    "session.patches",
                    desktopSessionPatchesEvent(
                        sessionId = "sess-coord",
                        seq = 2,
                        swarm = swarmJson(
                            workerState = "working",
                            posts = listOf(1 to "Kickoff", 2 to "Running tests"),
                            progress = 0.75,
                        ),
                    ),
                )
                val updated = observer.state.value.fetchedSnapshot
                assertEquals(SwarmMemberState.WORKING, updated?.member("atlas")?.state)
                assertEquals(2, updated?.posts?.size)
                assertEquals(75, updated?.overview?.progressPercent)
                assertEquals(2, SwarmUiCoordinator.cachedSnapshot(host.id, "sess-coord")?.posts?.size)

                // Desktop clears swarm via session.patches {"swarm": null}.
                channel.emitEvent(
                    "session.patches",
                    desktopSessionPatchesEvent(sessionId = "sess-coord", seq = 3, swarm = null),
                )
                assertNull(observer.state.value.fetchedSnapshot)
                assertTrue(observer.state.value.cleared)
                assertNull(SwarmUiCoordinator.cachedSnapshot(host.id, "sess-coord"))

                // Leaving cleans up the coordinator watch.
                observer.stop()
                host.sessionWatches.flush()
                assertEquals(
                    listOf("watch:sess-coord", "snapshot:sess-coord", "unwatch:sess-coord"),
                    rpcOrder,
                )
            } finally {
                observer.stop()
                SwarmUiCoordinator.removeSnapshot(host.id, "sess-coord")
                host.stop()
            }
        }

    @Test
    fun `worker observer discovers coordinator when initially unknown, catches up after watch, and unwatches on stop`() =
        runBlocking {
            val rpcOrder = mutableListOf<String>()
            var coordSnapshotCalls = 0
            val channel = FixtureChannel()
                .handle("sessions.list") { JsonArray(emptyList()) }
                .handle("projects.list") { JsonArray(emptyList()) }
                .handle("agents.list") { JsonArray(emptyList()) }
                .handle("agents.options") { JsonArray(emptyList()) }
                .handle("tasks.list") { JsonArray(emptyList()) }
                .handle("sessions.watch") { params ->
                    rpcOrder += "watch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.unwatch") { params ->
                    rpcOrder += "unwatch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.snapshot") { params ->
                    val sid = params.str("sessionId") ?: ""
                    rpcOrder += "snapshot:$sid"
                    when (sid) {
                        "sess-worker" -> workerSnapshotPayload()
                        else -> {
                            coordSnapshotCalls += 1
                            if (coordSnapshotCalls == 1) {
                                coordinatorSnapshotPayload(swarmJson(posts = listOf(1 to "Initial")))
                            } else {
                                coordinatorSnapshotPayload(swarmJson(posts = listOf(1 to "Initial", 2 to "Catchup")))
                            }
                        }
                    }
                }

            val host = HostModel(
                knownHost = testKnownHost(0x32),
                channel = channel,
                deviceCache = null,
                dispatcher = Dispatchers.Unconfined,
            )
            val observer = SwarmSessionObserver(host = host, sessionId = "sess-worker")
            try {
                observer.start(coordinatorSessionId = null, liveThreadSwarm = null)
                host.sessionWatches.flush()

                // Discovered sess-coord via worker snapshot, subscribed watch, and ran post-watch catch-up snapshot.
                assertEquals(
                    listOf(
                        "snapshot:sess-worker",
                        "snapshot:sess-coord",
                        "watch:sess-coord",
                        "snapshot:sess-coord",
                    ),
                    rpcOrder,
                )
                assertEquals("sess-coord", observer.activeWatchedCoordinatorId)
                assertEquals(2, observer.state.value.fetchedSnapshot?.posts?.size)

                // Subsequent desktop session.patches without type field (name carried by HostEvent) still refreshes.
                val payloadWithoutType = KettuJson.parseToJsonElement(
                    """
                    {
                      "batch": {
                        "sessionId": "sess-coord",
                        "seq": 5,
                        "patches": [
                          {"op": "session.update", "changes": {"swarm": ${swarmJson(posts = listOf(1 to "Initial", 2 to "Catchup", 3 to "Live"))}}}
                        ]
                      }
                    }
                    """.trimIndent(),
                )
                channel.emitEvent("session.patches", payloadWithoutType)
                assertEquals(3, observer.state.value.fetchedSnapshot?.posts?.size)

                observer.stop()
                host.sessionWatches.flush()
                assertEquals("unwatch:sess-coord", rpcOrder.last())
            } finally {
                observer.stop()
                SwarmUiCoordinator.removeSnapshot(host.id, "sess-coord")
                host.stop()
            }
        }

    @Test
    fun `non-swarm sessions and regular non-swarm subagents never acquire coordinator watches`() = runBlocking {
        val watchCalls = mutableListOf<String>()
        val channel = FixtureChannel()
            .handle("sessions.list") { JsonArray(emptyList()) }
            .handle("projects.list") { JsonArray(emptyList()) }
            .handle("agents.list") { JsonArray(emptyList()) }
            .handle("agents.options") { JsonArray(emptyList()) }
            .handle("tasks.list") { JsonArray(emptyList()) }
            .handle("sessions.watch") { params ->
                watchCalls += "watch:${params.str("sessionId")}"
                JsonNull
            }
            .handle("sessions.unwatch") { params ->
                watchCalls += "unwatch:${params.str("sessionId")}"
                JsonNull
            }
            .handle("sessions.snapshot") { params ->
                when (params.str("sessionId")) {
                    "sess-subagent" -> buildJsonObject {
                        put(
                            "session",
                            buildJsonObject {
                                put("id", "sess-subagent")
                                put("parentId", "sess-parent")
                                put("agentId", "claude-code")
                                put("projectPath", "/work/repo")
                                put("status", "ready")
                            },
                        )
                    }
                    else -> buildJsonObject {
                        put(
                            "session",
                            buildJsonObject {
                                put("id", "sess-plain")
                                put("agentId", "claude-code")
                                put("projectPath", "/work/repo")
                                put("status", "ready")
                            },
                        )
                    }
                }
            }

        val host = HostModel(
            knownHost = testKnownHost(0x33),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val plainObserver = SwarmSessionObserver(host = host, sessionId = "sess-plain")
        val subagentObserver = SwarmSessionObserver(host = host, sessionId = "sess-subagent")
        try {
            plainObserver.start()
            subagentObserver.start()
            host.sessionWatches.flush()

            assertNull(plainObserver.activeWatchedCoordinatorId)
            assertNull(subagentObserver.activeWatchedCoordinatorId)
            assertEquals(emptyList<String>(), watchCalls)

            plainObserver.stop()
            subagentObserver.stop()
            host.sessionWatches.flush()
            assertEquals(emptyList<String>(), watchCalls)
        } finally {
            plainObserver.stop()
            subagentObserver.stop()
            host.stop()
        }
    }

    @Test
    fun `overlapping worker observers and coordinator SessionModel share ref-counted watch without premature unwatch`() =
        runBlocking {
            val watchEvents = mutableListOf<String>()
            val channel = FixtureChannel()
                .handle("sessions.list") { JsonArray(emptyList()) }
                .handle("projects.list") { JsonArray(emptyList()) }
                .handle("agents.list") { JsonArray(emptyList()) }
                .handle("agents.options") { JsonArray(emptyList()) }
                .handle("tasks.list") { JsonArray(emptyList()) }
                .handle("sessions.watch") { params ->
                    watchEvents += "watch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.unwatch") { params ->
                    watchEvents += "unwatch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.open") {
                    coordinatorSnapshotPayload(swarmJson(title = "From Session Open", workerState = "waiting"))
                }
                .handle("sessions.snapshot") {
                    coordinatorSnapshotPayload(swarmJson(title = "From Snapshot", workerState = "waiting"))
                }
                .handle("sessions.context") { buildJsonObject {} }
                .handle("workflows.suggestions") { buildJsonObject { put("suggestions", JsonArray(emptyList())) } }

            val host = HostModel(
                knownHost = testKnownHost(0x34),
                channel = channel,
                deviceCache = null,
                dispatcher = Dispatchers.Unconfined,
            )
            val coordModel = host.sessionModel("sess-coord")
            val observerA = SwarmSessionObserver(host = host, sessionId = "sess-coord")
            val observerB = SwarmSessionObserver(host = host, sessionId = "sess-worker")
            try {
                // Coordinator SessionScreen opens via watchAndOpen.
                coordModel.open()
                assertTrue(coordModel.state.value.isThreadLive)
                assertEquals(listOf("watch:sess-coord"), watchEvents)

                // Both standalone SwarmPanel (coord) and Worker observer attach: zero duplicate watches.
                observerA.start(
                    coordinatorSessionId = "sess-coord",
                    liveThreadSwarm = coordModel.state.value.thread?.swarm,
                )
                observerB.start(coordinatorSessionId = "sess-coord", liveThreadSwarm = null)
                host.sessionWatches.flush()
                assertEquals(listOf("watch:sess-coord"), watchEvents)

                // Navigating away from Coordinator SessionScreen closes SessionModel: isThreadLive flips
                // false, and sessions.unwatch must NOT be sent while Swarm observers remain active.
                coordModel.close()
                host.sessionWatches.flush()
                assertFalse(coordModel.state.value.isThreadLive)
                assertEquals(listOf("watch:sess-coord"), watchEvents)

                // observerA switches off liveThreadSwarm (mirroring rememberSwarmContext recomposition).
                observerA.updateContext(coordinatorSessionId = "sess-coord", liveThreadSwarm = null)

                // Live desktop session.patches still reaches both observers after SessionModel closed.
                channel.emitEvent(
                    "session.patches",
                    desktopSessionPatchesEvent(
                        sessionId = "sess-coord",
                        seq = 2,
                        swarm = swarmJson(title = "After SessionModel Close", workerState = "working"),
                    ),
                )
                assertEquals("After SessionModel Close", observerA.state.value.fetchedSnapshot?.title)
                assertEquals("After SessionModel Close", observerB.state.value.fetchedSnapshot?.title)

                // Closing first observer keeps the watch alive.
                observerA.stop()
                host.sessionWatches.flush()
                assertEquals(listOf("watch:sess-coord"), watchEvents)

                // Closing final observer sends sessions.unwatch once.
                observerB.stop()
                host.sessionWatches.flush()
                assertEquals(listOf("watch:sess-coord", "unwatch:sess-coord"), watchEvents)
            } finally {
                observerA.stop()
                observerB.stop()
                SwarmUiCoordinator.removeSnapshot(host.id, "sess-coord")
                host.stop()
            }
        }

    @Test
    fun `re-subscribes coordinator watch and reloads snapshot on fresh reconnect, resync, and offline recovery`() =
        runBlocking {
            val rpcOrder = mutableListOf<String>()
            var snapshotTitle = "Before Disconnect"
            var failSnapshots = false
            val channel = FixtureChannel()
                .handle("sessions.list") { JsonArray(emptyList()) }
                .handle("projects.list") { JsonArray(emptyList()) }
                .handle("agents.list") { JsonArray(emptyList()) }
                .handle("agents.options") { JsonArray(emptyList()) }
                .handle("tasks.list") { JsonArray(emptyList()) }
                .handle("sessions.watch") { params ->
                    rpcOrder += "watch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.unwatch") { params ->
                    rpcOrder += "unwatch:${params.str("sessionId")}"
                    JsonNull
                }
                .handle("sessions.snapshot") { params ->
                    val sid = params.str("sessionId") ?: ""
                    rpcOrder += "snapshot:$sid"
                    if (failSnapshots) throw HostRpcException("offline", "disconnected")
                    coordinatorSnapshotPayload(swarmJson(title = snapshotTitle))
                }

            val host = HostModel(
                knownHost = testKnownHost(0x35),
                channel = channel,
                deviceCache = null,
                dispatcher = Dispatchers.Unconfined,
            )
            val observer = SwarmSessionObserver(host = host, sessionId = "sess-worker")
            try {
                observer.start(coordinatorSessionId = "sess-coord", liveThreadSwarm = null)
                host.sessionWatches.flush()
                assertEquals("Before Disconnect", observer.state.value.fetchedSnapshot?.title)
                assertEquals(listOf("watch:sess-coord", "snapshot:sess-coord"), rpcOrder)

                // Fresh non-resume reconnect: re-sends sessions.watch BEFORE reloading snapshot.
                rpcOrder.clear()
                snapshotTitle = "After Fresh Reconnect"
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                host.sessionWatches.flush()
                assertEquals(listOf("watch:sess-coord", "snapshot:sess-coord"), rpcOrder)
                assertEquals("After Fresh Reconnect", observer.state.value.fetchedSnapshot?.title)

                // Host resync reloads snapshot without needing a duplicate watch.
                rpcOrder.clear()
                snapshotTitle = "After Resync"
                host.handleChannelMessage(ChannelMessage.Resync)
                host.sessionWatches.flush()
                assertEquals(listOf("snapshot:sess-coord"), rpcOrder)
                assertEquals("After Resync", observer.state.value.fetchedSnapshot?.title)

                // Resumed connection when already healthy does not redundantly re-watch or re-snapshot.
                rpcOrder.clear()
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                host.handleChannelMessage(ChannelMessage.Resumed)
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                host.sessionWatches.flush()
                assertEquals(emptyList<String>(), rpcOrder)

                // Opened while offline (initial snapshot fails) -> recovers cleanly when connection resumes.
                observer.stop()
                host.sessionWatches.flush()
                rpcOrder.clear()
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                failSnapshots = true
                val offlineObserver = SwarmSessionObserver(host = host, sessionId = "sess-worker")
                try {
                    offlineObserver.start(coordinatorSessionId = "sess-coord", liveThreadSwarm = null)
                    assertNull(offlineObserver.state.value.fetchedSnapshot)

                    failSnapshots = false
                    snapshotTitle = "Recovered On Resume"
                    host.handleChannelMessage(ChannelMessage.Resumed)
                    host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                    host.sessionWatches.flush()
                    assertEquals("Recovered On Resume", offlineObserver.state.value.fetchedSnapshot?.title)
                    assertTrue(rpcOrder.contains("watch:sess-coord"))
                } finally {
                    offlineObserver.stop()
                }
            } finally {
                observer.stop()
                SwarmUiCoordinator.removeSnapshot(host.id, "sess-coord")
                host.stop()
            }
        }
}
