package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.answerBotChannelGroup
import sh.kettu.kit.client.answerBotChannelReply
import sh.kettu.kit.client.answerBotMemoryProposal
import sh.kettu.kit.client.answerBotSshAccess
import sh.kettu.kit.client.answerBotTargetAccess
import sh.kettu.kit.client.archiveBotChat
import sh.kettu.kit.client.bindBotChannel
import sh.kettu.kit.client.bot
import sh.kettu.kit.client.botDeliveryAction
import sh.kettu.kit.client.botMemoryProposals
import sh.kettu.kit.client.botSpaceAdd
import sh.kettu.kit.client.botSpaceList
import sh.kettu.kit.client.botWorkspaceClean
import sh.kettu.kit.client.botWorkspaceList
import sh.kettu.kit.client.botWorkspaceRead
import sh.kettu.kit.client.botWorkspaceReveal
import sh.kettu.kit.client.checkBotFolder
import sh.kettu.kit.client.connectBotChannel
import sh.kettu.kit.client.copyBotWorkAsMySession
import sh.kettu.kit.client.createBotWebhook
import sh.kettu.kit.client.deleteBotChat
import sh.kettu.kit.client.disconnectBotChannel
import sh.kettu.kit.client.dismissIdleBots
import sh.kettu.kit.client.exportBot
import sh.kettu.kit.client.moveBotHome
import sh.kettu.kit.client.moveBotRequest
import sh.kettu.kit.client.moveBotRequestToFront
import sh.kettu.kit.client.newBotChat
import sh.kettu.kit.client.removeBotChannelGroup
import sh.kettu.kit.client.removeBotWebhook
import sh.kettu.kit.client.renameBotChat
import sh.kettu.kit.client.resetBotMain
import sh.kettu.kit.client.restoreBotChat
import sh.kettu.kit.client.rotateBotWebhook
import sh.kettu.kit.client.sendBotChat
import sh.kettu.kit.client.setBotChatLevel
import sh.kettu.kit.client.setBotDefaultChat
import sh.kettu.kit.client.sshVault
import sh.kettu.kit.client.startBotChannelPairing
import sh.kettu.kit.client.testBotChannel
import sh.kettu.kit.client.unbindBotChannelOwner
import sh.kettu.kit.client.updateBotWebhook
import sh.kettu.kit.client.uploadBotAvatar
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.util.Base64

/**
 * Verifies Bots v2 domain models, unified grants, Managed SSH, multi-chat & dynamic default chat,
 * native permission mode ceilings, 3-state delivery, webhooks, 1:1 external channels, Bot memory
 * scope, all 8 new bot_* thread entries & ThreadRequest extraction, host events, and v2 RPCs.
 */
class BotTypesV2Test {

    private fun parseObj(raw: String): JsonObject =
        KettuJson.parseToJsonElement(raw) as JsonObject

    @Test
    fun `decodes twelve origami presets and legacy aliases`() {
        assertEquals(12, BotAvatarPreset.ALL_PRESETS.size)
        assertEquals(BotAvatarPreset.Whale, BotAvatarPreset.fromRaw("whale"))
        assertEquals(BotAvatarPreset.Whale, BotAvatarPreset.fromRaw("spark"))
        assertEquals(BotAvatarPreset.Fox, BotAvatarPreset.fromRaw("architect"))
        assertEquals(BotAvatarPreset.Penguin, BotAvatarPreset.fromRaw("sentinel"))
        assertEquals(BotAvatarPreset.Bear, BotAvatarPreset.fromRaw("scribe"))
        assertEquals(BotAvatarPreset.Rabbit, BotAvatarPreset.fromRaw("courier"))
        assertEquals(BotAvatarPreset.Lion, BotAvatarPreset.fromRaw("compass"))
        assertEquals(BotAvatarPreset.Elephant, BotAvatarPreset.fromRaw("anvil"))
        assertEquals(BotAvatarPreset.Lamb, BotAvatarPreset.fromRaw("lamb"))
        assertEquals(BotAvatarPreset.Fox, BotAvatarPreset.fromRaw("unknown_future").resolvedAnimal)
        assertEquals("BotAvatar-fox", BotAvatarPreset.fromRaw("unknown_future").assetName)
    }

    @Test
    fun `round-trips unified BotGrant variants, explicit null hostId, and merging`() {
        val grants: List<BotGrant> = listOf(
            BotGrant.Project(hostId = null, hostName = "MyMac", path = "/Users/me/app", name = "app", level = BotGrantLevel.COMMANDS),
            BotGrant.Folder(hostId = "h-win", hostName = "Win", path = """C:\work\docs""", name = "docs", level = BotGrantLevel.WRITE),
            BotGrant.Computer(hostId = "h-linux", hostName = "BuildBox", level = BotGrantLevel.FULL),
            BotGrant.Ssh(serverId = "srv-1", name = "prod-api", level = BotSshGrantLevel.READ),
        )
        val encoded = ModelJson.encodeToString(grants)
        assertTrue(encoded.contains(""""hostId":null"""))
        val decoded = ModelJson.decodeFromString<List<BotGrant>>(encoded)
        assertEquals(grants, decoded)

        val merged = BotGrant.merging(
            grants,
            listOf(
                BotGrant.Project(hostId = null, hostName = "MyMac", path = "/Users/me/app", name = "app", level = BotGrantLevel.FULL),
                BotGrant.Ssh(serverId = "srv-1", name = "prod-api", level = BotSshGrantLevel.EXEC),
            ),
        )
        assertEquals(4, merged.size)
        assertTrue(merged[0].isFullAccess)
        val sshGrant = merged[3] as BotGrant.Ssh
        assertEquals(BotSshGrantLevel.EXEC, sshGrant.level)
        assertEquals("docs", merged[1].displayName)
    }

