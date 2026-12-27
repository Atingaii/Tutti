package cn.sparkon.tutti.app

import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.hosts.describeAccountPairFailure
import cn.sparkon.tutti.ui.hosts.describeOwnRelayDiscoveryInputError
import cn.sparkon.tutti.ui.hosts.describeOwnRelayHostsProblem
import cn.sparkon.tutti.ui.hosts.filterUndiscoveredOwnRelayHosts
import cn.sparkon.tutti.ui.hosts.formatOwnRelayDiscoverySummary
import cn.sparkon.tutti.ui.hosts.resolveHostDiscoverableStatus
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.remote.AccountHost
import sh.kettu.kit.remote.AccountPairingFailure
import sh.kettu.kit.remote.Base64Url
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.KnownHostStore
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.OwnRelayEndpoint
import sh.kettu.kit.remote.OwnRelayHosts
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayPolicy
import sh.kettu.kit.remote.RelayRoutingMode
import sh.kettu.kit.remote.SecretStore
import java.io.File
import java.nio.file.Files

/**
 * 自建中继免账号发现与 discoverable 展示逻辑的 `:app` 单元测试：
 * - [OwnRelayDiscoveryStore] 加密存取、脱敏摘要、清除与输入校验；
 * - [OfflineRelayAutoHeal] 拒绝自建中继条目防污染；
 * - 自建中继发现过滤、双语文案与主机远程访问页 discoverable 多模式展示。
 */
class OwnRelayDiscoveryAppTest {

    private val previousLocale = KettuStrings.currentLocale

    @AfterEach
    fun restoreLocale() {
        KettuStrings.currentLocale = previousLocale
    }

    private class InMemorySecretStore(
        private val failWrite: Boolean = false,
    ) : SecretStore {
        private val map = LinkedHashMap<String, ByteArray>()

        override fun read(account: String): ByteArray? = map[account]?.copyOf()

        override fun add(secret: ByteArray, account: String): ByteArray {
            val existing = map[account]
            if (existing != null) return existing.copyOf()
            write(secret, account)
            return secret.copyOf()
        }

        override fun write(secret: ByteArray, account: String) {
            if (failWrite) throw IllegalStateException("simulated keystore failure")
            map[account] = secret.copyOf()
        }

        override fun delete(account: String) {
            map.remove(account)
        }

        fun keys(): Set<String> = map.keys.toSet()
    }

