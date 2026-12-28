package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.answerBotChange
import sh.kettu.kit.client.archiveDoneBotRequests
import sh.kettu.kit.client.bindBotChannel
import sh.kettu.kit.client.botChannelsList
import sh.kettu.kit.client.botTargets
import sh.kettu.kit.client.bots
import sh.kettu.kit.client.cancelBotRequest
import sh.kettu.kit.client.configureBotChannel
import sh.kettu.kit.client.createBot
import sh.kettu.kit.client.deleteBot
import sh.kettu.kit.client.detachBotSession
import sh.kettu.kit.client.handoffToBot
import sh.kettu.kit.client.readBotAvatar
import sh.kettu.kit.client.retryPendingBotRequest
import sh.kettu.kit.client.sendBotMain
import sh.kettu.kit.client.setBotPaused
import sh.kettu.kit.client.startBotChannelPairing
import sh.kettu.kit.client.testBotChannel
import sh.kettu.kit.client.updateBot
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.io.File

/**
 * Verifies Bot domain model serialization, pure plugin-based channel contracts, thread entries,
 * host events, RPC helpers, backward-compatible fallbacks, and D9 session visibility rules.
 */
class BotTypesTest {

    private fun parseObj(raw: String): JsonObject =
        KettuJson.parseToJsonElement(raw) as JsonObject

    @Test
    fun botEditsPinOnlyExplicitRoleChangesToTheLoadedRevision() {
        val revision = "a".repeat(64)
        val bot = ModelJson.decodeFromString<BotView>(
            """{"id":"bot-1","name":"Scout","handle":"scout","roleHash":"$revision"}""",
        )
        assertEquals(revision, bot.roleHash)
        val change = BotChanges(roleMarkdown = "Review it.", expectedRoleHash = bot.roleHash).toJsonObject()
        assertEquals(revision, change.str("expectedRoleHash"))
        assertNull(BotChanges(name = "Reviewer").toJsonObject()["expectedRoleHash"])
        assertNull(BotChanges(roleMarkdown = "Keep it.").toJsonObject()["expectedRoleHash"])
    }

    @Test
    fun `decodes and encodes all BotAvatar variants and preset animal mappings`() {
        val expectedAnimals = mapOf(
            BotAvatarPreset.Architect to "fox",
            BotAvatarPreset.Owl to "owl",
            BotAvatarPreset.Sentinel to "penguin",
            BotAvatarPreset.Scribe to "bear",
            BotAvatarPreset.Courier to "rabbit",
            BotAvatarPreset.Compass to "lion",
            BotAvatarPreset.Anvil to "elephant",
            BotAvatarPreset.Spark to "whale",
            BotAvatarPreset.Turtle to "turtle",
            BotAvatarPreset.Snail to "snail",
            BotAvatarPreset.Bat to "bat",
            BotAvatarPreset.Lamb to "lamb",
            BotAvatarPreset.Other("future_preset") to "fox",
        )
        for ((preset, animal) in expectedAnimals) {
            assertEquals(animal, preset.animalName)
        }

        val preset = ModelJson.decodeFromString<BotAvatar>(
            """{"kind":"preset","preset":"owl","palette":"indigo"}""",
        )
        assertEquals(BotAvatar.Preset(BotAvatarPreset.Owl, BotAvatarPalette.INDIGO), preset)

        val monogram = ModelJson.decodeFromString<BotAvatar>(
            """{"kind":"monogram","text":"DM","palette":"sage"}""",
        )
        assertEquals(BotAvatar.Monogram("DM", BotAvatarPalette.SAGE), monogram)

        val image = ModelJson.decodeFromString<BotAvatar>(
            """{"kind":"image","file":"avatar.webp","crop":{"x":0.1,"y":-0.2,"scale":1.5}}""",
        )
        assertEquals(
            BotAvatar.Image("avatar.webp", BotAvatar.Crop(0.1, -0.2, 1.5)),
            image,
        )

        val roundTripped = ModelJson.decodeFromString<BotAvatar>(ModelJson.encodeToString(image))
        assertEquals(image, roundTripped)

        // Unknown preset and palette values decode gracefully without throwing.
        val unknown = ModelJson.decodeFromString<BotAvatar>(
            """{"kind":"preset","preset":"phoenix","palette":"neon"}""",
        )
        assertEquals(
            BotAvatar.Preset(BotAvatarPreset.Other("phoenix"), BotAvatarPalette.FOX),
            unknown,
        )
    }

    @Test
    fun `a pack avatar names its still image and keeps every field`() {
        val payload = """{"kind":"pack","packId":"linecraft","avatarId":"bot-head","mode":"tinted","palette":"sage",
            "file":"idle-1a2b.svg","stateFiles":{"working":"working-3c4d.svg"},"rigFile":"rig.json","rigAssets":["eye.png"]}"""
        val avatar = ModelJson.decodeFromString<BotAvatar>(payload)
        assertEquals("idle-1a2b.svg", avatar.imageFile)
        assertEquals(BotAvatarPalette.SAGE, (avatar as BotAvatar.Pack).tilePalette)
        assertEquals(ModelJson.parseToJsonElement(payload), ModelJson.encodeToJsonElement<BotAvatar>(avatar))

        val fullBleed = ModelJson.decodeFromString<BotAvatar>(
            """{"kind":"pack","mode":"fullBleed","palette":"sage","file":"","stateFiles":{"idle":"still.png"}}""",
        )
        assertEquals("still.png", fullBleed.imageFile)
        assertEquals(BotAvatarPalette.SLATE, (fullBleed as BotAvatar.Pack).tilePalette)
        assertNull(ModelJson.decodeFromString<BotAvatar>("""{"kind":"pack"}""").imageFile)
    }

    @Test
    fun `an avatar kind from a newer computer keeps the Bot and its fields`() {
        val payload = """{"kind":"hologram","file":"beam.bin","depth":3}"""
        val bot = ModelJson.decodeFromString<BotView>(
            """{"id":"bot-1","name":"Scout","handle":"scout","avatar":$payload}""",
        )
        assertEquals("Scout", bot.name)
        assertTrue(bot.avatar is BotAvatar.Unknown)
        assertNull(bot.avatar.imageFile)
        assertEquals(ModelJson.parseToJsonElement(payload), ModelJson.encodeToJsonElement(bot.avatar))
    }