    @Test
    fun `computes chat levels, outside group ceilings, and idle eligibility`() {
        val bot = BotView(
            id = "b1",
            name = "Dev",
            handle = "dev",
            channels = mapOf(
                "plugin:feishu:chat" to BotChannelBinding(enabled = false, maxLevel = BotGrantLevel.WRITE),
            ),
            mainSessionId = "s-main",
            chats = listOf(
                BotChat(id = "main", kind = BotChatKind.MAIN, sessionId = "s-main", createdAt = 1.0, updatedAt = 2.0),
                BotChat(
                    id = "c-group",
                    kind = BotChatKind.CHANNEL,
                    sessionId = "s-grp",
                    title = "Release Group",
                    createdAt = 1.0,
                    updatedAt = 3.0,
                    level = BotGrantLevel.FULL,
                    channel = BotChatChannel(
                        channelKey = "plugin:feishu:chat",
                        chatId = "oc_123",
                        chatTitle = "Release Group",
                    ),
                ),
            ),
            chatLevel = BotGrantLevel.COMMANDS,
            lastWorkAt = 1_000.0,
            createdAt = 1_000.0,
        )

        val group = requireNotNull(bot.chat("c-group"))
        assertTrue(group.isOutsideGroup)
        assertEquals(BotGrantLevel.WRITE, bot.chatCeiling(group))
        assertEquals(BotGrantLevel.WRITE, bot.effectiveChatLevel(group))

        val main = requireNotNull(bot.chat("main"))
        assertEquals(BotGrantLevel.FULL, bot.chatCeiling(main))
        assertEquals(BotGrantLevel.COMMANDS, bot.effectiveChatLevel(main))

        val after31Days = 1_000.0 + 31.0 * 24.0 * 60.0 * 60.0 * 1000.0
        assertTrue(bot.isIdleEligible(now = after31Days, hasRoutine = false))
        assertFalse(bot.isIdleEligible(now = after31Days, hasRoutine = true))
        assertFalse(bot.isIdleEligible(now = after31Days, hasRoutine = false, isChannelDefault = true))
        assertFalse(bot.copy(idleDismissedAt = 2_000.0).isIdleEligible(now = after31Days, hasRoutine = false))
    }

    @Test
    fun `preserves channel binding and webhook maxLevel full without clamping`() {
        val binding = BotChannelBinding(enabled = true, maxLevel = BotGrantLevel.FULL)
        assertEquals(BotGrantLevel.FULL, binding.maxLevel)

        val decodedBinding = ModelJson.decodeFromString<BotChannelBinding>(
            """{"enabled":true,"maxLevel":"full","replyLength":"summary"}""",
        )
        assertEquals(BotGrantLevel.FULL, decodedBinding.maxLevel)
        assertEquals("summary", decodedBinding.replyLength)

        val webhook = BotWebhook(id = "wh-1", name = "Sentry", instruction = "Triage", maxLevel = BotGrantLevel.FULL)
        assertEquals(BotGrantLevel.FULL, webhook.maxLevel)

        val inputJson = BotWebhookInput(
            name = "Sentry",
            maxLevel = BotGrantLevel.FULL,
            clearCallbackUrl = true,
            clearProject = true,
        ).toJsonObject()
        assertEquals("full", inputJson.str("maxLevel"))
        assertEquals(JsonNull, inputJson["callbackUrl"])
        assertEquals(JsonNull, inputJson["project"])
    }

    @Test
    fun `decodes all eight new bot v2 thread entries and extracts pending ThreadRequests`() {
        val entriesJson = listOf(
            """{"kind":"bot_target_access","id":"e1","botId":"b1","botName":"Dev","botHandle":"dev","hostId":null,"hostName":"Mac","platform":"darwin","online":true,"alreadyAuthorizedHost":false,"requestedProjectPath":"/repo","requestedProjectName":"repo","availableProjects":[],"existingProjects":[],"reason":"Run tests","level":"commands","expiresAt":999,"outcome":null,"after":null}""",
            """{"kind":"bot_ssh_access","id":"e2","botId":"b1","botName":"Dev","serverId":"s1","alias":"prod-1","endpoint":"root@10.0.0.1:22","production":true,"current":"read","level":"exec","reason":"Check logs","expiresAt":999,"outcome":null,"after":null}""",
            """{"kind":"bot_work_request","id":"e3","workSessionId":"ws1","workSessionTitle":"Fix auth","workAgentId":"claude-code","workHostId":null,"workHostName":"Mac","toolTitle":"Bash","toolKind":"execute","locations":[],"permission":{"requestId":"perm-1","options":[{"id":"opt-1","name":"Allow","kind":"allow_once"}]},"permissionResult":null,"after":null}""",
            """{"kind":"bot_channel_reply","id":"e4","botId":"b1","replyId":"r1","channelKey":"plugin:feishu:chat","channelTitle":"Feishu","chatTitle":"Dev Group","sendAs":"Dev Bot","body":"Fixed it.","state":"waiting","after":null}""",
            """{"kind":"bot_receipt","id":"e5","botId":"b1","jobs":[{"requestId":"req1","title":"Fix bug","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":"fix/a","level":"commands","sessionId":"s1","status":"running"}],"after":null}""",
            """{"kind":"bot_notice","id":"e6","botId":"b1","requestId":"req2","sourceKind":"webhook","sourceLabel":"Sentry","senderLabel":"sentry-bot","asked":"Crash spike","job":{"requestId":"req2","title":"Investigate crash","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":null,"sessionId":"s2","status":"queued"},"after":null}""",
            """{"kind":"bot_event","id":"e7","botId":"b1","botName":"Dev","event":"paused","at":12345,"after":null}""",
            """{"kind":"bot_delivery","id":"e8","botId":"b1","requestId":"req1","title":"Fix bug","projectName":"repo","projectPath":"/repo","targetHostId":null,"branch":"fix/a","sessionId":"s1","delivery":{"summary":"Added guard","checks":[{"name":"test","ok":true,"count":42}],"checksMs":1200,"rule":null,"steps":[],"base":"dev","added":18,"removed":4,"files":2,"reportedAt":5000},"after":null}""",
        )

        val entries = entriesJson.map { ThreadEntry.fromJson(parseObj(it)) }
        assertTrue(entries[0] is ThreadEntry.BotTargetAccess)
        assertTrue(entries[1] is ThreadEntry.BotSshAccess)
        assertTrue(entries[2] is ThreadEntry.BotWorkRequest)
        assertTrue(entries[3] is ThreadEntry.BotChannelReply)
        assertTrue(entries[4] is ThreadEntry.BotReceipt)
        assertTrue(entries[5] is ThreadEntry.BotNotice)
        assertTrue(entries[6] is ThreadEntry.BotEvent)
        assertTrue(entries[7] is ThreadEntry.BotDelivery)

        // All 5 interactive Bot v2 entries surface pending ThreadRequests when unresolved/awaiting.
        assertTrue(entries[0].toPendingRequest() is ThreadRequest.BotTargetAccess)
        assertTrue(entries[1].toPendingRequest() is ThreadRequest.BotSshAccess)
        assertTrue(entries[2].toPendingRequest() is ThreadRequest.BotWorkRequest)
        assertTrue(entries[3].toPendingRequest() is ThreadRequest.BotChannelReply)
        assertTrue(entries[7].toPendingRequest() is ThreadRequest.BotDelivery)
        // Informational entries never surface pending requests.
        assertNull(entries[4].toPendingRequest())
        assertNull(entries[5].toPendingRequest())
        assertNull(entries[6].toPendingRequest())

        // Settled target & SSH access outcomes decode cleanly and clear pending requests.
        val settledTarget = ThreadEntry.fromJson(
            parseObj(
                """{"kind":"bot_target_access","id":"e1-done","botId":"b1","hostName":"Mac","outcome":{"decision":"allow_permanent","projectMode":"selected_projects","projectPaths":["/repo"],"level":"write"}}""",
            ),
        ) as ThreadEntry.BotTargetAccess
        assertNull(settledTarget.toPendingRequest())
        val targetOut = settledTarget.entry.outcome as BotTargetAccessOutcome.Allowed
        assertTrue(targetOut.permanent)
        assertEquals(BotGrantLevel.WRITE, targetOut.level)

        val settledSsh = ThreadEntry.fromJson(
            parseObj(
                """{"kind":"bot_ssh_access","id":"e2-done","botId":"b1","alias":"prod-1","outcome":{"decision":"allow_once","level":"exec"}}""",
            ),
        ) as ThreadEntry.BotSshAccess
        assertNull(settledSsh.toPendingRequest())
        val sshOut = settledSsh.entry.outcome as BotSshAccessOutcome.Allowed
        assertFalse(sshOut.permanent)
        assertEquals(BotSshGrantLevel.EXEC, sshOut.level)
    }

