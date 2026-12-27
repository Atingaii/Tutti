package cn.sparkon.tutti.app

import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountClient
import sh.kettu.kit.account.AccountClientInfo
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.AccountProfile
import sh.kettu.kit.account.AccountService
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.account.AccountStore
import sh.kettu.kit.account.KettuAccount
import sh.kettu.kit.account.SignedInAccount
import sh.kettu.kit.remote.AccountComputer
import sh.kettu.kit.remote.AccountHost
import sh.kettu.kit.remote.Base64Url
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.KnownHostStore
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.OwnRelayEndpoint
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.SecretStore
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * End-to-end `:app` unit tests for Issue #485:
 * 1. Anonymous + self-hosted relay mode -> first sign-in with empty remote history preserves
 *    device name, self-hosted relay configs (URL/key/SPKI pin), and paired host aliases;
 * 2. Merging with non-empty remote account state preserves non-conflicting local entries safely;
 * 3. Transient KeyStore read errors never wipe or overwrite saved self-hosted relays;
 * 4. Sign-out and Account A <-> Account B switching keep strict account isolation.
 */
class AccountSignInStatePreservationTest {

    private class FaultInjectableSecretStore : SecretStore {
        private val map = ConcurrentHashMap<String, ByteArray>()
        @Volatile var failReadsForKey: ((String) -> Boolean)? = null

        override fun read(account: String): ByteArray? {
            if (failReadsForKey?.invoke(account) == true) {
                throw IOException("Simulated transient AndroidKeyStore read failure for $account")
            }
            return map[account]?.copyOf()
        }

        override fun add(secret: ByteArray, account: String): ByteArray {
            val prev = map.putIfAbsent(account, secret.copyOf())
            return (prev ?: secret).copyOf()
        }

        override fun write(secret: ByteArray, account: String) {
            map[account] = secret.copyOf()
        }

        override fun delete(account: String) {
            map.remove(account)
        }
    }