    @Test
    fun `ALL_PRESETS has twelve non-null entries even after subclass initialization`() {
        // Touch subclass singletons and BotAvatar.DEFAULT first to exercise class-init ordering.
        assertEquals(BotAvatar.Preset(BotAvatarPreset.Fox, BotAvatarPalette.FOX), BotAvatar.DEFAULT)
        assertNotNull(BotAvatarPreset.Architect)

        val rawList: List<Any?> = BotAvatarPreset.ALL_PRESETS
        assertEquals(12, rawList.size)
        assertTrue(rawList.all { it != null }, "ALL_PRESETS must never contain a null element: $rawList")
        assertEquals(
            listOf(
                BotAvatarPreset.Whale,
                BotAvatarPreset.Fox,
                BotAvatarPreset.Elephant,
                BotAvatarPreset.Penguin,
                BotAvatarPreset.Rabbit,
                BotAvatarPreset.Bear,
                BotAvatarPreset.Owl,
                BotAvatarPreset.Lion,
                BotAvatarPreset.Turtle,
                BotAvatarPreset.Snail,
                BotAvatarPreset.Bat,
                BotAvatarPreset.Lamb,
            ),
            BotAvatarPreset.ALL_PRESETS,
        )
    }

    @Test
    fun `decodes all twelve origami presets, all legacy presets, and null or malformed avatars`() {
        val canonicalMapped = mapOf(
            "whale" to (BotAvatarPreset.Whale to "whale"),
            "fox" to (BotAvatarPreset.Fox to "fox"),
            "elephant" to (BotAvatarPreset.Elephant to "elephant"),
            "penguin" to (BotAvatarPreset.Penguin to "penguin"),
            "rabbit" to (BotAvatarPreset.Rabbit to "rabbit"),
            "bear" to (BotAvatarPreset.Bear to "bear"),
            "owl" to (BotAvatarPreset.Owl to "owl"),
            "lion" to (BotAvatarPreset.Lion to "lion"),
            "turtle" to (BotAvatarPreset.Turtle to "turtle"),
            "snail" to (BotAvatarPreset.Snail to "snail"),
            "bat" to (BotAvatarPreset.Bat to "bat"),
            "lamb" to (BotAvatarPreset.Lamb to "lamb"),
        )
        for ((id, expected) in canonicalMapped) {
            val decoded = ModelJson.decodeFromString<BotAvatar>(
                """{"kind":"preset","preset":"$id","palette":"sage"}""",
            ) as BotAvatar.Preset
            assertEquals(expected.first, decoded.preset, "preset '$id'")
            assertEquals(expected.second, decoded.preset.animalName, "animalName for '$id'")
            assertEquals(BotAvatarPalette.SAGE, decoded.palette)
            val roundTripped = ModelJson.decodeFromString<BotAvatar>(ModelJson.encodeToString<BotAvatar>(decoded))
            assertEquals(decoded, roundTripped)
        }

        // All 8 legacy preset IDs continue to decode identically.
        val legacyMapped = mapOf(
            "architect" to BotAvatarPreset.Architect,
            "owl" to BotAvatarPreset.Owl,
            "sentinel" to BotAvatarPreset.Sentinel,
            "scribe" to BotAvatarPreset.Scribe,
            "courier" to BotAvatarPreset.Courier,
            "compass" to BotAvatarPreset.Compass,
            "anvil" to BotAvatarPreset.Anvil,
            "spark" to BotAvatarPreset.Spark,
        )
        for ((id, expected) in legacyMapped) {
            assertEquals(expected, BotAvatarPreset.fromRaw(id))
            val decoded = ModelJson.decodeFromString<BotAvatar>(
                """{"kind":"preset","preset":"$id","palette":"fox"}""",
            ) as BotAvatar.Preset
            assertEquals(expected, decoded.preset)
        }

        // Trimmed / case-insensitive values normalize cleanly.
        assertEquals(BotAvatarPreset.Fox, BotAvatarPreset.fromRaw(" Fox "))
        assertEquals(BotAvatarPreset.Whale, BotAvatarPreset.fromRaw("WHALE"))
        assertEquals(BotAvatarPreset.Turtle, BotAvatarPreset.fromRaw("  turtle  "))
        assertEquals(BotAvatarPreset.Other("narwhal"), BotAvatarPreset.fromRaw("  narwhal  "))

        // Missing, empty, whitespace, null, and non-string values always fall back to non-null Architect / FOX.
        val fallbackPayloads = listOf(
            """{"kind":"preset"}""",
            """{"kind":"preset","preset":null,"palette":null}""",
            """{"kind":"preset","preset":"","palette":""}""",
            """{"kind":"preset","preset":"   ","palette":"   "}""",
            """{"kind":"preset","preset":123,"palette":false}""",
            """{}""",
            """null""",
            """"unexpected-string"""",
        )
        for (payload in fallbackPayloads) {
            val decoded = ModelJson.decodeFromString<BotAvatar>(payload)
            assertEquals(BotAvatar.Preset(BotAvatarPreset.Architect, BotAvatarPalette.FOX), decoded, "payload=$payload")
        }

        // Direct serializer calls tolerate JSON null and non-string primitives.
        assertEquals(BotAvatarPreset.Architect, ModelJson.decodeFromString<BotAvatarPreset>("null"))
        assertEquals(BotAvatarPreset.Architect, ModelJson.decodeFromString<BotAvatarPreset>("42"))
        assertEquals(BotAvatarPalette.FOX, ModelJson.decodeFromString<BotAvatarPalette>("null"))
        assertEquals(BotAvatarPalette.FOX, ModelJson.decodeFromString<BotAvatarPalette>("42"))

        // BotView with explicit null or missing avatar falls back to BotAvatar.DEFAULT.
        val nullAvatarBot = ModelJson.decodeFromString<BotView>(
            """{"id":"bot-null-avatar","name":"Null Avatar","handle":"nullav","avatar":null}""",
        )
        assertEquals(BotAvatar.DEFAULT, nullAvatarBot.avatar)

        // Monogram and image avatars tolerate missing/malformed optional fields.
        assertEquals(
            BotAvatar.Monogram("B", BotAvatarPalette.FOX),
            ModelJson.decodeFromString<BotAvatar>("""{"kind":"monogram","text":"   ","palette":null}"""),
        )
        assertEquals(
            BotAvatar.Image("", null),
            ModelJson.decodeFromString<BotAvatar>("""{"kind":"image","file":null,"crop":"bad"}"""),
        )
    }