    @Test
    fun `encodes Bot MemoryScope, handles Bot memory proposals vs direct writes, and BotDelivery states`() {
        val scope = MemoryScope.Bot("bot-42")
        assertEquals("bot-42", scope.botId)
        assertNull(scope.project)
        assertEquals(
            buildJsonObject {
                put("layer", "bot")
                put("botId", "bot-42")
            },
            scope.toJson(),
        )

        val proposedBotMem = ThreadEntry.fromJson(
            parseObj("""{"kind":"memory","id":"m1","layer":"bot","action":"remember","title":"Release checklist","status":"proposed"}"""),
        ) as ThreadEntry.Memory
        assertEquals(MemoryWriteEntry.Layer.BOT, proposedBotMem.entry.layer)
        assertTrue(proposedBotMem.toPendingRequest() is ThreadRequest.MemoryProposal)

        val writtenBotMem = ThreadEntry.fromJson(
            parseObj("""{"kind":"memory","id":"m2","layer":"bot","action":"remember","title":"Direct fact","status":"written"}"""),
        ) as ThreadEntry.Memory
        assertEquals(MemoryWriteEntry.Layer.BOT, writtenBotMem.entry.layer)
        assertNull(writtenBotMem.toPendingRequest())

        val unfinished = BotDelivery(
            summary = "Halfway",
            rule = "Push and open PR",
            steps = listOf(BotDeliveryStep(kind = BotDeliveryStepKind.PUSH, state = BotDeliveryStepState.TODO)),
            stoppedAt = 1000.0,
            reportedAt = 900.0,
        )
        assertTrue(unfinished.isUnfinished)
        assertFalse(unfinished.awaitsChoice)
        assertFalse(unfinished.canHold)

        val needsPick = BotDelivery(summary = "Ready", rule = null, reportedAt = 900.0)
        assertTrue(needsPick.awaitsChoice)
        assertFalse(needsPick.isUnfinished)

        val autoRunning = BotDelivery(
            summary = "Pushing",
            rule = "Push & PR",
            steps = listOf(BotDeliveryStep(kind = BotDeliveryStepKind.PR, state = BotDeliveryStepState.RUNNING)),
            reportedAt = 900.0,
        )
        assertTrue(autoRunning.canHold)

        // Merged worktree kept open (merge: done, cleanedAt == null) must NOT await choice or look unfinished.
        val mergedKept = BotDelivery(
            summary = "Merged into dev",
            rule = null,
            steps = listOf(
                BotDeliveryStep(kind = BotDeliveryStepKind.MERGE, state = BotDeliveryStepState.DONE, into = "dev"),
                BotDeliveryStep(kind = BotDeliveryStepKind.CLEANUP, state = BotDeliveryStepState.TODO),
            ),
            stoppedAt = 1000.0,
            reportedAt = 900.0,
        )
        assertTrue(mergedKept.isMerged)
        assertFalse(mergedKept.awaitsChoice)
        assertFalse(mergedKept.isUnfinished)
        assertFalse(mergedKept.canHold)

        // Held merge with stoppedAt and only merge + cleanup remaining is not unfinished.
        val heldMerge = BotDelivery(
            summary = "Held before merge",
            rule = "Merge into dev",
            steps = listOf(
                BotDeliveryStep(kind = BotDeliveryStepKind.PUSH, state = BotDeliveryStepState.DONE),
                BotDeliveryStep(kind = BotDeliveryStepKind.MERGE, state = BotDeliveryStepState.TODO),
                BotDeliveryStep(kind = BotDeliveryStepKind.CLEANUP, state = BotDeliveryStepState.TODO),
            ),
            held = true,
            stoppedAt = 1000.0,
            reportedAt = 900.0,
        )
        assertFalse(heldMerge.isUnfinished)

        // Failed non-cleanup step is unfinished even before stoppedAt is set.
        val failedStep = BotDelivery(
            summary = "CI failed",
            rule = "Push and merge",
            steps = listOf(
                BotDeliveryStep(kind = BotDeliveryStepKind.PUSH, state = BotDeliveryStepState.DONE),
                BotDeliveryStep(kind = BotDeliveryStepKind.CI, state = BotDeliveryStepState.FAILED),
            ),
            reportedAt = 900.0,
        )
        assertTrue(failedStep.isUnfinished)
        assertEquals(true, failedStep.stuck?.failed)
        assertEquals(BotDeliveryStepKind.CI, failedStep.stuck?.step?.kind)

        // While the Bot's owning chat is triaging a stuck delivery, it must not wait for the user.
        val triagingPr = BotDelivery(
            summary = "CI failed on PR",
            rule = "Open PR and merge when CI passes",
            steps = listOf(
                BotDeliveryStep(kind = BotDeliveryStepKind.PUSH, state = BotDeliveryStepState.DONE),
                BotDeliveryStep(kind = BotDeliveryStepKind.PR, state = BotDeliveryStepState.DONE, pr = 13067),
                BotDeliveryStep(kind = BotDeliveryStepKind.CI, state = BotDeliveryStepState.FAILED),
                BotDeliveryStep(kind = BotDeliveryStepKind.MERGE, state = BotDeliveryStepState.TODO, into = "dev"),
            ),
            stoppedAt = 1000.0,
            triaging = true,
            reportedAt = 900.0,
        )
        assertTrue(triagingPr.hasPr)
        assertFalse(triagingPr.isUnfinished)
        assertFalse(triagingPr.waits)
        assertFalse(triagingPr.isPendingDecision)
        assertFalse(triagingPr.canHold)

        // Live botRequests overlay resolves stale entry snapshots so resolved deliveries clear from pending dock.
        val staleEntry = ThreadEntry.BotDelivery(
            BotDeliveryEntry(
                id = "bd-1",
                botId = "b1",
                requestId = "req-live",
                title = "Fix",
                projectName = "repo",
                delivery = needsPick,
            ),
        )
        assertTrue(staleEntry.toPendingRequest() is ThreadRequest.BotDelivery)
        assertNull(staleEntry.toPendingRequest { reqId -> if (reqId == "req-live") mergedKept else null })
    }