    @Test
    fun `OwnRelayDiscoveryStore 加密存取脱敏摘要与输入边界校验`() {
        val secrets = InMemorySecretStore()
        val store = OwnRelayDiscoveryStore(secrets)
        val pin = Base64Url.encode(ByteArray(32) { 0x3a })
        val key = "krk_0123456789abcdef9876"

        assertNull(store.read())
        assertNull(store.summary())

        // 1. 拒绝官方域名、非回环明文 HTTP、缺失密钥、非 HTTPS 带 Pin、空/非法输入
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_LINK),
            store.save("   "),
        )
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.KETTU_DOMAIN),
            store.save("https://relay.kettu.sh#key=$key"),
        )
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INSECURE_HTTP),
            store.save("http://203.0.113.10:7443#key=$key"),
        )
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.MISSING_KEY),
            store.save("https://relay.example.com"),
        )
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_PIN),
            store.save("http://127.0.0.1:7443#key=$key&pin=$pin"),
        )
        assertNull(store.read(), "失败保存不得写入任何配置")

        // 2. 成功保存带 Pin 的 HTTPS 自建中继链接，摘要仅暴露末 4 位密钥尾号
        val saved = store.save("https://203.0.113.10:7443/#key=$key&pin=$pin")
        assertTrue(saved is SaveOwnRelayDiscoveryResult.Saved)
        val summary = (saved as SaveOwnRelayDiscoveryResult.Saved).summary
        assertEquals("https://203.0.113.10:7443", summary.url)
        assertEquals("203.0.113.10:7443", summary.displayName)
        assertTrue(summary.pinned)
        assertEquals("9876", summary.keyEnd)
        assertFalse(summary.toString().contains(key), "UI 摘要绝不可包含完整访问密钥")

        val restored = store.read()
        assertNotNull(restored)
        assertEquals("https://203.0.113.10:7443", restored!!.url)
        assertEquals(key, restored.key)
        assertEquals(pin, restored.pin)
        assertEquals(summary, store.summary())

        // 3. 允许本机回环明文 HTTP（无 Pin）覆盖保存
        val loopbackSaved = store.save("http://127.0.0.1:8787#key=$key") as SaveOwnRelayDiscoveryResult.Saved
        assertEquals("http://127.0.0.1:8787", loopbackSaved.summary.url)
        assertFalse(loopbackSaved.summary.pinned)

        // 4. 清除后读取与摘要均返回 null
        store.clear()
        assertNull(store.read())
        assertNull(store.summary())

        // 5. 存储异常返回 STORAGE_FAILED
        val failingStore = OwnRelayDiscoveryStore(InMemorySecretStore(failWrite = true))
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.STORAGE_FAILED),
            failingStore.save("https://relay.example.com#key=$key"),
        )
    }

    @Test
    fun `OfflineRelayAutoHeal 严禁处理自建中继发现结果`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-own-heal-guard").toFile()
        val storeFile = File(dir, "known_hosts.json")
        try {
            val store = KnownHostStore(storeFile)
            val hostKey = NoiseKeyPair.generate().publicKey
            val relayId = Relay.hostId(hostKey)
            val existing = KnownHost(
                name = "OfflineBox",
                publicKey = hostKey,
                relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
            )
            store.save(existing)

            var handleInvoked = false
            val ownDiscovered = AccountHost(
                relayId = relayId,
                publicKey = hostKey,
                name = "OfflineBox",
                platform = "linux",
                relays = listOf("https://own.example.com:7443"),
                ownRelay = OwnRelayEndpoint(url = "https://own.example.com:7443"),
            )
            val healed = OfflineRelayAutoHeal.heal(
                discovered = listOf(ownDiscovered),
                knownHostStore = store,
                regions = null,
                channelFor = {
                    object : OfflineRelayAutoHeal.ChannelHandle {
                        override val isOnline: Boolean = false
                        override fun healOfflineRelay(relay: HostRelay, lastRelay: String?): Boolean {
                            handleInvoked = true
                            return true
                        }
                    }
                },
            )
            assertTrue(healed.isEmpty())
            assertFalse(handleInvoked)
            assertEquals(existing.relay, store.hosts.single().relay)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `filterUndiscoveredOwnRelayHosts 按公钥与 relayId 过滤已配对主机`() {
        val pairedKey1 = NoiseKeyPair.generate().publicKey
        val pairedKey2 = NoiseKeyPair.generate().publicKey
        val freshKey = NoiseKeyPair.generate().publicKey
        val pairedHost1 = KnownHost(name = "Mac1", publicKey = pairedKey1)
        val pairedHost2 = KnownHost(
            name = "Linux2",
            publicKey = pairedKey2,
            relay = HostRelay(id = "relay-id-paired-2", urls = emptyList(), own = OwnRelayEndpoint("https://r.example")),
        )
        val own = OwnRelayEndpoint("https://r.example")
        val listed = listOf(
            AccountHost("relay-other", pairedKey1, "Mac1", "darwin", listOf(own.url), ownRelay = own),
            AccountHost("relay-id-paired-2", NoiseKeyPair.generate().publicKey, "Linux2", "linux", listOf(own.url), ownRelay = own),
            AccountHost(Relay.hostId(freshKey), freshKey, "Server3", "linux", listOf(own.url), ownRelay = own),
        )
        val filtered = filterUndiscoveredOwnRelayHosts(
            hosts = listed,
            pairedHostIds = setOf(pairedHost1.id, pairedHost2.id),
            pairedRelayIds = setOfNotNull(pairedHost1.relay?.id, pairedHost2.relay?.id),
        )
        assertEquals(listOf("Server3"), filtered.map { it.name })
    }

    @Test
    fun `自建中继发现文案与主机 discoverable 多模式展示在中英文下准确渲染`() {
        val own = OwnRelayEndpoint(url = "https://relay.example.com:7443")

        // 英文校验
        KettuStrings.currentLocale = "en"
        assertEquals(
            "Couldn't reach DevBox through relay.example.com:7443.",
            describeAccountPairFailure("DevBox", AccountPairingFailure.UNREACHABLE, ownRelay = own),
        )
        assertEquals(
            "Couldn't reach DevBox through the Tutti relay.",
            describeAccountPairFailure("DevBox", AccountPairingFailure.HOST_OFFLINE, ownRelay = null),
        )
        assertEquals(
            "••••9876 · Pinned",
            formatOwnRelayDiscoverySummary(OwnRelayDiscoverySummary("https://r.example", pinned = true, keyEnd = "9876")),
        )
        assertEquals(
            "••••9876",
            formatOwnRelayDiscoverySummary(OwnRelayDiscoverySummary("https://r.example", pinned = false, keyEnd = "9876")),
        )

        // 主机远程访问页 discoverable 多模式（双中继 & 旧单中继）
        val dualBoth = resolveHostDiscoverableStatus(
            isDualRelay = true,
            supportsOwnRelay = true,
            officialOn = true,
            ownOn = true,
            currentChoice = HostSettings.RelayChoice.KETTU,
        )
        assertTrue(dualBoth.canDiscover)
        assertEquals("Discoverable on relays", dualBoth.title)
        assertFalse(dualBoth.subtitle.contains("Only with the Tutti relay"))

        val dualOwnOnly = resolveHostDiscoverableStatus(
            isDualRelay = true,
            supportsOwnRelay = true,
            officialOn = false,
            ownOn = true,
            currentChoice = HostSettings.RelayChoice.OWN,
        )
        assertTrue(dualOwnOnly.canDiscover)
        assertEquals("Discoverable on your relay", dualOwnOnly.title)

        val dualNone = resolveHostDiscoverableStatus(
            isDualRelay = true,
            supportsOwnRelay = true,
            officialOn = false,
            ownOn = false,
            currentChoice = HostSettings.RelayChoice.OFF,
        )
        assertFalse(dualNone.canDiscover)
        assertFalse(dualNone.subtitle.contains("Only with the Tutti relay"))

        val legacyOwn = resolveHostDiscoverableStatus(
            isDualRelay = false,
            supportsOwnRelay = true,
            officialOn = false,
            ownOn = true,
            currentChoice = HostSettings.RelayChoice.OWN,
        )
        assertTrue(legacyOwn.canDiscover)
        assertEquals("Discoverable on your relay", legacyOwn.title)

        val legacyOff = resolveHostDiscoverableStatus(
            isDualRelay = false,
            supportsOwnRelay = true,
            officialOn = false,
            ownOn = false,
            currentChoice = HostSettings.RelayChoice.OFF,
        )
        assertFalse(legacyOff.canDiscover)

        // 简体中文校验：所有新增文案与占位符替换均无残留 `%`
        KettuStrings.currentLocale = "zh-CN"
        val zhFail = describeAccountPairFailure("DevBox", AccountPairingFailure.UNREACHABLE, ownRelay = own)
        assertEquals("无法经 relay.example.com:7443 连接到 DevBox。", zhFail)
        assertFalse(zhFail.contains("%"))

        for (err in OwnRelayDiscoveryInputError.entries) {
            val text = describeOwnRelayDiscoveryInputError(err)
            assertTrue(text.isNotBlank())
            assertFalse(text.contains("%"))
        }
        assertNotNull(describeOwnRelayHostsProblem(OwnRelayHosts.KeyRefused))
        assertNotNull(describeOwnRelayHostsProblem(OwnRelayHosts.Unsupported))
        assertNotNull(describeOwnRelayHostsProblem(OwnRelayHosts.Unreachable))
        assertNull(describeOwnRelayHostsProblem(OwnRelayHosts.Listed(emptyList())))

        val zhOwnOnly = resolveHostDiscoverableStatus(
            isDualRelay = true,
            supportsOwnRelay = true,
            officialOn = false,
            ownOn = true,
            currentChoice = HostSettings.RelayChoice.OWN,
        )
        assertEquals("可通过自建中继发现", zhOwnOnly.title)
    }

    @Test
    fun `OwnRelayDiscoveryStore supports 0 to 8 isolated entries, migrates legacy storage, and enforces limit`() {
        val secrets = InMemorySecretStore()
        val store = OwnRelayDiscoveryStore(secrets)

        // Legacy single-key payload is automatically migrated on readAll/summaries.
        secrets.write(
            """{"url":"https://legacy.example.com","key":"krk_legacy_secret_9999"}""".toByteArray(Charsets.UTF_8),
            OwnRelayDiscoveryStore.SECRET_ACCOUNT,
        )
        val migrated = store.readAll()
        assertEquals(1, migrated.size)
        assertEquals("https://legacy.example.com", migrated[0].url)
        assertEquals("krk_legacy_secret_9999", migrated[0].key)
        assertNull(secrets.read(OwnRelayDiscoveryStore.SECRET_ACCOUNT), "Legacy single key should be deleted after migration")

        // Verify the non-sensitive index never contains any plaintext access key.
        val indexPayload = secrets.read(OwnRelayDiscoveryStore.INDEX_ACCOUNT)?.toString(Charsets.UTF_8).orEmpty()
        assertFalse(indexPayload.contains("krk_legacy_secret_9999"), "Access key must never appear in index")

        // Add up to 8 distinct own relays; each secret stored under its own key.
        for (i in 2..8) {
            val res = store.addOrUpdate("https://r$i.example.com#key=krk_secret_token_$i")
            assertTrue(res is SaveOwnRelayDiscoveryResult.Saved, "Entry $i should succeed")
        }
        assertEquals(8, store.summaries().size)

        // 9th distinct URL hits LIMIT_REACHED.
        val overLimit = store.addOrUpdate("https://r9.example.com#key=krk_secret_token_9")
        assertEquals(SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.LIMIT_REACHED), overLimit)

        // Updating an existing URL in place still succeeds at limit.
        val updated = store.addOrUpdate("https://r2.example.com#key=krk_rotated_2222")
        assertTrue(updated is SaveOwnRelayDiscoveryResult.Saved)
        assertEquals("krk_rotated_2222", store.readAll().first { it.url == "https://r2.example.com" }.key)

        // Removing a single entry deletes its secret without touching other relays.
        val r2Id = store.summaries().first { it.url == "https://r2.example.com" }.id
        assertTrue(store.remove(r2Id))
        assertEquals(7, store.summaries().size)
        assertNull(secrets.read(OwnRelayDiscoveryStore.entryAccountKey(r2Id)))

        // Clear removes every secret entry and the index.
        store.clear()
        assertTrue(store.summaries().isEmpty())
        assertTrue(secrets.keys().isEmpty())
    }

    @Test
    fun `OfflineRelayAutoHeal preserves multi-relay owns, groups, and policy`() {
        val pubKey = ByteArray(32) { 0x42 }
        val relayId = Relay.hostId(pubKey)
        val own1 = OwnRelayEndpoint(url = "https://a.example.com", id = "own_a", name = "A")
        val own2 = OwnRelayEndpoint(url = "https://b.example.com", id = "own_b", name = "B")
        val existing = HostRelay(
            id = relayId,
            urls = listOf(Relay.MAIN),
            own = own1,
            owns = listOf(own1, own2),
            groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
            policy = RelayPolicy(mode = RelayRoutingMode.PRIORITY, order = listOf("own_a", "official", "own_b", "community")),
        )
        val discovered = AccountHost(
            relayId = relayId,
            publicKey = pubKey,
            name = "Workstation",
            platform = "darwin",
            relays = listOf("https://sg.relay.kettu.sh", Relay.MAIN),
        )
        val (merged, _) = OfflineRelayAutoHeal.mergeRelay(
            existing = existing,
            discovered = discovered,
        )
        assertEquals(listOf(own1, own2), merged.owns)
        assertEquals(listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), merged.groups)
        assertEquals(existing.policy, merged.policy)
        assertTrue(merged.urls.contains("https://sg.relay.kettu.sh"))
    }
}