    @Test
    fun `decodes plugin-based BotList payload, channel views, and orders bots by Home priority`() {
        val raw = """
            {
              "bots": [
                {
                  "id": "bot-idle",
                  "name": "CI On-Call",
                  "handle": "oncall",
                  "description": "Monitors builds",
                  "avatar": {"kind":"preset","preset":"sentinel","palette":"amber"},
                  "agentId": "claude-code",
                  "model": "claude-sonnet-4-6",
                  "effort": "medium",
                  "targets": [{"hostId": null, "projectPath": "/work/kettu", "projectName": "kettu"}],
                  "scope": {"level": "commands", "web": true},
                  "limits": {"maxConcurrent": 2, "maxDaily": 30, "timeLimitMinutes": 30, "maxUnattendedRounds": 8},
                  "channels": {
                    "plugin:bridge-chat:dm": {"enabled": true, "replyMode": "summary"},
                    "plugin:repo-hook:issues": {"enabled": true, "replyMode": "review_first", "scope": ["KettuAI/Kettu"]},
                    "legacyKeyIgnored": {"enabled": true}
                  },
                  "paused": false,
                  "mainSessionId": "sess-main-ci",
                  "createdAt": 1000,
                  "updatedAt": 5000,
                  "roleMarkdown": "# On-Call",
                  "status": "idle",
                  "activeCount": 0,
                  "needsYouCount": 0,
                  "pendingHostCount": 0,
                  "todayCount": 4,
                  "memoryCount": 2,
                  "lastActivityAt": 5500
                },
                {
                  "id": "bot-needs",
                  "name": "Dev Manager",
                  "handle": "dev",
                  "description": "Coordinates repos",
                  "avatar": {"kind":"preset","preset":"architect","palette":"fox"},
                  "agentId": "codex",
                  "paused": false,
                  "mainSessionId": "sess-main-dev",
                  "status": "needs_you",
                  "activeCount": 2,
                  "needsYouCount": 1,
                  "todayCount": 8,
                  "lastActivityAt": 4000
                },
                {
                  "id": "bot-running",
                  "name": "PR Reviewer",
                  "handle": "reviewer",
                  "avatar": {"kind":"preset","preset":"owl","palette":"indigo"},
                  "paused": false,
                  "status": "running",
                  "activeCount": 1,
                  "needsYouCount": 0,
                  "lastActivityAt": 9000
                },
                {
                  "id": "bot-paused",
                  "name": "Paused Bot",
                  "handle": "paused",
                  "paused": true,
                  "status": "paused",
                  "lastActivityAt": 9999
                }
              ],
              "requests": [
                {
                  "id": "req-1",
                  "botId": "bot-needs",
                  "title": "Fix relay reconnect race",
                  "prompt": "Investigate reconnect race",
                  "source": {
                    "kind": "channel",
                    "channelKey": "plugin:bridge-chat:dm",
                    "channelTitle": "Chat Bridge",
                    "channelShortLabel": "CB",
                    "deliveryId": "dlv-42",
                    "chatId": "999",
                    "senderLabel": "DM",
                    "repliedAt": 4500
                  },
                  "targetHostId": "host-linux",
                  "targetHostName": "Linux DevBox",
                  "targetPlatform": "linux",
                  "projectPath": "/srv/relay",
                  "projectName": "relay",
                  "agentId": "codex",
                  "scope": {"level": "commands", "web": false},
                  "worktree": true,
                  "branch": "fix/reconnect",
                  "sessionId": "sess-work-1",
                  "status": "waiting_user",
                  "summary": "Needs approval for go test -race",
                  "createdAt": 3000,
                  "updatedAt": 4000
                }
              ],
              "channels": [
                {
                  "channelKey": "plugin:bridge-chat:dm",
                  "pluginId": "bridge-chat",
                  "pluginName": "bridge-chat",
                  "pluginTitle": "Chat Bridge",
                  "pluginIcon": null,
                  "channelId": "dm",
                  "title": {"en": "Chat Bridge", "zh-CN": "聊天桥接"},
                  "description": {"en": "Connect external DMs", "zh-CN": "连接外部私聊"},
                  "shortLabel": "CB",
                  "capabilities": {
                    "direct": true,
                    "group": true,
                    "pairing": true,
                    "replyModes": ["summary", "full", "kettu_only"],
                    "scopes": false
                  },
                  "howToAsk": "@{{handle}} <task>",
                  "missingRequiredSettings": [],
                  "config": {
                    "enabled": true,
                    "defaultBotId": "bot-idle",
                    "ownerIds": ["owner-1"],
                    "allowGroupMention": true,
                    "allowedChatIds": ["grp-1"]
                  },
                  "state": "connected",
                  "detail": null,
                  "connectedAt": 2000,
                  "pairingCode": {"code": "482910", "expiresAt": 999999}
                }
              ]
            }
        """.trimIndent()

        val list = ModelJson.decodeFromString<BotList>(raw)
        assertEquals(4, list.bots.size)
        assertEquals(1, list.requests.size)
        assertEquals(1, list.channels.size)

        val ciBot = list.bots.first { it.id == "bot-idle" }
        assertEquals(
            setOf("plugin:bridge-chat:dm", "plugin:repo-hook:issues"),
            ciBot.enabledChannelKeys,
        )
        assertEquals(listOf("KettuAI/Kettu"), ciBot.channels?.get("plugin:repo-hook:issues")?.scope)
        assertEquals(PermissionScope.Level.COMMANDS, ciBot.scope.level)

        val ch = list.channels.single()
        assertEquals("plugin:bridge-chat:dm", ch.channelKey)
        assertEquals("CB", ch.displayShortLabel)
        assertEquals("Chat Bridge", ch.localizedTitle("en"))
        assertEquals("聊天桥接", ch.localizedTitle("zh-CN"))
        assertEquals("@oncall <task>", ch.formatHowToAsk("oncall"))
        assertEquals(BotChannelConnectionState.CONNECTED, ch.state)
        assertEquals("482910", ch.pairingCode?.code)
        assertEquals("bot-idle", ch.config.defaultBotId)

        val req = list.requests.single()
        assertEquals(BotRequestStatus.WaitingUser, req.status)
        assertTrue(req.status.isWorking)
        assertFalse(req.status.isTerminal)
        assertEquals(BotRequestSourceKind.Channel, req.source.kind)
        assertTrue(req.source.kind.isExternal)
        assertEquals("CB", req.source.badgeLabel)
        assertEquals("dlv-42", req.source.deliveryId)
        assertEquals(4500.0, req.source.repliedAt)

        val orderedIds = BotView.homeOrdered(list.bots).map { it.id }
        assertEquals(listOf("bot-needs", "bot-running", "bot-idle", "bot-paused"), orderedIds)
    }