    @Test
    fun `resolves dynamic default chat and excludes channel chats`() {
        val channelChat = BotChat(
            id = "c-tg",
            kind = BotChatKind.CHANNEL,
            sessionId = "s-tg",
            title = "Telegram DM",
            archived = false,
            createdAt = 1.0,
            updatedAt = 99.0,
            channel = BotChatChannel(channelKey = "plugin:telegram:bot", chatId = "123", direct = true),
        )
        val userA = BotChat(id = "c-a", kind = BotChatKind.USER, sessionId = "s-a", title = "Release", createdAt = 1.0, updatedAt = 10.0)
        val userB = BotChat(id = "c-b", kind = BotChatKind.USER, sessionId = "s-b", title = "CI", createdAt = 2.0, updatedAt = 20.0)
        val archivedOld = BotChat(id = "main", kind = BotChatKind.USER, sessionId = "s-old", title = "Old", archived = true, createdAt = 0.0, updatedAt = 5.0)

        val bot = BotView(
            id = "b1",
            name = "Dev",
            handle = "dev",
            mainSessionId = "s-a",
            defaultChatId = "c-a",
            chats = listOf(channelChat, userB, userA, archivedOld),
        )
        assertEquals("c-a", bot.defaultChat?.id)
        assertTrue(bot.isDefaultChat(userA))
        assertTrue(bot.isDefaultChat("c-a"))
        assertFalse(bot.isDefaultChat(userB))
        assertFalse(channelChat.isDefaultCandidate)
        assertEquals("c-a", bot.allChats.first().id)

        val fallbackBot = BotView(
            id = "b1",
            name = "Dev",
            handle = "dev",
            mainSessionId = null,
            defaultChatId = null,
            chats = listOf(channelChat, userA, userB),
        )
        assertEquals("c-b", fallbackBot.defaultChat?.id)

        val allArchivedBot = BotView(
            id = "b1",
            name = "Dev",
            handle = "dev",
            mainSessionId = null,
            chats = listOf(archivedOld),
        )
        assertEquals(2, allArchivedBot.allChats.size)
        assertFalse(allArchivedBot.allChats.first().archived)
        assertNull(allArchivedBot.allChats.first().sessionId)
        assertNotEquals("main", allArchivedBot.allChats.first().id)
    }

    @Test
    fun `validates native permission modes against entry ceilings and picks default mode`() {
        assertTrue(BotPermissionMode.isAllowed("antigravity", "full-access", BotGrantLevel.FULL))
        assertFalse(BotPermissionMode.isAllowed("antigravity", "full-access", BotGrantLevel.COMMANDS))
        assertTrue(BotPermissionMode.isAllowed("antigravity", "auto", BotGrantLevel.COMMANDS))
        assertFalse(BotPermissionMode.isAllowed("antigravity", "auto", BotGrantLevel.WRITE))
        assertTrue(BotPermissionMode.isAllowed("antigravity", "accept-edits", BotGrantLevel.WRITE))
        assertFalse(BotPermissionMode.isAllowed("antigravity", "accept-edits", BotGrantLevel.READ))
        assertTrue(BotPermissionMode.isAllowed("antigravity", "default", BotGrantLevel.READ))
        assertTrue(BotPermissionMode.isAllowed("claude-code~work", "acceptEdits", BotGrantLevel.WRITE))
        assertFalse(BotPermissionMode.isAllowed("claude-code~work", "bypassPermissions", BotGrantLevel.COMMANDS))
        assertTrue(BotPermissionMode.isAllowed("codex", "agent", BotGrantLevel.COMMANDS))
        assertFalse(BotPermissionMode.isAllowed("codex", "agent-full-access", BotGrantLevel.COMMANDS))

        val choices = listOf(
            ConfigOption.Choice(value = "default", name = "Default"),
            ConfigOption.Choice(value = "accept-edits", name = "Accept edits"),
            ConfigOption.Choice(value = "auto", name = "Auto"),
            ConfigOption.Choice(value = "full-access", name = "Full access"),
        )
        assertEquals("auto", BotPermissionMode.defaultMode(choices, BotGrantLevel.COMMANDS))
        assertEquals("accept-edits", BotPermissionMode.defaultMode(choices, BotGrantLevel.WRITE))
        assertEquals("default", BotPermissionMode.defaultMode(choices, BotGrantLevel.READ))
        assertEquals("full-access", BotPermissionMode.defaultMode(choices, BotGrantLevel.FULL))

        val start = BotChatStart(agentId = "antigravity", model = "gemini-4-neon", effort = "high", mode = "full-access")
        val decoded = ModelJson.decodeFromString<BotChatStart>(ModelJson.encodeToString(start))
        assertEquals(start, decoded)
    }

