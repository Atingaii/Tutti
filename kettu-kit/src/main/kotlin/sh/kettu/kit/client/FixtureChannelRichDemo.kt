package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Registers rich offline demo fixtures (Bots, Swarm, Artifacts, Routines, Files/Editor/Changes,
 * Remote Access, Model Providers, Managed SSH, Cloud Sync, and Themes) on [channel] when running
 * in interactive debug demo mode (`includeInboxSamples = true`).
 *
 * Never invoked when `includeInboxSamples = false` (unit tests and macrobenchmarks).
 */
internal fun registerRichDemoFixtures(
    channel: FixtureChannel,
    projectPath: String,
    sessionId: String,
    nowMs: Double,
) {
    // 1. Bots (drives Home collapsible Bots strip + Bots A·V profile + single-page Bot Settings)
    val botRelease = KettuJson.parseToJsonElement(
        """
        {
          "id": "bot-release-pilot",
          "name": "Release Pilot",
          "handle": "release",
          "description": "Coordinates mobile builds, release checklists, and CI triage across Kettu repos.",
          "avatar": { "kind": "preset", "preset": "fox", "palette": "fox" },
          "agentId": "claude-code",
          "model": "claude-sonnet-4-6",
          "effort": "medium",
          "paused": false,
          "mainSessionId": "$sessionId",
          "defaultChatId": "main",
          "status": "running",
          "activeCount": 1,
          "todayCount": 4,
          "memoryCount": 2,
          "roleMarkdown": "# Release Pilot\n\nCoordinate Kettu mobile release verification, test gates, and changelogs.",
          "chats": [
            { "id": "main", "title": "Main", "sessionId": "$sessionId", "updatedAt": ${nowMs - 180_000.0}, "unread": true },
            { "id": "chat-rc2", "title": "v0.1.22 Release", "sessionId": "sess-demo-perm", "updatedAt": ${nowMs - 3_600_000.0}, "unread": false }
          ],
          "createdAt": ${nowMs - 86_400_000.0 * 14},
          "updatedAt": ${nowMs - 180_000.0},
          "lastActivityAt": ${nowMs - 30_000.0},
          "unread": true
        }
        """.trimIndent(),
    )
    val botCi = KettuJson.parseToJsonElement(
        """
        {
          "id": "bot-ci-oncall",
          "name": "CI On-Call",
          "handle": "ci",
          "description": "Monitors workflow failures and prepares minimal root-cause patches.",
          "avatar": { "kind": "preset", "preset": "owl", "palette": "indigo" },
          "agentId": "codex",
          "model": "gpt-5.3-codex",
          "effort": "medium",
          "paused": false,
          "mainSessionId": "sess-demo-edit",
          "defaultChatId": "main",
          "status": "idle",
          "activeCount": 0,
          "todayCount": 2,
          "memoryCount": 1,
          "roleMarkdown": "# CI On-Call\n\nWatch CI pipelines and open minimal fixes when regressions occur.",
          "chats": [
            { "id": "main", "title": "Main", "sessionId": "sess-demo-edit", "updatedAt": ${nowMs - 7_200_000.0}, "unread": false }
          ],
          "createdAt": ${nowMs - 86_400_000.0 * 21},
          "updatedAt": ${nowMs - 7_200_000.0},
          "lastActivityAt": ${nowMs - 7_200_000.0},
          "unread": false
        }
        """.trimIndent(),
    )
    val botReqRunning = KettuJson.parseToJsonElement(
        """
        {
          "id": "breq-1",
          "botId": "bot-release-pilot",
          "title": "Verify Android API 36 build & release notes",
          "prompt": "Run unit tests and assemble the signed release notes for Kettu Android.",
          "targetHostName": "MacBook Pro",
          "targetPlatform": "darwin",
          "projectPath": "$projectPath",
          "projectName": "KettuApp",
          "agentId": "claude-code",
          "model": "claude-sonnet-4-6",
          "status": "running",
          "sessionId": "$sessionId",
          "createdAt": ${nowMs - 600_000.0},
          "updatedAt": ${nowMs - 30_000.0},
          "startedAt": ${nowMs - 540_000.0}
        }
        """.trimIndent(),
    )
    val botReqDone = KettuJson.parseToJsonElement(
        """
        {
          "id": "breq-2",
          "botId": "bot-release-pilot",
          "title": "Sync EN/ZH strings from iOS Localizable.xcstrings",
          "prompt": "Run l10n generator and audit missing Simplified Chinese translations.",
          "targetHostName": "MacBook Pro",
          "targetPlatform": "darwin",
          "projectPath": "$projectPath",
          "projectName": "KettuApp",
          "agentId": "claude-code",
          "model": "claude-sonnet-4-6",
          "status": "done",
          "summary": "All 10,384 zh-Hans entries synced with zero collisions.",
          "createdAt": ${nowMs - 7_200_000.0},
          "updatedAt": ${nowMs - 3_600_000.0},
          "startedAt": ${nowMs - 7_100_000.0},
          "endedAt": ${nowMs - 3_600_000.0},
          "workedMs": 148000.0
        }
        """.trimIndent(),
    )
    channel.respond(
        "bots.list",
        buildJsonObject {
            put("bots", JsonArray(listOf(botRelease, botCi)))
            put("requests", JsonArray(listOf(botReqRunning, botReqDone)))
            put("channels", JsonArray(emptyList()))
        },
    )
    channel.handle("bots.get") { params ->
        val bid = params.str("botId")
        if (bid == "bot-ci-oncall") botCi else botRelease
    }
    val demoBotPins = ConcurrentHashMap<String, Pair<Double, String?>>().apply {
        put("bot-release-pilot", (nowMs - 3_600_000.0) to "sidebar")
    }
    fun currentBotGroupsJson(): JsonObject = buildJsonObject {
        put("groups", JsonArray(emptyList()))
        put(
            "pins",
            buildJsonObject {
                for ((bid, pin) in demoBotPins) {
                    put(
                        bid,
                        buildJsonObject {
                            put("pinnedAt", pin.first)
                            pin.second?.let { put("pinScope", it) }
                        },
                    )
                }
            },
        )
    }
    channel.handle("bots.groups") { currentBotGroupsJson() }
    channel.handle("bots.pin") { params ->
        val bid = params.str("botId") ?: ""
        val pinned = params["pinned"]?.jsonPrimitive?.booleanOrNull == true
        val scope = params.str("scope")?.takeIf { it == "sidebar" }
        if (pinned) {
            demoBotPins[bid] = System.currentTimeMillis().toDouble() to scope
        } else {
            demoBotPins.remove(bid)
        }
        val state = currentBotGroupsJson()
        channel.tryEmitEvent("bot.groupsChanged", state)
        state
    }
    channel.respondOk("bots.show")
    channel.respondJson("bots.channelsList", "[]")
    channel.respondJson(
        "bots.targets",
        """
        [
          {
            "hostId": "demo-mac",
            "name": "MacBook Pro",
            "platform": "darwin",
            "online": true,
            "isHome": true,
            "projects": [
              { "path": "$projectPath", "name": "KettuApp" },
              { "path": "/Users/demo/Projects/kettu-relay", "name": "kettu-relay" }
            ]
          }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "bots.spaceList",
        """
        {
          "botId": "bot-release-pilot",
          "displayPath": "~/.kettu/bots/release",
          "totalBytes": 16690,
          "notes": [
            { "name": "release-checklist.md", "path": "notes/release-checklist.md", "kind": "file", "size": 2480, "updatedAt": ${nowMs - 1_200_000.0} }
          ],
          "inbox": [
            { "name": "qa-handoff.md", "path": "inbox/qa-handoff.md", "kind": "file", "size": 1920, "updatedAt": ${nowMs - 600_000.0} }
          ],
          "temp": [
            { "name": "api36-smoke-log.txt", "path": "temp/api36-smoke-log.txt", "kind": "file", "size": 12290, "updatedAt": ${nowMs - 300_000.0} }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson("bots.memoryProposals", "[]")
    channel.respondJson(
        "memory.list",
        """
        [
          { "id": "mem-1", "title": "Release signing gate", "description": "Required Gradle test and lint checks before release.", "body": "Never tag or push release builds without running :kettu-kit:test and :app:lintDebug.", "createdAt": ${nowMs - 86_400_000.0 * 3}, "updatedAt": ${nowMs - 86_400_000.0} },
          { "id": "mem-2", "title": "Android l10n rule", "description": "Always regenerate KettuStrings.kt via l10n script.", "body": "Re-run tools/l10n/generate.mjs rather than hand-editing KettuStrings.kt.", "createdAt": ${nowMs - 86_400_000.0 * 2}, "updatedAt": ${nowMs - 43_200_000.0} }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "memory.overview",
        """
        {
          "enabled": true,
          "global": [
            { "id": "mem-g1", "title": "Code comments in English", "description": "Keep comments and commit messages in English.", "body": "Keep code comments and Conventional Commits in English; user-facing UI strings stay bilingual.", "createdAt": ${nowMs - 86_400_000.0 * 5}, "updatedAt": ${nowMs - 86_400_000.0} }
          ],
          "projects": [
            { "path": "$projectPath", "name": "KettuApp", "count": 2 }
          ],
          "importable": 0,
          "providers": { "defaultBackend": "builtin" },
          "availableBackends": [],
          "layers": {
            "global": { "backendId": "builtin", "overridden": false, "state": "ready", "capabilities": { "semanticSearch": false, "write": true, "update": true, "delete": true, "sessionContext": true } },
            "project": { "backendId": "builtin", "overridden": false, "state": "ready", "capabilities": { "semanticSearch": false, "write": true, "update": true, "delete": true, "sessionContext": true } },
            "bot": { "backendId": "builtin", "overridden": false, "state": "ready", "capabilities": { "semanticSearch": false, "write": true, "update": true, "delete": true, "sessionContext": true } }
          }
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "memory.query",
        """
        {
          "items": [
            { "id": "mem-1", "title": "Release signing gate", "description": "Required Gradle test and lint checks before release.", "body": "Never tag or push release builds without running :kettu-kit:test and :app:lintDebug.", "createdAt": ${nowMs - 86_400_000.0 * 3}, "updatedAt": ${nowMs - 86_400_000.0} },
            { "id": "mem-2", "title": "Android l10n rule", "description": "Always regenerate KettuStrings.kt via l10n script.", "body": "Re-run tools/l10n/generate.mjs rather than hand-editing KettuStrings.kt.", "createdAt": ${nowMs - 86_400_000.0 * 2}, "updatedAt": ${nowMs - 43_200_000.0} }
          ],
          "hasMore": false,
          "total": 2,
          "mode": "keyword"
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "memory.get",
        """
        { "id": "mem-1", "title": "Release signing gate", "description": "Required Gradle test and lint checks before release.", "body": "Never tag or push release builds without running :kettu-kit:test and :app:lintDebug.", "createdAt": ${nowMs - 86_400_000.0 * 3}, "updatedAt": ${nowMs - 86_400_000.0} }
        """.trimIndent(),
    )
    channel.respondJson("memory.setProviders", """{ "defaultBackend": "builtin" }""")
    channel.respondJson(
        "memory.backendStatus",
        """{ "backendId": "builtin", "state": "ready", "healthy": true }""",
    )

    // 2. Artifacts (4 rich items across Diagram, Page, Document, Canvas; return empty for deleted trash query)
    val demoDiagramJson = buildDemoDiagramJson()
    val demoDiagramBytes = demoDiagramJson.toByteArray(Charsets.UTF_8)
    val demoDocMd = """
        # Noise_IKpsk1 Protocol Spec

        End-to-end encrypted transport between Kettu mobile clients and paired desktop hosts.

        - Forward-secret ephemeral handshake
        - Binary frame multiplexing over direct LAN or Kettu Relay
    """.trimIndent()
    val demoHtml = """
        <!doctype html><html><body style="font-family:system-ui;padding:24px;">
        <h2>Android Hi-Fi Visual Audit</h2><p>Interactive demo artifact.</p></body></html>
    """.trimIndent()
    val liveArtifactsJson = KettuJson.parseToJsonElement(
        """
        [
          {
            "id": "art-demo-4",
            "title": "Buying a book",
            "project": "$projectPath",
            "sessionId": "$sessionId",
            "version": 2,
            "pages": 3,
            "size": ${demoDiagramBytes.size},
            "type": "diagram",
            "updatedAt": ${nowMs - 60_000.0}
          },
          {
            "id": "art-demo-1",
            "title": "Android Hi-Fi Visual Audit Dashboard",
            "project": "$projectPath",
            "sessionId": "$sessionId",
            "version": 3,
            "pages": 1,
            "size": 18420,
            "updatedAt": ${nowMs - 180_000.0}
          },
          {
            "id": "art-demo-2",
            "title": "Noise_IKpsk1 Protocol Spec",
            "project": "$projectPath",
            "sessionId": "$sessionId",
            "version": 2,
            "pages": 1,
            "size": 9340,
            "type": "document",
            "projectFile": "docs/protocol.md",
            "updatedAt": ${nowMs - 3_600_000.0}
          },
          {
            "id": "art-demo-3",
            "title": "Tablet 3-Column Layout Explorations",
            "project": "$projectPath",
            "sessionId": "$sessionId",
            "version": 4,
            "pages": 3,
            "size": 42100,
            "canvas": true,
            "updatedAt": ${nowMs - 86_400_000.0}
          }
        ]
        """.trimIndent(),
    )
    channel.handle("artifacts.list") { params ->
        val wantDeleted = (params["deleted"] as? JsonPrimitive)?.content == "true"
        if (wantDeleted) JsonArray(emptyList()) else liveArtifactsJson
    }
    channel.handle("artifacts.read") { params ->
        val id = params.str("id").orEmpty()
        when (id) {
            "art-demo-4" -> buildJsonObject {
                put("title", "Buying a book")
                put("version", 2)
                put("html", "")
                put(
                    "type",
                    buildJsonObject {
                        put("name", "diagram")
                        put("format", 1)
                    },
                )
                put(
                    "files",
                    JsonArray(
                        listOf(
                            buildJsonObject {
                                put("path", "diagram.json")
                                put("size", demoDiagramBytes.size)
                                put("type", "application/json")
                            },
                        ),
                    ),
                )
            }
            "art-demo-2" -> buildJsonObject {
                put("title", "Noise_IKpsk1 Protocol Spec")
                put("version", 2)
                put("html", demoDocMd)
                put(
                    "type",
                    buildJsonObject {
                        put("name", "document")
                        put("format", 1)
                    },
                )
                put(
                    "files",
                    JsonArray(
                        listOf(
                            buildJsonObject {
                                put("path", "document.md")
                                put("size", demoDocMd.toByteArray(Charsets.UTF_8).size)
                                put("type", "text/markdown")
                            },
                        ),
                    ),
                )
            }
            else -> buildJsonObject {
                put("title", "Android Hi-Fi Visual Audit Dashboard")
                put("version", 3)
                put("html", demoHtml)
                put(
                    "files",
                    JsonArray(
                        listOf(
                            buildJsonObject {
                                put("path", "index.html")
                                put("size", demoHtml.toByteArray(Charsets.UTF_8).size)
                                put("type", "text/html")
                            },
                        ),
                    ),
                )
            }
        }
    }
    channel.handle("artifacts.file") { params ->
        val id = params.str("id").orEmpty()
        val path = params.str("path").orEmpty()
        val bytes = when {
            id == "art-demo-4" && path == "diagram.json" -> demoDiagramBytes
            id == "art-demo-2" && path == "document.md" -> demoDocMd.toByteArray(Charsets.UTF_8)
            else -> demoHtml.toByteArray(Charsets.UTF_8)
        }
        buildJsonObject {
            put("bytes", java.util.Base64.getEncoder().encodeToString(bytes))
        }
    }
    channel.handle("artifacts.versions") { params ->
        val id = params.str("id").orEmpty()
        val ver = if (id == "art-demo-4") 2 else 1
        KettuJson.parseToJsonElement(
            """[{"version":$ver,"createdAt":${nowMs - 60_000.0},"author":"$sessionId","size":${demoDiagramBytes.size}}]""",
        )
    }
    channel.respondOk("artifacts.watch")
    channel.respondOk("artifacts.unwatch")
    channel.respondJson("artifacts.trash", "[]")
    channel.respondJson("artifacts.comments", "[]")

    // 3. Routines (2 scheduled routines + run history matching Routine/Schedule/RoutineRun schema)
    channel.respondJson(
        "routines.list",
        """
        {
          "routines": [
            {
              "id": "rtn-nightly-ci",
              "name": "Nightly Android & KettuKit Verification",
              "prompt": "Run :kettu-kit:test and :app:lintDebug, summarize any new warnings.",
              "agentId": "claude-code",
              "projectPath": "$projectPath",
              "trigger": {
                "kind": "schedule",
                "schedule": { "kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": "09:00" }
              },
              "enabled": true,
              "state": "on",
              "createdAt": ${nowMs - 86_400_000.0 * 10},
              "updatedAt": ${nowMs - 3_600_000.0},
              "nextRunAt": ${nowMs + 43_200_000.0},
              "sessions": 12,
              "lastRun": {
                "id": "run-101",
                "routineId": "rtn-nightly-ci",
                "trigger": "schedule",
                "scheduledFor": ${nowMs - 3_600_000.0},
                "sessionId": "$sessionId",
                "status": "succeeded",
                "startedAt": ${nowMs - 3_600_000.0},
                "endedAt": ${nowMs - 3_558_000.0},
                "workingMs": 42000.0,
                "output": "All 412 protocol & unit tests passed; 0 lint errors.",
                "seen": true
              }
            },
            {
              "id": "rtn-weekly-deps",
              "name": "Weekly Dependency & Security Audit",
              "prompt": "Check Gradle dependencies for CVE advisories and prepare a short summary.",
              "agentId": "codex",
              "projectPath": "$projectPath",
              "trigger": {
                "kind": "schedule",
                "schedule": { "kind": "weekly", "days": [1], "time": "10:30" }
              },
              "enabled": false,
              "state": "off",
              "createdAt": ${nowMs - 86_400_000.0 * 20},
              "updatedAt": ${nowMs - 86_400_000.0 * 2},
              "sessions": 4
            }
          ],
          "active": []
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "routines.runs",
        """
        {
          "runs": [
            {
              "id": "run-101",
              "routineId": "rtn-nightly-ci",
              "trigger": "schedule",
              "scheduledFor": ${nowMs - 3_600_000.0},
              "sessionId": "$sessionId",
              "status": "succeeded",
              "startedAt": ${nowMs - 3_600_000.0},
              "endedAt": ${nowMs - 3_558_000.0},
              "workingMs": 42000.0,
              "output": "All 412 protocol & unit tests passed; 0 lint errors.",
              "seen": true
            }
          ],
          "hasMore": false
        }
        """.trimIndent(),
    )

    // 4. Files read/write & Git Changes + Diff (powers Files, FileViewer, FileEditorScreen, Changes)
    channel.handle("files.read") { params ->
        val rel = params.str("path") ?: "README.md"
        val body = when {
            rel.endsWith("App.kt") -> """
                package sh.kettu.demo

                /** Entry point for KettuApp demo project. */
                fun main() {
                    println("Kettu for Android — native Kotlin + Compose")
                }
            """.trimIndent()
            rel.endsWith("AppTest.kt") -> """
                package sh.kettu.demo

                import kotlin.test.Test
                import kotlin.test.assertTrue

                class AppTest {
                    @Test fun smoke() = assertTrue(true)
                }
            """.trimIndent()
            else -> """
                # KettuApp

                Native Android companion for Kettu.

                - Encrypted Noise_IKpsk1 direct LAN & official relay transport
                - Streaming sessions, 13-tile Workbench, Bots A·V, Usage & Plan Limits
            """.trimIndent()
        }
        buildJsonObject {
            put("kind", "text")
            put("path", rel)
            put("text", body)
            put("size", body.toByteArray().size)
            put("version", "demo-sha256-v1")
            put("editable", true)
        }
    }
    channel.respondJson(
        "git.changes",
        """
        [
          { "path": "src/main/kotlin/App.kt", "status": "modified", "staged": false, "insertions": 84, "deletions": 6 },
          { "path": "src/test/kotlin/AppTest.kt", "status": "modified", "staged": false, "insertions": 24, "deletions": 2 },
          { "path": "README.md", "status": "untracked", "staged": false, "insertions": 12, "deletions": 0 }
        ]
        """.trimIndent(),
    )
    channel.respondJson(
        "git.fileDiff",
        """
        {
          "path": "src/main/kotlin/App.kt",
          "diff": "@@ -1,5 +1,7 @@\n package sh.kettu.demo\n \n-fun main() {\n-    println(\"Hello\")\n+fun main() {\n+    // Native Compose hi-fi build\n+    println(\"Kettu for Android — native Kotlin + Compose\")\n }\n",
          "binary": false
        }
        """.trimIndent(),
    )
    channel.respondJson("git.branches", """[{ "name": "feat/native-kotlin", "current": true }, { "name": "main", "current": false }]""")
    channel.respondJson("git.tools", """{ "git": true, "gh": true }""")
    channel.respondJson("sessions.branches", """{ "current": "$sessionId", "branches": [] }""")
    channel.respondJson("plugins.list", "[]")
    channel.respondJson("plugins.refs", "[]")
    channel.respondJson("commands.list", "[]")
    channel.respondJson("browser.tabs", "[]")
    channel.respondJson("terminals.list", "[]")
    channel.respondJson("devices.list", "[]")

    // 5. Remote Access, Model Providers, Managed SSH, Cloud Sync, Settings, Themes
    channel.respondJson(
        "remote.status",
        """
        {
          "state": "on",
          "hostName": "MacBook Pro",
          "systemName": "macOS 15.3",
          "devices": [
            { "id": "dev-pixel8", "name": "Pixel 8", "kind": "android", "platform": "Android 16", "model": "Pixel 8", "addedAt": ${nowMs - 86_400_000.0 * 3}, "lastConnectedAt": $nowMs },
            { "id": "dev-ipad", "name": "iPad Pro", "kind": "ios", "platform": "iPadOS 18", "model": "iPad Pro 13", "addedAt": ${nowMs - 86_400_000.0 * 12}, "lastConnectedAt": ${nowMs - 7_200_000.0} }
          ],
          "online": ["dev-pixel8"],
          "service": true,
          "direct": { "state": "listening", "port": 42420, "addresses": [{ "host": "192.168.1.42", "port": 42420 }] },
          "relay": {
            "state": "on",
            "relays": [
              {
                "id": "sg",
                "url": "wss://sg.relay.kettu.sh",
                "name": "Singapore",
                "names": { "zh-Hans": "新加坡", "en": "Singapore" },
                "rtt": 28,
                "connection": { "state": "connected" }
              }
            ],
            "available": [
              { "id": "sg", "url": "wss://sg.relay.kettu.sh", "name": "Singapore", "names": { "zh-Hans": "新加坡", "en": "Singapore" }, "rtt": 28 },
              { "id": "us", "url": "wss://us.relay.kettu.sh", "name": "US West", "names": { "zh-Hans": "美国西部", "en": "US West" }, "rtt": 146 }
            ]
          }
        }
        """.trimIndent(),
    )
    val providers = KettuJson.parseToJsonElement(
        """
        [
          {
            "id": "prov-openrouter",
            "name": "OpenRouter",
            "icon": "openrouter",
            "kind": "preset",
            "presetId": "openrouter",
            "followPresetUpdates": true,
            "isLocal": false,
            "key": { "set": true, "last4": "9a2f" },
            "currency": "USD",
            "balance": { "total": 42.80, "currency": "USD", "fetchedAt": ${nowMs - 600_000.0} },
            "status": { "state": "ok", "checkedAt": ${nowMs - 300_000.0}, "latencyMs": 148 },
            "endpoints": { "chat": "https://openrouter.ai/api/v1" },
            "models": [
              { "id": "anthropic/claude-sonnet-4.6", "name": "Claude Sonnet 4.6", "enabled": true, "contextWindow": 200000, "recommended": true },
              { "id": "openai/gpt-5.3-codex", "name": "GPT-5.3 Codex", "enabled": true, "contextWindow": 256000 },
              { "id": "google/gemini-2.5-pro", "name": "Gemini 2.5 Pro", "enabled": true, "contextWindow": 1000000 }
            ]
          },
          {
            "id": "prov-ollama",
            "name": "Local Ollama",
            "icon": "ollama",
            "kind": "preset",
            "presetId": "ollama",
            "isLocal": true,
            "key": { "set": false },
            "status": { "state": "ok", "checkedAt": ${nowMs - 120_000.0}, "latencyMs": 12 },
            "endpoints": { "chat": "http://127.0.0.1:11434/v1" },
            "models": [
              { "id": "qwen2.5-coder:32b", "name": "Qwen 2.5 Coder 32B", "enabled": true, "contextWindow": 65536 }
            ]
          }
        ]
        """.trimIndent(),
    ).jsonArray
    channel.respondJson(
        "providers.presets",
        """
        {
          "sequence": 1, "updatedAt": "2026-12-01", "pricesAsOf": "2026-12-01", "source": "bundled",
          "presets": [
            {
              "id": "deepseek", "name": "DeepSeek", "icon": "deepseek", "category": "official", "authKind": "bearer",
              "endpoints": { "anthropic": "https://api.deepseek.com/anthropic", "chat": "https://api.deepseek.com/v1" },
              "models": [
                { "id": "deepseek-r2", "name": "DeepSeek R2", "contextWindow": 128000, "price": null, "recommended": true }
              ]
            }
          ]
        }
        """.trimIndent(),
    )
    registerProviders(channel, providers)
    channel.respondJson("providers.discover", "[]")
    channel.respondJson(
        "sshVault.get",
        """
        {
          "enabled": true,
          "servers": [
            {
              "id": "ssh-prod-1",
              "alias": "prod-relay-sg",
              "host": "100.64.0.12",
              "port": 22,
              "username": "deploy",
              "groups": ["relay", "prod"],
              "tier": "production",
              "note": "Primary Singapore Kettu relay node",
              "credentialId": "cred-ed25519",
              "hostKey": { "algorithm": "ssh-ed25519", "fingerprint": "SHA256:kE7tuDemoHostKeyFingerprint42", "verifiedAt": ${nowMs - 86_400_000.0 * 5} },
              "updatedAt": ${nowMs - 3_600_000.0}
            },
            {
              "id": "ssh-build-1",
              "alias": "linux-builder",
              "host": "192.168.1.88",
              "port": 22,
              "username": "builder",
              "groups": ["ci"],
              "tier": "standard",
              "note": "ARM64 release runner",
              "credentialId": "cred-ed25519",
              "hostKey": { "algorithm": "ssh-ed25519", "fingerprint": "SHA256:kE7tuLinuxBuilderKey88", "verifiedAt": ${nowMs - 86_400_000.0 * 2} },
              "updatedAt": ${nowMs - 7_200_000.0}
            }
          ],
          "credentials": [
            {
              "id": "cred-ed25519",
              "name": "Kettu Deploy Key",
              "authType": "managed_key",
              "keyAlgorithm": "ed25519",
              "keyFingerprint": "SHA256:kE7tuDeployKey99"
            }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson("ssh.listForwards", "[]")
    channel.respondJson("sshVault.queryAudit", "[]")
    channel.respondJson(
        "sync.status",
        """
        {
          "enabled": true,
          "status": "synced",
          "plan": "pro",
          "cloudOff": false,
          "keyInitialized": true,
          "keyFingerprint": "kettu-e2ee-8f4a-19c2",
          "lastSyncAt": ${nowMs - 120_000.0},
          "vaultGeneration": 14,
          "objectCount": 38,
          "syncedDomainCount": 6,
          "usedBytes": 148200,
          "quotaBytes": 104857600,
          "coreDomains": {
            "settings": true,
            "projects": true,
            "memory": true,
            "bots": true
          },
          "optionalDomains": {
            "routines": true,
            "ssh": true
          },
          "backendId": "kettu-cloud",
          "availableBackends": [
            { "id": "kettu-cloud", "label": "Kettu Cloud", "available": true }
          ],
          "relayPushEnabled": true,
          "autoTrustPairedKeyHandoff": true,
          "requireExecutableGate": false,
          "onlinePeers": [
            { "hostId": "demo-linux", "name": "Ubuntu Workstation", "platform": "linux" }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "settings.get",
        """
        {
          "general": { "sessionTitles": true, "promptSuggestions": true, "defaultAgent": "claude-code" },
          "terminal": { "shellPath": "/bin/zsh" },
          "git": { "backgroundFetch": true, "worktreeRoot": "/Users/demo/Worktrees" },
          "remote": {
            "enabled": true,
            "name": "MacBook Pro",
            "direct": { "enabled": true, "web": false, "port": 42420, "addresses": [{ "host": "192.168.1.42", "port": 42420 }] },
            "terminal": true,
            "relay": true,
            "discoverable": true
          },
          "cloud": { "enabled": true }
        }
        """.trimIndent(),
    )
    channel.respondJson("updates.status", """{ "current": "0.1.22", "state": { "kind": "idle" } }""")
    channel.respondJson("diagnostics.status", """{ "recording": false, "debugLogs": false }""")
    channel.respondJson(
        "themes.get",
        """
        {
          "installed": [
            {
              "id": "nord",
              "theme": {
                "name": "Nord",
                "author": "Arctic Ice Studio",
                "version": "1.0.0",
                "light": {
                  "colors": {
                    "bg-app": "#ECEFF4",
                    "bg-surface": "#FFFFFF",
                    "bg-subtle": "#E5E9F0",
                    "text-primary": "#2E3440",
                    "border-default": "#D8DEE9",
                    "control-on": "#5E81AC",
                    "attention": "#BF616A"
                  }
                },
                "dark": {
                  "colors": {
                    "bg-app": "#2E3440",
                    "bg-surface": "#3B4252",
                    "bg-subtle": "#434C5E",
                    "text-primary": "#ECEFF4",
                    "border-default": "#4C566A",
                    "control-on": "#88C0D0",
                    "attention": "#D08770"
                  }
                }
              },
              "catalog": "nord"
            },
            {
              "id": "rose-pine",
              "theme": {
                "name": "Rosé Pine",
                "author": "mvllow",
                "version": "1.0.0",
                "light": {
                  "colors": {
                    "bg-app": "#FAF4ED",
                    "bg-surface": "#FFFAF3",
                    "bg-subtle": "#F2E9E1",
                    "text-primary": "#575279",
                    "border-default": "#DFDAD9",
                    "control-on": "#286983",
                    "attention": "#D7827E"
                  }
                },
                "dark": {
                  "colors": {
                    "bg-app": "#191724",
                    "bg-surface": "#1F1D2E",
                    "bg-subtle": "#26233A",
                    "text-primary": "#E0DEF4",
                    "border-default": "#403D52",
                    "control-on": "#9CCFD8",
                    "attention": "#EBBCBA"
                  }
                }
              },
              "catalog": "rose-pine"
            }
          ]
        }
        """.trimIndent(),
    )
    channel.respondJson(
        "themes.catalog",
        """
        {
          "status": "ok",
          "themes": [
            {
              "id": "nord",
              "name": "Nord",
              "author": "Arctic Ice Studio",
              "version": "1.0.0",
              "license": "MIT",
              "action": "installed",
              "preview": {
                "light": { "bg-app": "#ECEFF4", "bg-surface": "#FFFFFF", "bg-subtle": "#E5E9F0", "text-primary": "#2E3440", "attention": "#5E81AC" },
                "dark": { "bg-app": "#2E3440", "bg-surface": "#3B4252", "bg-subtle": "#434C5E", "text-primary": "#ECEFF4", "attention": "#88C0D0" }
              }
            },
            {
              "id": "rose-pine",
              "name": "Rosé Pine",
              "author": "mvllow",
              "version": "1.0.0",
              "license": "MIT",
              "action": "installed",
              "preview": {
                "light": { "bg-app": "#FAF4ED", "bg-surface": "#FFFAF3", "bg-subtle": "#F2E9E1", "text-primary": "#575279", "attention": "#D7827E" },
                "dark": { "bg-app": "#191724", "bg-surface": "#1F1D2E", "bg-subtle": "#26233A", "text-primary": "#E0DEF4", "attention": "#EBBCBA" }
              }
            },
            {
              "id": "catppuccin",
              "name": "Catppuccin",
              "author": "Catppuccin",
              "version": "1.2.0",
              "license": "MIT",
              "action": "install",
              "preview": {
                "light": { "bg-app": "#EFF1F5", "bg-surface": "#FFFFFF", "bg-subtle": "#E6E9EF", "text-primary": "#4C4F69", "attention": "#1E66F5" },
                "dark": { "bg-app": "#1E1E2E", "bg-surface": "#24273A", "bg-subtle": "#313244", "text-primary": "#CDD6F4", "attention": "#89B4FA" }
              }
            },
            {
              "id": "tokyo-night",
              "name": "Tokyo Night",
              "author": "enkia",
              "version": "1.1.0",
              "license": "MIT",
              "action": "install",
              "preview": {
                "light": { "bg-app": "#E1E2E7", "bg-surface": "#F5F6FA", "bg-subtle": "#D5D6DB", "text-primary": "#3760BF", "attention": "#2E7DE9" },
                "dark": { "bg-app": "#1A1B26", "bg-surface": "#24283B", "bg-subtle": "#2F3549", "text-primary": "#C0CAF5", "attention": "#7AA2F7" }
              }
            }
          ]
        }
        """.trimIndent(),
    )
}

/** Builds a rich active Swarm JSON object mounted onto the main demo session when `includeInboxSamples = true`. */
internal fun demoSwarmJson(sessionId: String, nowMs: Double): JsonObject = KettuJson.parseToJsonElement(
    """
    {
      "swarmId": "swarm-demo-1",
      "id": "swarm-demo-1",
      "title": "Refactor ACP stream parser",
      "status": "active",
      "source": "disk",
      "coordinatorSessionId": "$sessionId",
      "channels": ["general"],
      "members": [
        {
          "name": "coordinator",
          "role": "coordinator",
          "state": "waiting",
          "model": "Gemini 4 Neon",
          "agentId": "antigravity",
          "conversationId": "conv-coordinator",
          "sessionId": "$sessionId",
          "workspaceMode": "inherit",
          "channels": ["general"]
        },
        {
          "name": "parser",
          "role": "worker",
          "state": "working",
          "model": "Gemini 4 Neon",
          "agentId": "antigravity",
          "conversationId": "conv-parser",
          "sessionId": "sess-swarm-parser",
          "workspaceMode": "share",
          "summary": "Tidying chunk types",
          "channels": ["general"]
        },
        {
          "name": "api",
          "role": "worker",
          "state": "waiting",
          "model": "Gemini 4 Carbon",
          "agentId": "antigravity",
          "conversationId": "conv-api",
          "sessionId": "sess-swarm-api",
          "workspaceMode": "share",
          "channels": ["general"]
        },
        {
          "name": "verifier",
          "role": "verifier",
          "state": "working",
          "model": "Claude Opus 5.5",
          "agentId": "claude-code",
          "conversationId": "conv-verifier",
          "sessionId": "sess-swarm-verifier",
          "workspaceMode": "inherit",
          "summary": "Running integration tests",
          "channels": ["general"]
        },
        {
          "name": "monitor",
          "role": "monitor",
          "state": "waiting",
          "model": "Gemini 4 Hydrogen",
          "agentId": "antigravity",
          "conversationId": "conv-monitor",
          "sessionId": "sess-swarm-monitor",
          "workspaceMode": "inherit",
          "channels": ["general"]
        }
      ],
      "posts": [
        {
          "seq": 1,
          "agent": "coordinator",
          "text": "@parser Split stream chunk parsing out of mapToolCall.",
          "at": ${nowMs - 22 * 60_000.0},
          "channel": "general",
          "kind": "brief",
          "mentions": ["parser"],
          "refs": []
        },
        {
          "seq": 2,
          "agent": "coordinator",
          "text": "@api Own session/fork in connection.ts.",
          "at": ${nowMs - 21 * 60_000.0},
          "channel": "general",
          "kind": "brief",
          "mentions": ["api"],
          "refs": []
        },
        {
          "seq": 3,
          "agent": "parser",
          "text": "[done] **Chunk parsing** now lives in `parseChunk()`\nSplit out stream parser\n18 unit tests pass @verifier",
          "at": ${nowMs - 17 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["verifier"],
          "refs": []
        },
        {
          "seq": 4,
          "agent": "api",
          "text": "[done] session/fork is in connection.ts\nFork replay tests green @coordinator",
          "at": ${nowMs - 16 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["coordinator"],
          "refs": []
        },
        {
          "seq": 5,
          "agent": "verifier",
          "text": "An empty chunk with a toolCallId returns early in #3\n- Checked against the ACP contract\n- One edge case for parser",
          "at": ${nowMs - 13 * 60_000.0},
          "channel": "general",
          "kind": "normal",
          "mentions": [],
          "refs": [3]
        },
        {
          "seq": 6,
          "agent": "parser",
          "text": "@verifier Fixed. Empty chunks now fall through, and I added a test.",
          "at": ${nowMs - 10 * 60_000.0},
          "channel": "general",
          "kind": "normal",
          "mentions": ["verifier"],
          "refs": []
        },
        {
          "seq": 7,
          "agent": "monitor",
          "text": "@verifier Still with us? No post from you for 3 minutes.",
          "at": ${nowMs - 8 * 60_000.0},
          "channel": "general",
          "kind": "normal",
          "mentions": ["verifier"],
          "refs": []
        },
        {
          "seq": 8,
          "agent": "verifier",
          "text": "@coordinator @parser Unit tests pass, 31 of 31. The integration suite is next.",
          "at": ${nowMs - 7 * 60_000.0},
          "channel": "general",
          "kind": "normal",
          "mentions": ["coordinator", "parser"],
          "refs": []
        },
        {
          "seq": 9,
          "agent": "verifier",
          "text": "@you Can I run the integration suite? It opens a local port on 4319.",
          "at": ${nowMs - 6.5 * 60_000.0},
          "channel": "general",
          "kind": "normal",
          "mentions": ["you"],
          "refs": []
        }
      ],
      "createdAt": ${nowMs - 23 * 60_000.0},
      "updatedAt": ${nowMs - 60_000.0}
    }
    """.trimIndent(),
) as JsonObject

/** Builds a completed Swarm JSON object showcasing the all-done state when `includeInboxSamples = true`. */
internal fun demoDoneSwarmJson(sessionId: String, nowMs: Double): JsonObject = KettuJson.parseToJsonElement(
    """
    {
      "swarmId": "swarm-demo-done",
      "id": "swarm-demo-done",
      "title": "Migrate relay protocol",
      "status": "done",
      "source": "disk",
      "coordinatorSessionId": "$sessionId",
      "channels": ["general"],
      "members": [
        {
          "name": "coordinator",
          "role": "coordinator",
          "state": "waiting",
          "model": "Gemini 4 Neon",
          "conversationId": "conv-done-coord",
          "sessionId": "$sessionId",
          "workspaceMode": "inherit",
          "channels": ["general"]
        },
        {
          "name": "parser",
          "role": "worker",
          "state": "waiting",
          "model": "Gemini 4 Neon",
          "conversationId": "conv-done-parser",
          "workspaceMode": "share",
          "channels": ["general"]
        },
        {
          "name": "api",
          "role": "worker",
          "state": "waiting",
          "model": "Gemini 4 Carbon",
          "conversationId": "conv-done-api",
          "workspaceMode": "share",
          "channels": ["general"]
        },
        {
          "name": "verifier",
          "role": "verifier",
          "state": "waiting",
          "model": "Claude Opus 5.5",
          "conversationId": "conv-done-verifier",
          "workspaceMode": "inherit",
          "channels": ["general"]
        }
      ],
      "posts": [
        {
          "seq": 1,
          "agent": "coordinator",
          "text": "@parser @api Migrate frame encoder and handshake reconnect path.",
          "at": ${nowMs - 38 * 60_000.0},
          "channel": "general",
          "kind": "brief",
          "mentions": ["parser", "api"],
          "refs": []
        },
        {
          "seq": 2,
          "agent": "parser",
          "text": "[done] Chunk types tidied, no behavior change. Please recheck when you can. @verifier",
          "at": ${nowMs - 24 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["verifier"],
          "refs": []
        },
        {
          "seq": 3,
          "agent": "api",
          "text": "[done] Handshake reconnect path verified @coordinator",
          "at": ${nowMs - 20 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["coordinator"],
          "refs": []
        },
        {
          "seq": 4,
          "agent": "verifier",
          "text": "@coordinator Integration suite passes, 12 of 12. Port 4319 is closed again.",
          "at": ${nowMs - 14 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["coordinator"],
          "refs": []
        },
        {
          "seq": 5,
          "agent": "verifier",
          "text": "Rechecked the types in #2. All green, signing off.",
          "at": ${nowMs - 10 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": [],
          "refs": [2]
        },
        {
          "seq": 6,
          "agent": "coordinator",
          "text": "@you [done] Merged swarm/parser and swarm/api. 31 unit and 12 integration tests pass.",
          "at": ${nowMs - 6 * 60_000.0},
          "channel": "general",
          "kind": "done",
          "mentions": ["you"],
          "refs": []
        }
      ],
      "createdAt": ${nowMs - 40 * 60_000.0},
      "updatedAt": ${nowMs - 6 * 60_000.0}
    }
    """.trimIndent(),
) as JsonObject

/** Turn-end entry showcasing left-aligned Copy/Fork footer before Worked for duration. */
internal fun demoTurnEndEntryJson(): JsonObject = KettuJson.parseToJsonElement(
    """
    {
      "id": "e-turn-end-1",
      "kind": "turn_end",
      "stopReason": "end_turn",
      "durationMs": 12400.0,
      "used": 42800
    }
    """.trimIndent(),
) as JsonObject

/** Visual Decision card entry appended to the main demo session when `includeInboxSamples = true`. */
internal fun demoDecisionEntryJson(nowMs: Double): JsonObject = KettuJson.parseToJsonElement(
    """
    {
      "id": "dec-demo-1",
      "kind": "decision",
      "at": ${nowMs - 30_000.0},
      "title": "Choose Android bottom dock visual weight",
      "prompt": "Compare subtle frosted translucency against higher-contrast raised surface for bright daylight.",
      "compare": "swipe",
      "status": "waiting",
      "options": [
        {
          "id": "opt-a",
          "label": "Frosted Liquid Glass",
          "summary": "Matches iOS 26 navigation bar with subtle top rim sheen and live blur.",
          "then": "Apply across Home, Usage, Artifacts, and Routines.",
          "recommended": true
        },
        {
          "id": "opt-b",
          "label": "Solid High-Contrast Dock",
          "summary": "Opaque raised pill with stronger border separation for low-end displays.",
          "then": "Disable live blur behind the bottom navigation dock."
        }
      ]
    }
    """.trimIndent(),
) as JsonObject

/** Creates a lightweight Linux demo host channel so Home displays multi-computer groups & OS badges. */
internal fun createDemoLinuxChannel(nowMs: Double): FixtureChannel {
    val channel = FixtureChannel()
    val projectPath = "/home/demo/kettu-relay"
    val sessionId = "sess-linux-1"
    channel.respondJson(
        "host.info",
        """
        {
          "name": "Ubuntu Workstation",
          "version": "0.1.22",
          "system": "Ubuntu 24.04 (x86_64)",
          "sharing": true,
          "updates": true
        }
        """.trimIndent(),
    )
    channel.respondOk("remote.pendingDiscovery")
    channel.respondJson(
        "agents.list",
        """
        [
          {
            "id": "codex",
            "name": "Codex",
            "state": "ready",
            "version": "0.9.4",
            "capabilities": { "rewind": true },
            "account": { "kind": "account", "label": "ChatGPT Pro", "email": "demo@kettu.sh" },
            "limits": []
          }
        ]
        """.trimIndent(),
    )
    channel.respondJson("agents.options", "[]")
    val projectPinLock = Any()
    var linuxProjectPinnedAt: Double? = null
    val linuxSessionPins = LinkedHashMap<String, Pair<Double?, String?>>().apply {
        put(sessionId, (nowMs - 1_500_000.0) to null)
    }
    fun linuxProjectsJson(): JsonArray = synchronized(projectPinLock) {
        JsonArray(
            listOf(
                buildJsonObject {
                    put("path", projectPath)
                    put("name", "kettu-relay")
                    put("missing", false)
                    put("lastOpenedAt", nowMs - 600_000.0)
                    linuxProjectPinnedAt?.let { put("pinnedAt", it) }
                },
            ),
        )
    }
    fun linuxSessionsJson(): JsonArray = synchronized(projectPinLock) {
        fun buildSession(
            id: String,
            title: String,
            branch: String,
            createdAt: Double,
            updatedAt: Double,
        ): JsonObject = buildJsonObject {
            put("id", id)
            put("agentId", "codex")
            put("projectPath", projectPath)
            put("scratch", false)
            put("title", title)
            put("status", "ready")
            put("attention", "none")
            put("permissionCount", 0)
            put("createdAt", createdAt)
            put("updatedAt", updatedAt)
            put("origin", "user")
            put("branch", branch)
            put("model", "gpt-5.3-codex")
            put("lastTurn", buildJsonObject {
                put("reason", "end_turn")
                put("endedAt", updatedAt)
            })
            linuxSessionPins[id]?.let { (pinnedAt, scope) ->
                if (pinnedAt != null) {
                    put("pinnedAt", pinnedAt)
                    scope?.let { put("pinScope", it) }
                }
            }
        }
        JsonArray(
            listOf(
                buildSession(
                    id = sessionId,
                    title = "Benchmark QUIC relay throughput",
                    branch = "perf/quic-zero-copy",
                    createdAt = nowMs - 7_200_000.0,
                    updatedAt = nowMs - 900_000.0,
                ),
                buildSession(
                    id = "sess-linux-2",
                    title = "Audit TLS cipher suites",
                    branch = "security/tls-13",
                    createdAt = nowMs - 14_400_000.0,
                    updatedAt = nowMs - 2_400_000.0,
                ),
            ),
        )
    }
    channel.handle("projects.list") { linuxProjectsJson() }
    // Older host fixture: omits `sidebarPins` so clients disable Pin globally with "Update Ubuntu Workstation first".
    channel.respondJson("projects.noProject", "{}")
    channel.handle("projects.pin") { params ->
        if (params.containsKey("scope")) {
            throw HostRpcException("invalid_params", "Older host does not accept project pin scope")
        }
        val pinned = params["pinned"]?.jsonPrimitive?.booleanOrNull == true
        synchronized(projectPinLock) {
            linuxProjectPinnedAt = if (pinned) System.currentTimeMillis().toDouble() else null
        }
        channel.tryEmitEvent("projects.changed", buildJsonObject { put("projects", linuxProjectsJson()) })
        JsonNull
    }
    channel.handle("sessions.list") { linuxSessionsJson() }
    channel.handle("sessions.pin") { params ->
        val sid = params.str("sessionId") ?: ""
        val pinned = params["pinned"]?.jsonPrimitive?.booleanOrNull == true
        val scope = params.str("scope")
        if (scope == "sidebar") {
            throw HostRpcException("invalid_params", "Older host does not support sidebar pin scope")
        }
        var updated: JsonObject? = null
        synchronized(projectPinLock) {
            linuxSessionPins[sid] = if (pinned) {
                System.currentTimeMillis().toDouble() to scope
            } else {
                null to null
            }
            updated = linuxSessionsJson().firstOrNull { (it as? JsonObject)?.str("id") == sid } as? JsonObject
        }
        updated?.let { summaryObj ->
            channel.tryEmitEvent("session.summary", buildJsonObject { put("summary", summaryObj) })
        }
        JsonNull
    }
    val snap = KettuJson.parseToJsonElement(
        """
        {
          "session": {
            "id": "$sessionId",
            "agentId": "codex",
            "projectPath": "$projectPath",
            "status": "ready",
            "title": "Benchmark QUIC relay throughput",
            "config": [],
            "commands": [],
            "usage": { "used": 18400, "size": 256000 },
            "createdAt": ${nowMs - 7_200_000.0},
            "updatedAt": ${nowMs - 900_000.0},
            "origin": "user"
          },
          "entries": [
            { "id": "le-1", "kind": "user", "content": [{ "kind": "text", "text": "Run the QUIC zero-copy benchmark on Ubuntu." }], "at": ${nowMs - 960_000.0} },
            { "id": "le-2", "kind": "agent", "markdown": "Completed benchmark: sustained 1.84 Gbps across 64 concurrent Noise_IKpsk1 streams.", "streaming": false, "at": ${nowMs - 900_000.0} },
            { "id": "le-3", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 8200.0, "used": 18400 }
          ],
          "seq": 3
        }
        """.trimIndent(),
    )
    channel.respond("sessions.open", snap)
    channel.respond("sessions.snapshot", snap)
    channel.respondOk("sessions.watch")
    channel.respondOk("sessions.unwatch")
    channel.respondOk("sessions.show")
    channel.respondOk("sessions.attachEarly")
    channel.respondJson("bots.list", """{ "bots": [], "requests": [], "channels": [] }""")
    channel.respondJson("artifacts.list", "[]")
    channel.respondJson("routines.list", """{ "routines": [], "active": [] }""")
    channel.respondJson("tasks.list", "[]")
    channel.respondJson("sessions.requests", """{ "entries": [] }""")
    channel.respondJson("sessions.outputs", """{ "artifacts": [], "references": [] }""")
    channel.respondJson("sessions.context", "null")
    channel.respondJson("usage.status", """{ "running": false, "agents": [] }""")
    channel.respondJson("usage.total", """{ "total": 0, "byAgent": {}, "requests": 0, "turns": 0, "cost": 0.0, "unpricedTokens": 0, "cacheSaved": 0.0 }""")
    channel.respondJson("usage.summary", """{ "days": [], "clock": [], "models": [], "projects": [], "sources": {}, "agents": [] }""")
    channel.respondJson("themes.get", """{ "installed": [] }""")
    channel.respondJson("git.status", """{ "projectPath": "$projectPath", "head": { "branch": "perf/quic-zero-copy", "oid": "1234567890abcdef", "detached": false }, "changes": { "staged": 0, "unstaged": 0, "untracked": 0, "conflicted": 0, "insertions": 0, "deletions": 0 }, "updatedAt": $nowMs, "stale": false }""")
    channel.respondOk("git.unwatch")
    channel.respondJson("files.list", """{ "paths": ["Cargo.toml", "src/main.rs"], "truncated": false }""")
    channel.respondJson("host.load.watch", """{ "load": { "at": $nowMs, "cpu": { "percent": 11.2, "cores": 16.0 }, "memory": { "used": 8589934592.0, "total": 34359738368.0, "state": "plenty" } } }""")
    channel.respondOk("host.load.unwatch")
    channel.respondJson(
        "settings.get",
        """
        {
          "general": { "sessionTitles": false, "promptSuggestions": false, "defaultAgent": "codex" },
          "terminal": { "shellPath": "/bin/bash" },
          "git": { "backgroundFetch": false, "worktreeRoot": "/home/demo/worktrees" },
          "remote": {
            "enabled": true,
            "name": "Ubuntu Workstation",
            "direct": { "enabled": true, "web": false, "port": 42420, "addresses": [{ "host": "192.168.1.88", "port": 42420 }] },
            "terminal": true,
            "relay": true,
            "discoverable": true
          },
          "cloud": { "enabled": true }
        }
        """.trimIndent(),
    )
    channel.respondJson("git.tools", """{ "git": true, "gh": false }""")
    channel.respondJson("diagnostics.status", """{ "recording": false, "debugLogs": false }""")
    return channel
}

/** The model providers and the agents that use each, kept for as long as the demo runs. */
private fun registerProviders(channel: FixtureChannel, first: JsonArray) {
    val providers = CopyOnWriteArrayList(first)
    channel.handle("providers.list") { JsonArray(providers.toList()) }
    channel.handle("providers.get") { params ->
        providers.firstOrNull { it.jsonObject.str("id") == params.str("providerId") }
    }
    channel.handle("providers.create") { params ->
        val made = JsonObject(
            params - "apiKey" +
                mapOf("id" to JsonPrimitive("prov-${providers.size + 1}"), "kind" to JsonPrimitive("preset")),
        )
        made.also { providers.add(it) }
    }

    val kept = ConcurrentHashMap<String, JsonArray>()
    kept["claude-code"] = KettuJson.parseToJsonElement(
        """[{ "providerId": "prov-openrouter", "mainModel": "anthropic/claude-sonnet-4.6", "convert": true }]""",
    ).jsonArray
    fun config(agentId: String): JsonObject = buildJsonObject {
        put("bindings", kept[agentId] ?: JsonArray(emptyList()))
    }
    channel.handle("agentProviders.listAll") { JsonObject(kept.keys.associateWith { config(it) }) }
    channel.handle("agentProviders.setSelected") { params ->
        val agentId = params.str("agentId").orEmpty()
        kept[agentId] = params.getValue("selections").jsonArray
        config(agentId)
    }
    channel.handle("agentProviders.disconnect") { params ->
        val agentId = params.str("agentId").orEmpty()
        kept[agentId] = JsonArray(
            kept[agentId].orEmpty().filter { it.jsonObject.str("providerId") != params.str("providerId") },
        )
        config(agentId)
    }
}

/** Builds a 3-page offline demo `diagram.json` covering swimlanes, multi-shape architecture, and a 240-node graph. */
private fun buildDemoDiagramJson(): String {
    val largeNodes = StringBuilder()
    val largeEdges = StringBuilder()
    val cols = 12
    val rows = 20
    val colors = arrayOf("gray", "blue", "green", "amber", "violet", "red")
    var idx = 0
    for (r in 0 until rows) {
        for (c in 0 until cols) {
            if (idx > 0) largeNodes.append(',')
            val x = c * 196
            val y = r * 92
            val shape = when {
                c == 0 -> "start-end"
                c == cols - 1 -> "data"
                (r + c) % 7 == 0 -> "decision"
                else -> "step"
            }
            val color = colors[(r + c) % colors.size]
            largeNodes.append(
                """{"id":"g_${r}_$c","shape":"$shape","text":"Stage ${r + 1}.${c + 1}","color":"$color","x":$x,"y":$y,"w":148,"h":56}""",
            )
            idx++
        }
    }
    var edgeCount = 0
    for (r in 0 until rows) {
        for (c in 0 until cols - 1) {
            if (edgeCount > 0) largeEdges.append(',')
            largeEdges.append("""{"from":"g_${r}_$c","to":"g_${r}_${c + 1}"}""")
            edgeCount++
        }
        if (r + 1 < rows) {
            for (c in intArrayOf(2, 5, 8, 10)) {
                largeEdges.append(',')
                largeEdges.append("""{"from":"g_${r}_$c","to":"g_${r + 1}_$c","dashed":true}""")
                edgeCount++
            }
        }
    }
    return """
    {
      "title": "Buying a book",
      "pages": [
        {
          "id": "flow",
          "name": "Buying a book",
          "nodes": [
            { "id": "desk", "shape": "lane", "text": "前台" },
            { "id": "buying", "shape": "lane", "text": "采购与编目" },
            { "id": "stock", "shape": "lane", "text": "库房" },
            { "id": "supplier", "shape": "lane", "text": "Supplier" },
            { "id": "ask", "shape": "start-end", "text": "收到荐购单", "lane": "desk", "color": "gray" },
            { "id": "check", "shape": "step", "text": "核对书名和版本", "lane": "desk" },
            { "id": "complete", "shape": "decision", "text": "信息齐全？", "lane": "desk" },
            { "id": "contact", "shape": "step", "text": "联系读者", "lane": "desk", "color": "red" },
            { "id": "search", "shape": "step", "text": "查询 ISBN", "lane": "buying" },
            { "id": "missing", "shape": "decision", "text": "馆里还没有？", "lane": "buying" },
            { "id": "list", "shape": "step", "text": "排入采购单", "lane": "buying", "color": "violet" },
            { "id": "number", "shape": "step", "text": "生成订单编号", "lane": "stock", "color": "blue" },
            { "id": "budget", "shape": "decision", "text": "预算够用？", "lane": "stock" },
            { "id": "send", "shape": "step", "text": "发出订单", "lane": "stock", "color": "green" },
            { "id": "confirm", "shape": "step", "text": "书商确认库存", "lane": "supplier" },
            { "id": "arrived", "shape": "decision", "text": "10 天内到齐了？", "lane": "supplier", "color": "amber" },
            { "id": "shelve", "shape": "step", "text": "入库上架", "lane": "stock" },
            { "id": "done", "shape": "start-end", "text": "通知读者取书", "lane": "buying" }
          ],
          "edges": [
            { "from": "ask", "to": "check" },
            { "from": "check", "to": "complete" },
            { "from": "complete", "to": "search", "text": "是" },
            { "from": "complete", "to": "contact", "text": "否" },
            { "from": "contact", "to": "check" },
            { "from": "search", "to": "missing" },
            { "from": "missing", "to": "list", "text": "没有" },
            { "from": "missing", "to": "contact", "text": "已有", "dashed": true },
            { "from": "list", "to": "number" },
            { "from": "number", "to": "budget" },
            { "from": "budget", "to": "send", "text": "够" },
            { "from": "send", "to": "confirm" },
            { "from": "confirm", "to": "arrived" },
            { "from": "arrived", "to": "shelve", "text": "是" },
            { "from": "arrived", "to": "list", "text": "补订", "dashed": true },
            { "from": "shelve", "to": "done" }
          ]
        },
        {
          "id": "services",
          "name": "Service architecture",
          "direction": "down",
          "nodes": [
            { "id": "gw", "shape": "step", "text": "Gateway", "color": "blue" },
            { "id": "auth", "shape": "step", "text": "Accounts" },
            { "id": "pay", "shape": "step", "text": "Payments" },
            { "id": "search", "shape": "step", "text": "Search" },
            { "id": "files", "shape": "step", "text": "Files" },
            { "id": "db", "shape": "data", "text": "Main database" },
            { "id": "idx", "shape": "data", "text": "Index" },
            { "id": "blob", "shape": "data", "text": "Storage" },
            { "id": "mail", "shape": "step", "text": "Mail" }
          ],
          "edges": [
            { "from": "gw", "to": "auth" },
            { "from": "gw", "to": "pay" },
            { "from": "gw", "to": "search" },
            { "from": "gw", "to": "files" },
            { "from": "auth", "to": "db" },
            { "from": "pay", "to": "db" },
            { "from": "search", "to": "idx" },
            { "from": "files", "to": "blob" },
            { "from": "pay", "to": "mail", "dashed": true },
            { "from": "auth", "to": "mail", "dashed": true }
          ]
        },
        {
          "id": "large",
          "name": "Large graph (240 nodes)",
          "direction": "right",
          "nodes": [$largeNodes],
          "edges": [$largeEdges]
        }
      ]
    }
    """.trimIndent()
}