    @Test
    fun `decodes SessionSummary bot metadata and remains backward compatible with older hosts`() {
        val legacyJson = """
            {
              "id": "sess-old",
              "agentId": "claude-code",
              "projectPath": "/work/app",
              "status": "ready",
              "origin": "user"
            }
        """.trimIndent()
        val legacy = ModelJson.decodeFromString<SessionSummary>(legacyJson)
        assertEquals(SessionOrigin.USER, legacy.origin)
        assertNull(legacy.bot)
        assertFalse(legacy.isBotMain)
        assertFalse(legacy.isBotWork)

        val botWorkJson = """
            {
              "id": "sess-bw",
              "agentId": "codex",
              "projectPath": "/work/relay",
              "status": "awaiting_permission",
              "permissionCount": 1,
              "origin": "bot_work",
              "bot": {
                "botId": "bot-1",
                "role": "work",
                "requestId": "req-1",
                "homeHostId": "host-home",
                "botName": "Dev Manager",
                "botHandle": "dev",
                "sourceKind": "channel",
                "channelShortLabel": "API"
              }
            }
        """.trimIndent()
        val botWork = ModelJson.decodeFromString<SessionSummary>(botWorkJson)
        assertEquals(SessionOrigin.BOT_WORK, botWork.origin)
        assertTrue(botWork.origin.isBot)
        assertTrue(botWork.isBotWork)
        assertFalse(botWork.isBotMain)
        assertTrue(botWork.isHiddenFromNormalProjectList)
        assertEquals("bot-1", botWork.bot?.botId)
        assertEquals(BotSessionRef.Role.WORK, botWork.bot?.role)
        assertEquals(BotRequestSourceKind.Channel, botWork.bot?.sourceKind)
        assertEquals("API", botWork.bot?.badgeLabel)

        val botMainJson = """
            {
              "id": "sess-bm",
              "agentId": "claude-code",
              "projectPath": "",
              "status": "ready",
              "origin": "bot_main",
              "bot": { "botId": "bot-1", "role": "main" }
            }
        """.trimIndent()
        val botMain = ModelJson.decodeFromString<SessionSummary>(botMainJson)
        assertEquals(SessionOrigin.BOT_MAIN, botMain.origin)
        assertTrue(botMain.isBotMain)
        assertTrue(botMain.isHiddenFromNormalProjectList)
    }

    @Test
    fun `decodes bot_dispatch, bot_handoff, and bot_change thread entries`() {
        val dispatchEntry = ThreadEntry.fromJson(
            parseObj(
                """
                {
                  "kind": "bot_dispatch",
                  "id": "e-disp-1",
                  "requestId": "req-1",
                  "botId": "bot-1",
                  "title": "Sync relay docs",
                  "targetHostId": "host-2",
                  "targetHostName": "MacBook Pro",
                  "targetPlatform": "darwin",
                  "projectPath": "/work/website",
                  "projectName": "website",
                  "agentId": "claude-code",
                  "model": "claude-sonnet-4-6",
                  "branch": "docs/relay",
                  "scope": {"level": "edit", "web": false},
                  "sessionId": "sess-work-2",
                  "status": "delivered",
                  "sourceKind": "channel",
                  "sourceLabel": "Ops",
                  "repliedAt": 9900,
                  "summary": "Updated relay guide",
                  "error": null,
                  "after": "e-msg-1"
                }
                """.trimIndent(),
            ),
        )
        assertTrue(dispatchEntry is ThreadEntry.BotDispatch)
        val disp = (dispatchEntry as ThreadEntry.BotDispatch).entry
        assertEquals("req-1", disp.requestId)
        assertEquals(BotRequestStatus.Delivered, disp.status)
        assertEquals(BotRequestSourceKind.Channel, disp.sourceKind)
        assertEquals("Ops", disp.sourceLabel)
        assertEquals(9900.0, disp.repliedAt)
        assertEquals("sess-work-2", disp.sessionId)

        val handoffEntry = ThreadEntry.fromJson(
            parseObj(
                """
                {
                  "kind": "bot_handoff",
                  "id": "e-ho-1",
                  "botId": "bot-1",
                  "botName": "Dev Manager",
                  "botHandle": "dev",
                  "botSessionId": "sess-main-1",
                  "prompt": "Check CI status on Linux box",
                  "status": "completed",
                  "summary": "All green",
                  "after": null
                }
                """.trimIndent(),
            ),
        )
        assertTrue(handoffEntry is ThreadEntry.BotHandoff)
        val ho = (handoffEntry as ThreadEntry.BotHandoff).entry
        assertEquals(BotHandoffEntry.Status.COMPLETED, ho.status)
        assertEquals("dev", ho.botHandle)

        val pendingChange = ThreadEntry.fromJson(
            parseObj(
                """
                {
                  "kind": "bot_change",
                  "id": "e-chg-1",
                  "action": "create",
                  "botId": null,
                  "bot": {
                    "name": "Release Helper",
                    "handle": "release",
                    "description": "Manages release checklists",
                    "avatar": {"kind": "preset", "preset": "courier", "palette": "cyan"},
                    "agentId": "claude-code",
                    "targets": [],
                    "scope": {"level": "read", "web": false},
                    "limits": {"maxConcurrent": 2, "maxDaily": 20, "timeLimitMinutes": 30, "maxUnattendedRounds": 5}
                  },
                  "before": null,
                  "sessions": null,
                  "expiresAt": 123456,
                  "outcome": null,
                  "after": null
                }
                """.trimIndent(),
            ),
        )
        assertTrue(pendingChange is ThreadEntry.BotChange)
        val pendingReq = pendingChange.toPendingRequest()
        assertTrue(pendingReq is ThreadRequest.BotChange)

        val doneChange = ThreadEntry.fromJson(
            parseObj(
                """
                {
                  "kind": "bot_change",
                  "id": "e-chg-2",
                  "action": "delete",
                  "botId": "bot-old",
                  "bot": {"name": "Old Bot", "handle": "old"},
                  "before": null,
                  "sessions": 3,
                  "expiresAt": 123456,
                  "outcome": {"kind": "done", "botId": "bot-old"},
                  "after": null
                }
                """.trimIndent(),
            ),
        ) as ThreadEntry.BotChange
        assertEquals(BotChangeEntry.Action.DELETE, doneChange.entry.action)
        assertEquals(BotChangeEntry.Outcome.Done("bot-old"), doneChange.entry.outcome)
        assertNull(doneChange.toPendingRequest())
    }