    @Test
    fun `decodes Bots v2 host events and updates HostCache`() {
        val proposalsEvent = HostEventMessage.fromJson(
            parseObj("""{"type":"bot.memoryProposals","botId":"b1","proposals":[{"sessionId":"s1","entryId":"e1","title":"Use pnpm","description":"Always pnpm","createdAt":500}]}"""),
        ) as HostEventMessage.BotMemoryProposals
        assertEquals("b1", proposalsEvent.botId)
        assertEquals(1, proposalsEvent.proposals.size)
        assertEquals("s1:e1", proposalsEvent.proposals[0].id)

        val targetsEvent = HostEventMessage.fromJson(parseObj("""{"type":"bot.targetsChanged"}"""))
        assertEquals(HostEventMessage.BotTargetsChanged, targetsEvent)

        val onlineEvent = HostEventMessage.fromJson(
            parseObj("""{"type":"bot.hostOnline","hostId":"h2","hostName":"Linux","pendingCount":2,"botIds":["b1"]}"""),
        ) as HostEventMessage.BotHostOnline
        assertEquals("h2", onlineEvent.hostId)
        assertEquals(2, onlineEvent.pendingCount)
        assertEquals(listOf("b1"), onlineEvent.botIds)

        val sshEvent = HostEventMessage.fromJson(
            parseObj("""{"type":"sshVault.changed","snapshot":{"enabled":true,"servers":[{"id":"srv-1","alias":"prod","host":"10.0.0.1","port":2222,"username":"ops","tier":"production"},{"id":"srv-2","alias":"old","host":"10.0.0.2","deletedAt":100}]}}"""),
        ) as HostEventMessage.SshVaultChanged
        assertTrue(sshEvent.snapshot.enabled)
        assertEquals(1, sshEvent.snapshot.activeServers.size)
        assertEquals("ops@10.0.0.1:2222", sshEvent.snapshot.activeServers[0].endpoint)
        assertEquals(ManagedSshServer.Tier.PRODUCTION, sshEvent.snapshot.activeServers[0].tier)

        val cache = HostCache()
        cache.apply(proposalsEvent)
        assertEquals(1, cache.botMemoryProposals["b1"]?.size)
        cache.apply(HostEventMessage.BotRemoved("b1"))
        assertNull(cache.botMemoryProposals["b1"])
    }