    @Test
    fun `anonymous mode with device name, self-hosted relays, and host aliases preserves all three on first sign-in`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-first-signin").toFile()
        try {
            val secrets = FaultInjectableSecretStore()
            val relayStore = OwnRelayDiscoveryStore(secrets)
            val hostStore = KnownHostStore(File(dir, "known_hosts.json"))

            val ownPin = Base64Url.encode(ByteArray(32) { 0x3f })
            val ownKey = "krk_0123456789abcdef4321"
            val ownUrl = "https://203.0.113.42:7443"
            val savedRelay = relayStore.addOrUpdate("$ownUrl#key=$ownKey&pin=$ownPin")
            assertTrue(savedRelay is SaveOwnRelayDiscoveryResult.Saved)

            val macKey = NoiseKeyPair.generate().publicKey
            val linuxKey = NoiseKeyPair.generate().publicKey
            val macHost = KnownHost(
                name = "MacMiniM4",
                publicKey = macKey,
                platform = "darwin",
                deviceName = "Kaison Pixel",
                relay = HostRelay(id = Relay.hostId(macKey), urls = emptyList(), own = OwnRelayEndpoint(ownUrl, ownPin)),
                accountId = null,
                displayName = "Desk Mac Mini",
            )
            val linuxHost = KnownHost(
                name = "localhost.localdomain",
                publicKey = linuxKey,
                platform = "linux",
                deviceName = "Kaison Pixel",
                relay = HostRelay(id = Relay.hostId(linuxKey), urls = emptyList(), own = OwnRelayEndpoint(ownUrl, ownPin)),
                accountId = null,
                displayName = "Prod Linux Daemon",
            )
            hostStore.save(macHost)
            hostStore.save(linuxHost)

            // Even if chosenDeviceName was unset (user named phone in post-pairing sheet),
            // inferDeviceNameForSignIn adopts the unanimous anonymous custom device name.
            val chosenDeviceName = PreSignInLocalState.inferDeviceNameForSignIn(
                chosenDeviceName = null,
                explicitlyReset = false,
                hosts = hostStore.hosts,
                defaultModel = "Pixel 10 Pro",
            )
            assertEquals("Kaison Pixel", chosenDeviceName)

            // Transition SignedOut -> SigningIn must NOT disrupt live self-hosted relay sessions.
            val midOAuth = PreSignInLocalState.evaluateAccountTransition(
                status = AccountStatus.SigningIn,
                lastSettledAccountId = null,
            )
            assertTrue(midOAuth.ignoreTransitional)
            assertFalse(midOAuth.notifyAccountChanged)
            assertNull(midOAuth.nextSettledAccountId)

            // First sign-in to Account A (empty remote client list / no prior cloud history).
            val patchedNames = CopyOnWriteArrayList<String>()
            val service = AccountService(
                baseUrl = "https://account.test",
                fetcher = AccountHttpFetcher { req ->
                    val body = req.body?.toString(Charsets.UTF_8).orEmpty()
                    when {
                        req.url.endsWith("/api/oauth/token") -> AccountHttpResponse(
                            statusCode = 200,
                            body = """{"access_token":"at_first","refresh_token":"rt_first","expires_in":900}""".toByteArray(),
                        )
                        req.url.endsWith("/api/v1/me") -> AccountHttpResponse(
                            statusCode = 200,
                            body = """{"account":{"id":"acct_A","email":"user@kettu.sh","name":"Kaison"},"subscription":{"status":"free"}}""".toByteArray(),
                        )
                        req.url.endsWith("/api/v1/me/clients/current") && req.method == "PATCH" -> {
                            val nameMatch = Regex(""""name"\s*:\s*"([^"]+)"""").find(body)?.groupValues?.get(1)
                            if (nameMatch != null) patchedNames.add(nameMatch)
                            AccountHttpResponse(
                                statusCode = 200,
                                body = """{"id":"cli_phone","name":"${nameMatch ?: "Android"}","kind":"android","current":true}""".toByteArray(),
                            )
                        }
                        else -> AccountHttpResponse(statusCode = 404, body = ByteArray(0))
                    }
                },
            )
            val account = KettuAccount(
                service = service,
                store = AccountStore(secrets),
                clientProvider = {
                    AccountClientInfo(
                        name = effectiveDeviceName(chosenDeviceName, deviceModel = "Pixel 10 Pro"),
                        os = "Android 17",
                        arch = "arm64-v8a",
                        version = "0.0.38",
                    )
                },
            )
            val signedInStatus = account.signIn { authUrl ->
                assertTrue(authUrl.contains("Kaison+Pixel") || authUrl.contains("Kaison%20Pixel"))
                val state = authUrl.substringAfter("state=").substringBefore('&')
                "cn.sparkon.tutti://callback?code=auth_code_1&state=$state"
            }
            assertTrue(signedInStatus is AccountStatus.SignedIn)

            val settled = PreSignInLocalState.evaluateAccountTransition(
                status = signedInStatus,
                lastSettledAccountId = midOAuth.nextSettledAccountId,
            )
            assertFalse(settled.ignoreTransitional)
            assertTrue(settled.notifyAccountChanged)
            assertTrue(settled.refreshLocalStateOnSignIn)
            assertEquals("acct_A", settled.nextSettledAccountId)

            account.syncClientMetadata()

            // 1. Device name preserved and synced to Kettu account.
            assertEquals(listOf("Kaison Pixel"), patchedNames)

            // 2. Self-hosted relay config (URL, access key, SPKI pin) preserved in the same vault.
            val restoredRelays = relayStore.readAllOrNull()
            assertNotNull(restoredRelays)
            assertEquals(1, restoredRelays!!.size)
            assertEquals(ownUrl, restoredRelays[0].url)
            assertEquals(ownKey, restoredRelays[0].key)
            assertEquals(ownPin, restoredRelays[0].pin)

            // 3. Previously paired hosts remain visible under Account A with custom aliases intact.
            val groups = hostStore.accountGroups("acct_A")
            assertEquals(listOf("Desk Mac Mini", "Prod Linux Daemon"), groups.current.map { it.effectiveName })
            assertTrue(groups.otherAccounts.isEmpty())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `merging with non-empty remote account state preserves non-conflicting local hosts, relays, and aliases`() {
        val dir = Files.createTempDirectory("kettu-merge-nonempty").toFile()
        try {
            val hostStore = KnownHostStore(File(dir, "known_hosts.json"))
            val ownPin = Base64Url.encode(ByteArray(32) { 0x71 })
            val ownUrl = "https://203.0.113.90:7443"
            val ownEndpoint = OwnRelayEndpoint(ownUrl, ownPin)

            val macKey = NoiseKeyPair.generate().publicKey
            val linuxKey = NoiseKeyPair.generate().publicKey
            val cloudLaptopKey = NoiseKeyPair.generate().publicKey

            // Pre-existing anonymous hosts with local custom aliases and self-hosted relay.
            val localMac = KnownHost(
                name = "MacMiniM4",
                publicKey = macKey,
                platform = "darwin",
                deviceName = "My Phone",
                relay = HostRelay(id = Relay.hostId(macKey), urls = emptyList(), own = ownEndpoint),
                accountId = null,
                displayName = "Home Mac Mini",
            )
            val localLinux = KnownHost(
                name = "localhost.localdomain",
                publicKey = linuxKey,
                platform = "linux",
                deviceName = "My Phone",
                relay = HostRelay(id = Relay.hostId(linuxKey), urls = emptyList(), own = ownEndpoint),
                accountId = null,
                displayName = "Edge Linux Node",
            )
            hostStore.save(localMac)
            hostStore.save(localLinux)

            // Account A brings a non-empty cloud host ("Work Laptop") and updates MacMiniM4's account binding.
            val mergedMac = KnownHost(
                name = "MacMiniM4",
                publicKey = macKey,
                platform = "darwin",
                relay = HostRelay(id = Relay.hostId(macKey), urls = listOf(Relay.MAIN)),
                accountId = "acct_A",
            ).preservingLocalStateFrom(localMac, preserveExistingOwnRelays = true)
            hostStore.save(mergedMac)

            val listedRemoteHosts = listOf(
                AccountHost(
                    relayId = Relay.hostId(macKey),
                    publicKey = macKey,
                    name = "MacMiniM4",
                    platform = "darwin",
                    relays = listOf(Relay.MAIN),
                ),
                AccountHost(
                    relayId = Relay.hostId(cloudLaptopKey),
                    publicKey = cloudLaptopKey,
                    name = "Work Laptop",
                    platform = "darwin",
                    relays = listOf(Relay.MAIN),
                ),
            )
            val remoteClients = listOf(
                AccountClient(
                    id = "c_mac",
                    kind = AccountClient.Kind.DESKTOP,
                    name = "MacMiniM4",
                    os = "macOS 15",
                    version = "0.1.86",
                    lastUsedAtMs = System.currentTimeMillis(),
                    current = false,
                ),
                AccountClient(
                    id = "c_laptop",
                    kind = AccountClient.Kind.DESKTOP,
                    name = "Work Laptop",
                    os = "macOS 15",
                    version = "0.1.86",
                    lastUsedAtMs = System.currentTimeMillis(),
                    current = false,
                ),
            )

            val mergedRows = AccountComputer.merge(
                listed = listedRemoteHosts,
                clients = remoteClients,
                known = hostStore.hosts,
                accountId = "acct_A",
            )
            // MacMiniM4 is recognized as already Added (no duplicate Connect entry), Work Laptop is Connectable.
            assertEquals(
                AccountComputer.State.Connect(listedRemoteHosts[1]),
                mergedRows.first { it.name == "Work Laptop" }.state,
            )
            assertEquals(
                AccountComputer.State.Added(localMac.id),
                mergedRows.first { it.name == "MacMiniM4" }.state,
            )

            // Local aliases and self-hosted relay endpoints are preserved for both Mac and Linux.
            val visible = hostStore.accountGroups("acct_A").current
            assertEquals(listOf("Home Mac Mini", "Edge Linux Node"), visible.map { it.effectiveName })
            assertEquals(ownEndpoint, hostStore.find(localMac.id)?.relay?.own)
            assertEquals(listOf(Relay.MAIN), hostStore.find(localMac.id)?.relay?.urls)
            assertEquals(ownEndpoint, hostStore.find(localLinux.id)?.relay?.own)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `OwnRelayDiscoveryStore never wipes or overwrites saved relays on transient KeyStore read failure`() {
        val secrets = FaultInjectableSecretStore()
        val store = OwnRelayDiscoveryStore(secrets)
        val pin1 = Base64Url.encode(ByteArray(32) { 0x1a })
        val pin2 = Base64Url.encode(ByteArray(32) { 0x2b })
        val key1 = "krk_0123456789abcdef1111"
        val key2 = "krk_0123456789abcdef2222"
        val key3 = "krk_0123456789abcdef3333"

        assertTrue(store.addOrUpdate("https://203.0.113.10:7443#key=$key1&pin=$pin1") is SaveOwnRelayDiscoveryResult.Saved)
        assertTrue(store.addOrUpdate("https://203.0.113.20:7443#key=$key2&pin=$pin2") is SaveOwnRelayDiscoveryResult.Saved)
        assertEquals(2, store.summariesOrNull()?.size)

        // 1. Transient failure reading index returns null (not emptyList) and blocks addOrUpdate from clobbering index.
        secrets.failReadsForKey = { it == OwnRelayDiscoveryStore.INDEX_ACCOUNT }
        assertNull(store.summariesOrNull())
        assertNull(store.readAllOrNull())
        assertEquals(
            SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.STORAGE_FAILED),
            store.addOrUpdate("https://203.0.113.30:7443#key=$key3"),
        )
        assertFalse(store.remove("https://203.0.113.10:7443"))

        // 2. Transient failure reading one entry falls back to validated non-sensitive index metadata in summariesOrNull.
        val secondEntryKey = OwnRelayDiscoveryStore.entryAccountKey(
            OwnRelayDiscoveryStore.entryIdFor("https://203.0.113.20:7443"),
        )
        secrets.failReadsForKey = { it == secondEntryKey }
        val degradedSummaries = store.summariesOrNull()
        assertNotNull(degradedSummaries)
        assertEquals(
            listOf("https://203.0.113.10:7443", "https://203.0.113.20:7443"),
            degradedSummaries!!.map { it.url },
        )
        assertEquals("2222", degradedSummaries[1].keyEnd)
        assertTrue(degradedSummaries[1].pinned)

        // 3. Once transient KeyStore error clears, both relays recover with full keys & SPKI pins intact.
        secrets.failReadsForKey = null
        val recovered = store.readAllOrNull()
        assertNotNull(recovered)
        assertEquals(2, recovered!!.size)
        assertEquals(key1, recovered[0].key)
        assertEquals(pin1, recovered[0].pin)
        assertEquals(key2, recovered[1].key)
        assertEquals(pin2, recovered[1].pin)
    }

    @Test
    fun `signing out and switching between Account A and Account B maintains strict account isolation`() {
        val dir = Files.createTempDirectory("kettu-account-isolation").toFile()
        try {
            val hostStore = KnownHostStore(File(dir, "known_hosts.json"))
            val ownHost = KnownHost(
                name = "localhost.localdomain",
                publicKey = NoiseKeyPair.generate().publicKey,
                deviceName = "Shared Phone",
                accountId = null,
                displayName = "Own Relay Linux",
            )
            val hostA = KnownHost(
                name = "Mac A",
                publicKey = NoiseKeyPair.generate().publicKey,
                deviceName = "Account A Secret Name",
                accountId = "acct_A",
                displayName = "Work Mac A",
            )
            val hostB = KnownHost(
                name = "Mac B",
                publicKey = NoiseKeyPair.generate().publicKey,
                deviceName = "Phone B",
                accountId = "acct_B",
                displayName = "Personal Mac B",
            )
            hostStore.save(ownHost)
            hostStore.save(hostA)
            hostStore.save(hostB)

            // Signed in as Account A: sees local/own host + Account A; Account B strictly folded away.
            val groupsA = hostStore.accountGroups("acct_A")
            assertEquals(listOf("Own Relay Linux", "Work Mac A"), groupsA.current.map { it.effectiveName })
            assertEquals(setOf("acct_B"), groupsA.otherAccounts.keys)

            // Sign out Account A -> SignedOut: unsigned phone keeps all paired hosts visible so
            // hosts reachable over LAN or self-hosted relay do not disappear when desktop signs in.
            val signOutAction = PreSignInLocalState.evaluateAccountTransition(
                status = AccountStatus.PlainSignedOut,
                lastSettledAccountId = "acct_A",
            )
            assertTrue(signOutAction.notifyAccountChanged)
            assertFalse(signOutAction.refreshLocalStateOnSignIn)
            assertNull(signOutAction.nextSettledAccountId)

            val groupsSignedOut = hostStore.accountGroups(null)
            assertEquals(
                listOf("Own Relay Linux", "Work Mac A", "Personal Mac B"),
                groupsSignedOut.current.map { it.effectiveName },
            )
            assertTrue(groupsSignedOut.otherAccounts.isEmpty())

            // Sign in as Account B: Account A remains strictly isolated in otherAccounts.
            val accountBStatus = AccountStatus.SignedIn(
                SignedInAccount(
                    profile = AccountProfile(id = "acct_B", email = "b@kettu.sh", name = "User B"),
                    subscription = "active",
                ),
            )
            val switchToB = PreSignInLocalState.evaluateAccountTransition(
                status = accountBStatus,
                lastSettledAccountId = signOutAction.nextSettledAccountId,
            )
            assertTrue(switchToB.notifyAccountChanged)
            assertTrue(switchToB.refreshLocalStateOnSignIn)
            assertEquals("acct_B", switchToB.nextSettledAccountId)

            val groupsB = hostStore.accountGroups("acct_B")
            assertEquals(listOf("Own Relay Linux", "Personal Mac B"), groupsB.current.map { it.effectiveName })
            assertEquals(setOf("acct_A"), groupsB.otherAccounts.keys)
            assertEquals(listOf("Work Mac A"), groupsB.otherAccounts["acct_A"]?.map { it.effectiveName })

            // Pre-sign-in device name inference NEVER leaks Account A's host deviceName into Account B.
            val onlyAccountAHosts = listOf(hostA)
            assertNull(
                PreSignInLocalState.inferDeviceNameForSignIn(
                    chosenDeviceName = null,
                    explicitlyReset = false,
                    hosts = onlyAccountAHosts,
                    defaultModel = "Pixel 10",
                ),
            )

            // Explicit reset to default is honored and never overridden by anonymous host names.
            assertNull(
                PreSignInLocalState.inferDeviceNameForSignIn(
                    chosenDeviceName = null,
                    explicitlyReset = true,
                    hosts = listOf(ownHost),
                    defaultModel = "Pixel 10",
                ),
            )

            // Adopter sets chosenDeviceName when unset, never clobbers an existing chosenDeviceName.
            assertEquals(
                "Pocket Pixel",
                PreSignInLocalState.resolveAdoptedDeviceName(
                    currentChosen = null,
                    renamedTo = "  Pocket Pixel ",
                    defaultModel = "Pixel 10",
                ),
            )
            assertNull(
                PreSignInLocalState.resolveAdoptedDeviceName(
                    currentChosen = "Existing Phone",
                    renamedTo = "Pocket Pixel",
                    defaultModel = "Pixel 10",
                ),
            )
            assertNull(
                PreSignInLocalState.resolveAdoptedDeviceName(
                    currentChosen = null,
                    renamedTo = "Pixel 10",
                    defaultModel = "Pixel 10",
                ),
            )
        } finally {
            dir.deleteRecursively()
        }
    }
}