    @Test
    fun `HostClient bot and plugin-channel RPC helpers send expected payloads and degrade gracefully`() = runTest {
        val oldChannel = FixtureChannel()
            .fail("bots.list", "method_not_found", "Unknown method")
            .fail("bots.channelsList", "unknown_method", "Unknown method")
            .fail("bots.readAvatar", "method_not_found", "Unknown method")
        val oldClient = HostClient(oldChannel)

        assertEquals(BotList.EMPTY, oldClient.bots())
        assertEquals(emptyList<BotChannelView>(), oldClient.botChannelsList())
        assertNull(oldClient.readBotAvatar("bot-1"))

        val sampleChannelJson = """
            {
              "channelKey": "plugin:sample-bridge:main",
              "pluginId": "sample-bridge",
              "pluginName": "sample-bridge",
              "pluginTitle": "Sample Bridge",
              "channelId": "main",
              "title": {"en": "Sample Bridge"},
              "shortLabel": "SB",
              "capabilities": {"direct": true, "pairing": true, "scopes": true, "replyModes": ["summary", "full"]},
              "howToAsk": "@{{handle}} <task>",
              "missingRequiredSettings": [],
              "config": {"enabled": true, "defaultBotId": "bot-1", "ownerIds": [], "allowGroupMention": false, "allowedChatIds": []},
              "state": "connected"
            }
        """.trimIndent()

        val channel = FixtureChannel()
            .respondJson(
                "bots.sendMain",
                """{"sessionId":"sess-main-1","bot":{"id":"bot-1","name":"Dev","handle":"dev","mainSessionId":"sess-main-1"}}""",
            )
            .respondJson(
                "bots.setPaused",
                """{"id":"bot-1","name":"Dev","handle":"dev","paused":true,"status":"paused"}""",
            )
            .respondJson("bots.detachSession", """{"ok":true}""")
            .respondJson(
                "bots.retryPending",
                """{"id":"req-1","botId":"bot-1","title":"Retry me","status":"queued"}""",
            )
            .respondJson(
                "bots.cancelRequest",
                """{"id":"req-1","botId":"bot-1","title":"Cancel me","status":"cancelled"}""",
            )
            .respondJson("bots.archiveDone", """{"archived":3}""")
            .respondOk("bots.answerChange")
            .respondJson("bots.channelsList", "[$sampleChannelJson]")
            .respondJson("bots.channelConfigure", sampleChannelJson)
            .respondJson(
                "bots.channelBind",
                """{"id":"bot-1","name":"Dev","handle":"dev","channels":{"plugin:sample-bridge:main":{"enabled":true,"replyMode":"summary","scope":["org/repo"]}}}""",
            )
            .respondJson("bots.channelTest", """{"ok":true,"label":"Connected as @demo"}""")
            .respondJson("bots.channelPairStart", """{"code":"123456","expiresAt":999999}""")
            .respondJson(
                "bots.readAvatar",
                """{"dataUrl":"data:image/webp;base64,AAAA"}""",
            )

        val client = HostClient(channel)

        val sent = client.sendBotMain(botId = "bot-1", text = "Run checks")
        assertEquals("sess-main-1", sent.sessionId)
        assertEquals("bot-1", channel.lastRequest?.params?.str("botId"))
        assertEquals("Run checks", channel.lastRequest?.params?.str("text"))

        val paused = client.setBotPaused("bot-1", paused = true)
        assertTrue(paused.paused)
        assertEquals(true, channel.lastRequest?.params?.bool("paused"))

        assertTrue(client.detachBotSession("sess-work-1"))
        assertEquals("sess-work-1", channel.lastRequest?.params?.str("sessionId"))

        val retried = client.retryPendingBotRequest("req-1")
        assertEquals(BotRequestStatus.Queued, retried.status)

        val cancelled = client.cancelBotRequest("req-1")
        assertEquals(BotRequestStatus.Cancelled, cancelled.status)

        assertEquals(3, client.archiveDoneBotRequests("bot-1"))

        client.answerBotChange(
            sessionId = "sess-1",
            entryId = "chg-1",
            decision = BotChangeEntry.Decision.CONFIRM,
            keepSessions = true,
        )
        assertEquals("confirm", channel.lastRequest?.params?.str("decision"))
        assertEquals(true, channel.lastRequest?.params?.bool("keepSessions"))

        val channels = client.botChannelsList()
        assertEquals(1, channels.size)
        assertEquals("SB", channels.single().displayShortLabel)

        val configured = client.configureBotChannel(
            channelKey = "plugin:sample-bridge:main",
            enabled = true,
            defaultBotId = "bot-1",
        )
        assertEquals("plugin:sample-bridge:main", configured.channelKey)
        assertEquals("plugin:sample-bridge:main", channel.lastRequest?.params?.str("channelKey"))

        val bound = client.bindBotChannel(
            botId = "bot-1",
            channelKey = "plugin:sample-bridge:main",
            binding = BotChannelBinding(enabled = true, replyMode = "summary", scope = listOf("org/repo")),
        )
        assertTrue("plugin:sample-bridge:main" in bound.enabledChannelKeys)

        val testResult = client.testBotChannel("plugin:sample-bridge:main")
        assertTrue(testResult.ok)
        assertEquals("Connected as @demo", testResult.label)

        val pairing = client.startBotChannelPairing("plugin:sample-bridge:main")
        assertEquals("123456", pairing.code)
        assertEquals(999999L, pairing.expiresAt)

        assertEquals("data:image/webp;base64,AAAA", client.readBotAvatar("bot-1"))

        channel.respond("bots.readAvatar", JsonNull)
        assertNull(client.readBotAvatar("bot-1"))
    }