    @Test
    fun `exercises all Bots v2, Managed SSH, binary spaceAdd and export, and approval RPCs`() = runTest {
        val botJson = """{"id":"b1","name":"Dev","handle":"dev","unread":false}"""
        val reqJson = """{"id":"r1","botId":"b1","title":"Fix","status":"running"}"""
        val zipBytes = byteArrayOf(0x50, 0x4B, 0x03, 0x04)
        val zipBase64 = Base64.getEncoder().encodeToString(zipBytes)

        val channel = FixtureChannel()
            .respondJson("bots.get", botJson)
            .respondJson("bots.export", """{"fileName":"dev-bot.zip","bytes":"$zipBase64"}""")
            .respondOk("bots.moveHome")
            .respondJson("bots.dismissIdle", """{"dismissed":2}""")
            .respondJson("bots.resetMain", botJson)
            .respondJson("bots.uploadAvatar", botJson)
            .respondJson("bots.checkFolder", """{"ok":true,"path":"/tmp/logs","name":"logs"}""")
            .respondJson("bots.newChat", """{"chatId":"c2","bot":$botJson}""")
            .respondJson("bots.sendChat", """{"sessionId":"s2","bot":$botJson}""")
            .respondJson("bots.archiveChat", botJson)
            .respondJson("bots.restoreChat", botJson)
            .respondJson("bots.deleteChat", botJson)
            .respondJson("bots.renameChat", botJson)
            .respondJson("bots.setDefaultChat", botJson)
            .respondJson("bots.setChatLevel", botJson)
            .respondJson("bots.deliveryAction", reqJson)
            .respondJson("bots.moveRequest", reqJson)
            .respondJson("bots.moveToFront", reqJson)
            .respondJson("bots.copyAsMySession", """{"session":{"id":"s-copy","agentId":"claude-code","projectPath":"/repo","title":"Copy","status":"ready","createdAt":1,"updatedAt":2},"hostId":null}""")
            .respondJson("bots.spaceList", """{"botId":"b1","displayPath":"~/bots/dev","totalBytes":42,"notes":[{"name":"a.md","path":"notes/a.md","kind":"file","size":42}],"inbox":[],"temp":[]}""")
            .respondJson("bots.spaceAdd", """{"name":"spec.txt","path":"inbox/spec.txt","kind":"file","size":5}""")
            .respondJson("bots.workspaceList", """{"botId":"b1","displayPath":"~/bots/dev","currentPath":"","totalBytes":10,"entries":[]}""")
            .respondJson("bots.workspaceRead", """{"path":"notes/a.md","content":"hello","truncated":false,"size":5,"binary":false}""")
            .respondJson("bots.workspaceClean", """{"removed":3}""")
            .respondJson("bots.workspaceReveal", """{"ok":true}""")
            .respondJson("bots.memoryProposals", """[{"sessionId":"s1","entryId":"e1","title":"T","description":"D","createdAt":10}]""")
            .respondOk("bots.answerMemoryProposal")
            .respondJson("bots.channelBind", botJson)
            .respondJson("bots.channelConnect", botJson)
            .respondJson("bots.channelDisconnect", botJson)
            .respondOk("bots.channelOwnerUnbind")
            .respondOk("bots.channelGroupAnswer")
            .respondOk("bots.channelGroupRemove")
            .respondJson("bots.channelReplyAnswer", botJson)
            .respondJson("bots.channelTest", """{"ok":true,"label":"@dev_bot","conflict":false}""")
            .respondJson("bots.channelPairStart", """{"code":"654321","expiresAt":9999}""")
            .respondJson("bots.webhookCreate", """{"bot":$botJson,"webhookId":"wh-1","url":"https://wh.kettu.sh/wh-1","secret":"sec-1"}""")
            .respondJson("bots.webhookUpdate", botJson)
            .respondJson("bots.webhookRotate", """{"bot":$botJson,"webhookId":"wh-1","url":"https://wh.kettu.sh/wh-1","secret":"sec-2"}""")
            .respondJson("bots.webhookRemove", botJson)
            .respondJson("sshVault.get", """{"enabled":true,"servers":[{"id":"srv-1","alias":"prod","host":"10.0.0.1","port":22,"username":"root"}]}""")
            .respondOk("sessions.answerBotTargetAccess")
            .respondOk("sessions.answerBotSshAccess")

        val client = HostClient(channel)

        assertEquals("b1", client.bot("b1").id)

        val exported = client.exportBot("b1")
        assertEquals("dev-bot.zip", exported.fileName)
        assertArrayEquals(zipBytes, exported.bytes)

        client.moveBotHome("b1", "host-2")
        assertEquals(2, client.dismissIdleBots(listOf("b1", "b2")))
        assertEquals("b1", client.resetBotMain("b1").id)
        assertEquals("b1", client.uploadBotAvatar("b1", "image/png", "AAAA", BotAvatar.Crop(0.1, 0.2, 1.2)).id)
        assertEquals(BotCheckFolderResult.Ok("/tmp/logs", "logs"), client.checkBotFolder(null, "/tmp/logs"))
        assertEquals(JsonNull, channel.lastRequest?.params?.get("hostId"))

        assertEquals("c2", client.newBotChat("b1").chatId)
        assertEquals(
            "s2",
            client.sendBotChat("b1", "c2", "Hello", start = BotChatStart(agentId = "codex", mode = "agent")).sessionId,
        )
        assertEquals("agent", channel.lastRequest?.params?.obj("start")?.str("mode"))
        assertEquals("b1", client.archiveBotChat("b1", "c2").id)
        assertEquals("b1", client.restoreBotChat("b1", "c2").id)
        assertEquals("b1", client.deleteBotChat("b1", "c2").id)
        assertEquals("b1", client.renameBotChat("b1", "c2", "Renamed").id)
        assertEquals("b1", client.setBotDefaultChat("b1", "c2").id)
        assertEquals("b1", client.setBotChatLevel("b1", "c2", BotGrantLevel.WRITE).id)

        assertEquals("r1", client.botDeliveryAction("r1", BotDeliveryAction.CONTINUE).id)
        assertEquals("continue", channel.lastRequest?.params?.str("action"))
        assertEquals("r1", client.moveBotRequest("r1", null).id)
        assertEquals(JsonNull, channel.lastRequest?.params?.get("hostId"))
        assertEquals("r1", client.moveBotRequestToFront("r1").id)
        assertEquals("s-copy", client.copyBotWorkAsMySession("s1").session.id)

        val space = client.botSpaceList("b1")
        assertEquals(1, space.totalFileCount)
        val payload = "hello".toByteArray()
        val added = client.botSpaceAdd("b1", "spec.txt", payload)
        assertEquals("inbox/spec.txt", added.path)
        assertArrayEquals(payload, channel.lastRequest?.binaryUploads?.get("bytes"))

        assertEquals("b1", client.botWorkspaceList("b1", "notes").botId)
        assertEquals("hello", client.botWorkspaceRead("b1", "notes/a.md").content)
        assertEquals(3, client.botWorkspaceClean("b1"))
        assertTrue(client.botWorkspaceReveal("b1"))
        assertEquals(1, client.botMemoryProposals("b1").size)
        client.answerBotMemoryProposal("b1", "s1", "e1", remember = true)
        assertEquals("remember", channel.lastRequest?.params?.str("decision"))

        client.bindBotChannel("b1", "plugin:tg:bot", BotChannelBindingPatch(maxLevel = BotGrantLevel.FULL, clearProject = true))
        assertEquals("full", channel.lastRequest?.params?.obj("binding")?.str("maxLevel"))
        assertEquals(JsonNull, channel.lastRequest?.params?.obj("binding")?.get("project"))

        client.connectBotChannel("b1", "plugin:tg:bot", mapOf("token" to "123:abc"))
        client.disconnectBotChannel("b1", "plugin:tg:bot")
        client.unbindBotChannelOwner("b1", "plugin:tg:bot", "owner-1")
        client.answerBotChannelGroup("b1", "plugin:tg:bot", "chat-1", join = true)
        client.removeBotChannelGroup("b1", "plugin:tg:bot", "chat-1")
        client.answerBotChannelReply("b1", "rep-1", sendToChannel = true, text = "Edited")
        assertEquals("send", channel.lastRequest?.params?.str("action"))
        assertEquals("Edited", channel.lastRequest?.params?.str("text"))

        assertTrue(client.testBotChannel("plugin:tg:bot", botId = "b1").ok)
        assertEquals("b1", channel.lastRequest?.params?.str("botId"))
        assertEquals("654321", client.startBotChannelPairing("plugin:tg:bot", botId = "b1").code)
        assertEquals("b1", channel.lastRequest?.params?.str("botId"))

        assertEquals("sec-1", client.createBotWebhook("b1", BotWebhookInput(name = "CI", instruction = "Run")).secret)
        assertEquals("b1", client.updateBotWebhook("b1", "wh-1", BotWebhookInput(enabled = false)).id)
        assertEquals("sec-2", client.rotateBotWebhook("b1", "wh-1").secret)
        assertEquals("b1", client.removeBotWebhook("b1", "wh-1").id)

        val vault = client.sshVault()
        assertTrue(vault.enabled)
        assertEquals("root@10.0.0.1", vault.activeServers.single().endpoint)

        client.answerBotTargetAccess(
            sessionId = "s1",
            entryId = "e1",
            decision = BotTargetAccessDecision.ALLOW_PERMANENT,
            projectMode = BotHostProjectMode.SELECTED_PROJECTS,
            projectPaths = listOf("/repo"),
            level = BotGrantLevel.COMMANDS,
        )
        assertEquals("allow_permanent", channel.lastRequest?.params?.str("decision"))
        assertEquals("commands", channel.lastRequest?.params?.str("level"))

        client.answerBotSshAccess(
            sessionId = "s1",
            entryId = "e2",
            decision = BotSshAccessDecision.ALLOW_ONCE,
            level = BotSshGrantLevel.EXEC,
        )
        assertEquals("allow_once", channel.lastRequest?.params?.str("decision"))
        assertEquals("exec", channel.lastRequest?.params?.str("level"))
    }