    @Test
    fun `HostCache enforces D9 visibility, handles bot channelsChanged event, and persists reload`(@TempDir tempDir: File) {
        val cache = HostCache()
        cache.load(
            sessions = listOf(
                SessionSummary(
                    id = "s-user",
                    agentId = "claude-code",
                    projectPath = "/work/app",
                    status = SessionStatus.READY,
                    origin = SessionOrigin.USER,
                ),
                SessionSummary(
                    id = "s-bot-main",
                    agentId = "claude-code",
                    projectPath = "",
                    status = SessionStatus.READY,
                    origin = SessionOrigin.BOT_MAIN,
                    bot = BotSessionRef(botId = "bot-1", role = BotSessionRef.Role.MAIN),
                ),
                SessionSummary(
                    id = "s-bot-main-archived",
                    agentId = "claude-code",
                    projectPath = "",
                    status = SessionStatus.READY,
                    origin = SessionOrigin.BOT_MAIN,
                    archivedAt = 5000.0,
                    bot = BotSessionRef(botId = "bot-1", role = BotSessionRef.Role.MAIN),
                ),
                SessionSummary(
                    id = "s-bot-work-active",
                    agentId = "codex",
                    projectPath = "/work/app",
                    status = SessionStatus.RUNNING,
                    origin = SessionOrigin.BOT_WORK,
                    bot = BotSessionRef(botId = "bot-1", role = BotSessionRef.Role.WORK, botHandle = "dev"),
                ),
                SessionSummary(
                    id = "s-bot-work-archived",
                    agentId = "codex",
                    projectPath = "/work/app",
                    status = SessionStatus.READY,
                    origin = SessionOrigin.BOT_WORK,
                    archivedAt = 7000.0,
                    bot = BotSessionRef(botId = "bot-1", role = BotSessionRef.Role.WORK, botHandle = "dev"),
                ),
            ),
            projects = listOf(Project("/work/app", "app")),
            agents = emptyList(),
            agentOptions = emptyList(),
        )

        // D9: normal active lists contain only user sessions (no bot_main or active bot_work).
        assertEquals(listOf("s-user"), cache.visibleSessions().map { it.id })
        assertEquals(listOf("s-user"), cache.activeUserSessions().map { it.id })
        // D9: archived list includes archived bot_work sessions and hides archived bot_main.
        assertEquals(listOf("s-bot-work-archived"), cache.archivedSessions().map { it.id })

        // Live bot events update HostCache in place.
        val botChanged = HostEventMessage.fromJson(
            parseObj(
                """
                {
                  "type": "bot.changed",
                  "bot": { "id": "bot-1", "name": "Dev Manager", "handle": "dev", "status": "running", "activeCount": 1 }
                }
                """.trimIndent(),
            ),
        )
        val reqUpdated = HostEventMessage.fromJson(
            parseObj(
                """
                {
                  "type": "bot.request",
                  "request": {
                    "id": "req-1",
                    "botId": "bot-1",
                    "title": "Fix CI",
                    "status": "waiting_user",
                    "source": {"kind": "channel", "channelKey": "plugin:demo:chat", "channelShortLabel": "DM"}
                  }
                }
                """.trimIndent(),
            ),
        )
        val channelsChanged = HostEventMessage.fromJson(
            parseObj(
                """
                {
                  "type": "bot.channelsChanged",
                  "channels": [
                    {
                      "channelKey": "plugin:demo:chat",
                      "pluginId": "demo",
                      "pluginName": "demo",
                      "pluginTitle": "Demo Chat",
                      "channelId": "chat",
                      "title": {"en": "Demo Chat"},
                      "shortLabel": "DM",
                      "state": "connected"
                    }
                  ]
                }
                """.trimIndent(),
            ),
        )
        cache.apply(botChanged)
        cache.apply(reqUpdated)
        cache.apply(channelsChanged)

        assertEquals(1, cache.bots.size)
        assertEquals(1, cache.botRequests.size)
        assertEquals(1, cache.botChannels.size)
        assertEquals(BotChannelConnectionState.CONNECTED, cache.botChannels.single().state)

        // Persists and reloads cleanly through DeviceCache.
        val deviceCache = DeviceCache(folder = tempDir, delayMillis = 10L)
        try {
            deviceCache.save(cache.cached(1000L), "host-1")
            deviceCache.flushNow()

            val restored = HostCache()
            val saved = deviceCache.lists("host-1")
            assertNotNull(saved)
            restored.loadCached(saved!!)
            assertEquals(listOf("bot-1"), restored.bots.keys.toList())
            assertEquals(listOf("req-1"), restored.botRequests.keys.toList())
            assertEquals(listOf("plugin:demo:chat"), restored.botChannels.map { it.channelKey })
        } finally {
            deviceCache.close()
        }

        // bot.removed removes the bot and its requests while keeping host-level plugin channels intact.
        val botRemoved = HostEventMessage.fromJson(
            parseObj("""{"type":"bot.removed","botId":"bot-1"}"""),
        )
        cache.apply(botRemoved)
        assertTrue(cache.bots.isEmpty())
        assertTrue(cache.botRequests.isEmpty())
        assertEquals(1, cache.botChannels.size)
    }

    @Test
    fun `BotTargetRef, BotAuthorizedHost, BotDraft, and BotChanges encode host validator wire contract`() {
        val localTarget = BotTargetRef(hostId = null, projectPath = "/work/kettu", projectName = null)
        val localTargetJson = localTarget.toJsonObject()
        assertTrue("hostId" in localTargetJson)
        assertEquals(JsonNull, localTargetJson["hostId"])
        assertEquals("/work/kettu", localTargetJson.str("projectPath"))
        assertFalse("projectName" in localTargetJson)

        val remoteTarget = BotTargetRef(hostId = "host-linux", projectPath = "/srv/app", projectName = "app")
        val remoteTargetJson = ModelJson.parseToJsonElement(
            ModelJson.encodeToString(BotTargetRef.serializer(), remoteTarget),
        ) as JsonObject
        assertEquals("host-linux", remoteTargetJson.str("hostId"))
        assertEquals("app", remoteTargetJson.str("projectName"))

        val authHost = BotAuthorizedHost(
            hostId = null,
            hostName = "MacBook Pro",
            projectMode = BotHostProjectMode.SELECTED_PROJECTS,
            projects = listOf(BotAuthorizedProject(path = "/work/kettu", name = "kettu")),
        )
        val authHostJson = authHost.toJsonObject()
        assertTrue("hostId" in authHostJson)
        assertEquals(JsonNull, authHostJson["hostId"])
        assertEquals("selected_projects", authHostJson.str("projectMode"))

        val draft = BotDraft(
            name = "Release Helper",
            handle = "release",
            description = "Manages releases",
            avatar = BotAvatar.Preset(BotAvatarPreset.Courier, BotAvatarPalette.ROSE),
            agentId = "claude-code",
            model = "claude-sonnet-4-6",
            authorizedHosts = listOf(authHost),
            targets = listOf(localTarget),
            scope = PermissionScope(PermissionScope.Level.COMMANDS, web = true),
            limits = BotLimits.STANDARD,
            roleMarkdown = "# Release",
        )
        val draftJson = draft.toJsonObject()
        assertEquals("Release Helper", draftJson.str("name"))
        assertEquals("release", draftJson.str("handle"))
        assertEquals("claude-code", draftJson.str("agentId"))
        assertEquals("claude-sonnet-4-6", draftJson.str("model"))
        assertEquals(1, (draftJson["targets"] as JsonArray).size)
        assertEquals(JsonNull, ((draftJson["targets"] as JsonArray)[0] as JsonObject)["hostId"])
        assertEquals(1, (draftJson["authorizedHosts"] as JsonArray).size)
        // 验证默认 BotLimits.STANDARD 在显式编码后保留 4 个 JsonNull 字段
        val draftLimitsJson = draftJson.obj("limits")
        assertNotNull(draftLimitsJson)
        assertEquals(
            setOf("maxConcurrent", "maxDaily", "timeLimitMinutes", "maxUnattendedRounds"),
            draftLimitsJson!!.keys,
        )
        assertEquals(JsonNull, draftLimitsJson["maxConcurrent"])
        assertEquals(JsonNull, draftLimitsJson["maxDaily"])
        assertEquals(JsonNull, draftLimitsJson["timeLimitMinutes"])
        assertEquals(JsonNull, draftLimitsJson["maxUnattendedRounds"])

        val clearChanges = BotChanges(
            name = "Release Lead",
            clearModel = true,
            clearEffort = true,
        )
        val changesJson = clearChanges.toJsonObject()
        assertEquals(setOf("name", "model", "effort"), changesJson.keys)
        assertEquals("Release Lead", changesJson.str("name"))
        assertEquals(JsonNull, changesJson["model"])
        assertEquals(JsonNull, changesJson["effort"])
    }

    @Test
    fun `HostClient bot CRUD and listTargets RPCs encode contract and handle unknown_method`() = runTest {
        val channel = FixtureChannel()
            .respondJson(
                "bots.create",
                """
                {
                  "id": "bot-new",
                  "name": "QA Bot",
                  "handle": "qa",
                  "agentId": "claude-code",
                  "authorizedHosts": [
                    {"hostId": null, "hostName": "MacBook", "projectMode": "all_projects", "projects": []}
                  ],
                  "targetMode": "local",
                  "unassignedTargetPolicy": "ask",
                  "scope": {"level": "commands", "web": true}
                }
                """.trimIndent(),
            )
            .respondJson(
                "bots.update",
                """{"id":"bot-new","name":"QA Lead","handle":"qa","model":null,"paused":false}""",
            )
            .respondOk("bots.delete")
            .respondJson(
                "bots.listTargets",
                """
                {
                  "targets": [
                    {
                      "hostId": null,
                      "name": "MacBook Pro",
                      "platform": "darwin",
                      "online": true,
                      "self": true,
                      "projects": [{"path": "/Users/dev/Kettu", "name": "Kettu"}],
                      "agents": [{"id": "claude-code", "name": "Claude", "ready": true, "mcp": true}]
                    }
                  ]
                }
                """.trimIndent(),
            )
        val client = HostClient(channel)

        val created = client.createBot(
            BotDraft(
                name = "QA Bot",
                handle = "qa",
                agentId = "claude-code",
                targets = listOf(BotTargetRef(hostId = null, projectPath = "/Users/dev/Kettu", projectName = "Kettu")),
            ),
        )
        assertEquals("bot-new", created.id)
        assertEquals(BotTargetMode.Local, created.targetMode)
        assertEquals(BotUnassignedTargetPolicy.Ask, created.unassignedTargetPolicy)
        assertEquals(1, created.authorizedHosts?.size)
        assertEquals("QA Bot", channel.lastRequest?.params?.str("name"))
        assertEquals("qa", channel.lastRequest?.params?.str("handle"))

        val updated = client.updateBot(
            "bot-new",
            BotChanges(name = "QA Lead", clearModel = true),
        )
        assertEquals("QA Lead", updated.name)
        assertEquals("bot-new", channel.lastRequest?.params?.str("botId"))
        assertEquals(JsonNull, channel.lastRequest?.params?.obj("changes")?.get("model"))

        val targets = client.botTargets()
        assertEquals(1, targets.size)
        assertTrue(targets.single().isSelf)
        assertEquals("/Users/dev/Kettu", targets.single().projects.single().path)

        client.deleteBot("bot-new", keepSessions = false)
        assertEquals("bot-new", channel.lastRequest?.params?.str("botId"))
        assertEquals(false, channel.lastRequest?.params?.bool("keepSessions"))

        // Older hosts: botTargets degrades to emptyList while CRUD RPCs throw HostRpcException for explicit UI errors.
        val legacyChannel = FixtureChannel()
            .fail("bots.listTargets", "method_not_found", "Unknown method")
            .fail("bots.create", "unknown_method", "Unknown method: bots.create")
            .fail("bots.update", "unknown_method", "Unknown method: bots.update")
            .fail("bots.delete", "unknown_method", "Unknown method: bots.delete")
        val legacyClient = HostClient(legacyChannel)

        assertTrue(legacyClient.botTargets().isEmpty())
        val createErr = assertThrows(HostRpcException::class.java) {
            kotlinx.coroutines.runBlocking {
                legacyClient.createBot(BotDraft(name = "QA", handle = "qa"))
            }
        }
        assertEquals("unknown_method", createErr.code)
        val updateErr = assertThrows(HostRpcException::class.java) {
            kotlinx.coroutines.runBlocking {
                legacyClient.updateBot("bot-1", BotChanges(name = "Renamed"))
            }
        }
        assertEquals("unknown_method", updateErr.code)
        val deleteErr = assertThrows(HostRpcException::class.java) {
            kotlinx.coroutines.runBlocking {
                legacyClient.deleteBot("bot-1", keepSessions = true)
            }
        }
        assertEquals("unknown_method", deleteErr.code)
    }

    @Test
    fun `BotLimits defaults to unlimited and explicitly encodes JsonNull on wire`() {
        // 默认标准配置四项限额全部为 null（无限制）
        assertNull(BotLimits.STANDARD.maxConcurrent)
        assertNull(BotLimits.STANDARD.maxDaily)
        assertNull(BotLimits.STANDARD.timeLimitMinutes)
        assertNull(BotLimits.STANDARD.maxUnattendedRounds)

        // 用户将某几项从有限值改回无限制时，BotChanges 必须显式输出 JsonNull（不被 explicitNulls=false 丢弃）
        val clearedChanges = BotChanges(
            limits = BotLimits(
                maxConcurrent = null,
                maxDaily = 50,
                timeLimitMinutes = null,
                maxUnattendedRounds = 10,
            ),
        )
        val wireObj = clearedChanges.toJsonObject()
        val limitsObj = wireObj.obj("limits")
        assertNotNull(limitsObj)
        assertEquals(JsonNull, limitsObj!!["maxConcurrent"])
        assertEquals("50", limitsObj["maxDaily"].toString())
        assertEquals(JsonNull, limitsObj["timeLimitMinutes"])
        assertEquals("10", limitsObj["maxUnattendedRounds"].toString())

        val wireText = KettuJson.encodeToString(JsonObject.serializer(), wireObj)
        assertTrue(wireText.contains(""""maxConcurrent":null"""), "wire payload must preserve explicit null: $wireText")
        assertTrue(wireText.contains(""""timeLimitMinutes":null"""), "wire payload must preserve explicit null: $wireText")

        // 反序列化兼容：全 null、空对象、部分设置、以及老宿主全整数
        val decodedNulls = ModelJson.decodeFromString<BotLimits>(
            """{"maxConcurrent":null,"maxDaily":null,"timeLimitMinutes":null,"maxUnattendedRounds":null}""",
        )
        assertEquals(BotLimits.STANDARD, decodedNulls)

        val decodedEmpty = ModelJson.decodeFromString<BotLimits>("{}")
        assertEquals(BotLimits.STANDARD, decodedEmpty)

        val decodedMixed = ModelJson.decodeFromString<BotLimits>(
            """{"maxConcurrent":4,"maxDaily":null,"timeLimitMinutes":60}""",
        )
        assertEquals(BotLimits(maxConcurrent = 4, maxDaily = null, timeLimitMinutes = 60, maxUnattendedRounds = null), decodedMixed)

        // BotView 缺省 limits 字段时回退为全无限制
        val decodedBot = ModelJson.decodeFromString<BotView>("""{"id":"b-unlim","name":"Helper","handle":"helper"}""")
        assertEquals(BotLimits.STANDARD, decodedBot.limits)

        // 示例模板全部默认为无限制
        for (spec in BotExampleSpec.ALL) {
            assertEquals(BotLimits.STANDARD, spec.limits, "Example ${spec.id} should default to unlimited limits")
        }
    }