    @Test
    fun `degrades legacy host unknown_method gracefully for sshVault, spaceList, memoryProposals, and workspace RPCs`() = runTest {
        val channel = FixtureChannel()
            .fail("sshVault.get", "unknown_method")
            .fail("bots.spaceList", "unknown_method")
            .fail("bots.workspaceList", "unknown_method")
            .fail("bots.workspaceClean", "unknown_method")
            .fail("bots.workspaceReveal", "unknown_method")
            .fail("bots.memoryProposals", "unknown_method")
        val client = HostClient(channel)

        assertEquals(SshVaultSnapshot.EMPTY, client.sshVault())
        assertEquals(0, client.botSpaceList("b1").totalFileCount)
        assertEquals(0, client.botWorkspaceClean("b1"))
        assertFalse(client.botWorkspaceReveal("b1"))
        assertTrue(client.botMemoryProposals("b1").isEmpty())
    }

    @Test
    fun `serializes BotWebhookAuthMode, defaults legacy webhooks to signature, validates authHeader, and clears authHeader`() {
        val legacyWebhook = ModelJson.decodeFromString<BotWebhook>(
            """{"id":"wh-legacy","name":"CI","instruction":"Check","maxLevel":"read"}""",
        )
        assertEquals(BotWebhookAuthMode.SIGNATURE, legacyWebhook.authMode)
        assertNull(legacyWebhook.authHeader)

        val tokenWebhook = ModelJson.decodeFromString<BotWebhook>(
            """{"id":"wh-tok","name":"Codeup","instruction":"Review","maxLevel":"write","authMode":"token","authHeader":"X-Codeup-Token"}""",
        )
        assertEquals(BotWebhookAuthMode.TOKEN, tokenWebhook.authMode)
        assertEquals("x-codeup-token", tokenWebhook.authHeader)
        assertEquals(tokenWebhook, ModelJson.decodeFromString<BotWebhook>(ModelJson.encodeToString(tokenWebhook)))

        val noneWebhook = ModelJson.decodeFromString<BotWebhook>(
            """{"id":"wh-none","name":"Ping","instruction":"Ack","authMode":"none"}""",
        )
        assertEquals(BotWebhookAuthMode.NONE, noneWebhook.authMode)
        assertNull(noneWebhook.authHeader)

        assertEquals("x-gitlab-token", cleanBotWebhookAuthHeader("  X-Gitlab-Token  "))
        assertNull(cleanBotWebhookAuthHeader("   "))
        assertNull(cleanBotWebhookAuthHeader("X Bad Header"))
        assertNull(cleanBotWebhookAuthHeader("X:Colon"))
        val max64 = "x-" + "a".repeat(BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS - 2)
        assertEquals(max64, cleanBotWebhookAuthHeader(max64))
        assertNull(cleanBotWebhookAuthHeader(max64 + "z"))
        assertTrue(isValidBotWebhookAuthHeaderInput(""))
        assertTrue(isValidBotWebhookAuthHeaderInput("X-Codeup-Token"))
        assertFalse(isValidBotWebhookAuthHeaderInput("bad header!"))

        val tokenInput = BotWebhookInput(
            name = "Codeup",
            authMode = BotWebhookAuthMode.TOKEN,
            authHeader = "x-codeup-token",
        ).toJsonObject()
        assertEquals("token", tokenInput.str("authMode"))
        assertEquals("x-codeup-token", tokenInput.str("authHeader"))

        val clearHeaderInput = BotWebhookInput(
            authMode = BotWebhookAuthMode.SIGNATURE,
            clearAuthHeader = true,
        ).toJsonObject()
        assertEquals("signature", clearHeaderInput.str("authMode"))
        assertEquals(JsonNull, clearHeaderInput["authHeader"])
    }