    @Test
    fun `sendBotMain forwards BotChatStart and handoffToBot decodes BotHandoffResult`() = runTest {
        val channel = FixtureChannel()
            .respondJson(
                "bots.sendMain",
                """{"sessionId":"sess-main-2","bot":{"id":"bot-1","name":"Ops","handle":"ops","agentId":"claude-code"}}""",
            )
            .respondJson(
                "bots.handoff",
                """{"botSessionId":"sess-bot-9","entryId":"ent-handoff-1"}""",
            )
        val client = HostClient(channel)

        val sent = client.sendBotMain(
            botId = "bot-1",
            text = "Run checks",
            start = BotChatStart(
                agentId = "codex",
                model = "gpt-5.4",
                effort = "high",
                mode = "agent-full-access",
            ),
        )
        assertEquals("sess-main-2", sent.sessionId)
        val startObj = channel.lastRequest?.params?.obj("start")
        assertNotNull(startObj)
        assertEquals("codex", startObj!!.str("agentId"))
        assertEquals("gpt-5.4", startObj.str("model"))
        assertEquals("high", startObj.str("effort"))
        assertEquals("agent-full-access", startObj.str("mode"))

        val handoff = client.handoffToBot(
            botId = "bot-1",
            sessionId = "sess-user-1",
            text = "Investigate flaky CI test",
            contextSummary = "Android PR review",
        )
        assertEquals(BotHandoffResult(botSessionId = "sess-bot-9", entryId = "ent-handoff-1"), handoff)
        assertEquals("bots.handoff", channel.lastRequest?.method)
        assertEquals("bot-1", channel.lastRequest?.params?.str("botId"))
        assertEquals("sess-user-1", channel.lastRequest?.params?.str("sessionId"))
        assertEquals("Investigate flaky CI test", channel.lastRequest?.params?.str("text"))
        assertEquals("Android PR review", channel.lastRequest?.params?.str("contextSummary"))
    }

    @Test
    fun `BotHandoffMention parses leading handle, strips prefix, filters bots, and formats resources`() {
        val ops = BotView(id = "b1", name = "Ops Runner", handle = "ops")
        val qa = BotView(id = "b2", name = "QA Auditor", handle = "qa-bot")
        val opsProd = BotView(id = "b3", name = "Ops Production", handle = "ops-prod")
        val bots = listOf(ops, qa, opsProd)

        // Parsing leading @handle (ASCII and full-width ＠)
        val ascii = parseLeadingBotMention("@Ops check tests")
        assertEquals(LeadingBotMention(handle = "ops", body = "check tests", hasDelimiter = true), ascii)
        val fullWidth = parseLeadingBotMention("  ＠QA-Bot   review diff")
        assertEquals(LeadingBotMention(handle = "qa-bot", body = "review diff", hasDelimiter = true), fullWidth)
        val noDelim = parseLeadingBotMention("@ops")
        assertEquals(LeadingBotMention(handle = "ops", body = "", hasDelimiter = false), noDelim)
        assertNull(parseLeadingBotMention("hello @ops"))

        // Banner matching requires delimiter so typing @ops while completing @ops-prod stays clean
        assertNull(matchLeadingBotHandoff("@ops", bots, requireDelimiter = true))
        val matchedBanner = matchLeadingBotHandoff("@ops run build", bots, requireDelimiter = true)
        assertEquals(ops.id, matchedBanner?.bot?.id)
        assertEquals("run build", matchedBanner?.body)
        assertEquals(ops.id, matchLeadingBotHandoff("@ops", bots, requireDelimiter = false)?.bot?.id)

        // Stripping preserves trailing message and inline @file tokens
        assertEquals("check @src/Main.kt", stripLeadingBotMention("@ops check @src/Main.kt", "ops"))
        assertEquals("review this", stripLeadingBotMention("  ＠QA-Bot   review this", "qa-bot"))
        assertEquals("hello @ops", stripLeadingBotMention("hello @ops", "ops"))

        // Filtering ranks handle prefix ahead of name/substring matches
        val filtered = filterMentionBots(bots, "ops")
        assertEquals(listOf("b1", "b3"), filtered.map { it.id })
        assertEquals(listOf("b2"), filterMentionBots(bots, "auditor").map { it.id })

        // Resource formatting appends deduplicated workspace paths
        val formatted = formatBotHandoffResources("Check logs", listOf("app/build.gradle.kts", "app/build.gradle.kts", "docs/"))
        assertTrue(formatted.startsWith("Check logs\n\nReferenced workspace resources:\n"))
        assertTrue(formatted.contains("- File: `app/build.gradle.kts`"))
        assertTrue(formatted.contains("- Folder: `docs/`"))
    }

    @Test
    fun `DraftStore round-trips UnsentMessage bot handoff fields and decodes legacy payloads`() {
        val dir = java.nio.file.Files.createTempDirectory("kettu-draftstore-handoff").toFile()
        try {
            val store = DraftStore(folder = dir, delayMillis = 0L)
            val handoffMsg = UnsentMessage(
                id = "u-1",
                text = "@ops inspect logs",
                content = listOf(UserContent.Text("@ops inspect logs")),
                createdAt = 1_700_000_000_000L,
                handoffBotId = "bot-ops",
                handoffText = "inspect logs",
                handoffContextSummary = "CI debug",
                failure = "Bot busy",
            )
            store.save(
                hostId = "host-1",
                sessionId = "sess-1",
                draft = SessionDraft(text = "next draft", unsent = listOf(handoffMsg)),
            )
            store.flushNow()

            // Fresh DraftStore instance reads directly from disk to verify JSON round-trip.
            val reloaded = DraftStore(folder = dir, delayMillis = 0L).read("host-1", "sess-1")
            assertNotNull(reloaded)
            val restored = reloaded!!.unsent.single()
            assertEquals("bot-ops", restored.handoffBotId)
            assertEquals("inspect logs", restored.handoffText)
            assertEquals("CI debug", restored.handoffContextSummary)
            assertEquals("Bot busy", restored.failure)

            // Legacy UnsentMessage JSON without handoff* fields decodes cleanly with nulls.
            val legacyJson = """{"id":"u-legacy","text":"hello","content":[{"type":"text","text":"hello"}],"createdAt":1700000000001}"""
            val legacy = ModelJson.decodeFromString<UnsentMessage>(legacyJson)
            assertEquals("u-legacy", legacy.id)
            assertNull(legacy.handoffBotId)
            assertNull(legacy.handoffText)
            assertNull(legacy.handoffContextSummary)
        } finally {
            dir.deleteRecursively()
        }
    }
}