    @Test
    fun `round-trips BotGrant McpTool and preserves it across project and SSH grant mutations`() {
        val mcpWithTs = BotGrant.McpTool(server = "github", tool = "create_issue", grantedAt = 1730000000L)
        val mcpNoTs = BotGrant.McpTool(server = "linear", tool = "list_issues", grantedAt = null)
        assertEquals("github · create_issue", mcpWithTs.displayName)
        assertFalse(mcpWithTs.isPlaceGrant)
        assertFalse(mcpWithTs.isFullAccess)

        val encodedWithTs = ModelJson.encodeToString<BotGrant>(mcpWithTs)
        assertTrue(encodedWithTs.contains(""""kind":"mcp_tool""""))
        assertTrue(encodedWithTs.contains(""""grantedAt":1730000000"""))
        assertEquals(mcpWithTs, ModelJson.decodeFromString<BotGrant>(encodedWithTs))

        val encodedNoTs = ModelJson.encodeToString<BotGrant>(mcpNoTs)
        assertFalse(encodedNoTs.contains("grantedAt"))
        assertEquals(mcpNoTs, ModelJson.decodeFromString<BotGrant>(encodedNoTs))

        val project = BotGrant.Project(hostId = null, hostName = "Mac", path = "/repo", name = "repo", level = BotGrantLevel.READ)
        val ssh = BotGrant.Ssh(serverId = "srv-1", name = "prod", level = BotSshGrantLevel.READ)
        assertTrue(project.isPlaceGrant)
        assertFalse(ssh.isPlaceGrant)

        val initial = listOf<BotGrant>(project, ssh, mcpWithTs)
        val afterUpdate = BotGrant.updating(initial, project.withLevel(BotGrantLevel.COMMANDS))
        assertEquals(listOf(project.copy(level = BotGrantLevel.COMMANDS), ssh, mcpWithTs), afterUpdate)

        val afterMerge = BotGrant.merging(afterUpdate, listOf(BotGrant.Computer(hostId = "h2", hostName = "Linux", level = BotGrantLevel.WRITE)))
        assertTrue(mcpWithTs in afterMerge)
        assertEquals(4, afterMerge.size)

        val afterRemoveProject = BotGrant.removing(afterMerge, project.id)
        assertTrue(mcpWithTs in afterRemoveProject)
        assertFalse(afterRemoveProject.any { it.id == project.id })

        val afterRevokeMcp = BotGrant.removing(afterRemoveProject, mcpWithTs.id)
        assertFalse(afterRevokeMcp.any { it is BotGrant.McpTool })
        assertEquals(2, afterRevokeMcp.size)

        assertEquals("__kettu_allow_bot_mcp__", KETTU_ALLOW_BOT_MCP_OPTION_ID)
        assertEquals("__kettu_allow_session__", KETTU_ALLOW_SESSION_OPTION_ID)
    }

    @Test
    fun `decodes registerProjectOnly, promotedProject, Routine botId, and sends registerProject wire param`() = runTest {
        val registerOnly = ThreadEntry.fromJson(
            parseObj(
                """{"kind":"bot_target_access","id":"e-reg","botId":"b1","botName":"Dev","hostId":null,"hostName":"Mac","requestedProjectPath":"/Users/me/notes","requestedProjectName":"notes","requestedFolder":true,"registerProjectOnly":true,"level":"commands","expiresAt":999,"outcome":null}""",
            ),
        ) as ThreadEntry.BotTargetAccess
        assertTrue(registerOnly.entry.registerProjectOnly)
        assertEquals(true, registerOnly.entry.requestedFolder)
        assertTrue(registerOnly.toPendingRequest() is ThreadRequest.BotTargetAccess)

        val promoted = ThreadEntry.fromJson(
            parseObj(
                """{"kind":"bot_target_access","id":"e-reg-done","botId":"b1","hostName":"Mac","outcome":{"decision":"allow_permanent","projectMode":"selected_projects","projectPaths":["/Users/me/notes"],"level":"commands","promotedProject":true}}""",
            ),
        ) as ThreadEntry.BotTargetAccess
        assertNull(promoted.toPendingRequest())
        val outcome = promoted.entry.outcome as BotTargetAccessOutcome.Allowed
        assertTrue(outcome.promotedProject)
        assertTrue(outcome.permanent)

        val grantAsk = ModelJson.decodeFromString<BotGrantAsk>(
            """{"sessionId":"s1","entryId":"e-reg","projectName":"notes","hostName":"Mac","level":"commands","expiresAt":999,"registerProjectOnly":true}""",
        )
        assertTrue(grantAsk.registerProjectOnly)

        val routine = ModelJson.decodeFromString<Routine>(
            """{"id":"rt-1","name":"Daily triage","prompt":"Check issues","agentId":"claude-code","projectPath":"/repo","botId":"b1","trigger":{"kind":"schedule","schedule":{"kind":"cron","expression":"0 9 * * *"}},"scope":{"level":"read"},"enabled":true}""",
        )
        assertEquals("b1", routine.botId)

        val channel = FixtureChannel().respondOk("sessions.answerBotTargetAccess")
        val client = HostClient(channel)

        client.answerBotTargetAccess(
            sessionId = "s1",
            entryId = "e-reg",
            decision = BotTargetAccessDecision.ALLOW_PERMANENT,
            level = BotGrantLevel.COMMANDS,
            registerProject = true,
        )
        assertEquals(true, channel.lastRequest?.params?.bool("registerProject"))

        client.answerBotTargetAccess(
            sessionId = "s1",
            entryId = "e-reg",
            decision = BotTargetAccessDecision.ALLOW_ONCE,
            level = BotGrantLevel.READ,
            registerProject = false,
        )
        assertFalse("registerProject" in (channel.lastRequest?.params ?: emptyMap()))
    }

    @Test
    fun `a delivery its session went back to work on asks for nothing`() {
        val push = BotDeliveryStep(kind = BotDeliveryStepKind.PUSH, state = BotDeliveryStepState.TODO)
        val waiting = listOf(
            BotDelivery(summary = "Ready", reportedAt = 1.0),
            BotDelivery(summary = "Checks only", rule = "Run the checks", reportedAt = 1.0),
            BotDelivery(summary = "Stopped", rule = "Push", steps = listOf(push), stoppedAt = 2.0, reportedAt = 1.0),
            BotDelivery(
                summary = "Failed",
                rule = "Push",
                steps = listOf(push.copy(state = BotDeliveryStepState.FAILED)),
                reportedAt = 1.0,
            ),
        )
        fun asks(delivery: BotDelivery) = ThreadEntry.BotDelivery(
            BotDeliveryEntry(id = "d", botId = "b", requestId = "r", delivery = delivery),
        ).toPendingRequest() != null

        for (delivery in waiting) {
            assertTrue(delivery.waits && delivery.isPendingDecision && asks(delivery), delivery.summary)
            val passed = delivery.copy(passedAt = 3.0)
            assertTrue(passed.isPassed, delivery.summary)
            assertFalse(passed.waits || passed.isPendingDecision || passed.canHold || asks(passed), delivery.summary)
            // What the session reports next is a delivery of its own again.
            assertTrue(delivery.copy(reportedAt = 4.0).waits, delivery.summary)
        }
        val held = BotDelivery(rule = "Merge", steps = listOf(push), held = true, reportedAt = 1.0)
        assertTrue(held.isHeld && held.isPendingDecision)
        assertFalse(held.copy(passedAt = 3.0).run { isHeld || isPendingDecision })
        // Steps under way deliver it by themselves.
        assertFalse(BotDelivery(steps = listOf(push), reportedAt = 1.0).waits)
    }
}
