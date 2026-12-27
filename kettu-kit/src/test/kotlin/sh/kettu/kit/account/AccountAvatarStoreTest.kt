package sh.kettu.kit.account

import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

class AccountAvatarStoreTest {

    private val pngV1 = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x01, 0x02, 0x03, 0x04,
    )

    private val pngV2 = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x09, 0x08, 0x07, 0x06,
    )

    private val googleAvatarUrl = "https://lh3.googleusercontent.com/a/ACg8ocTestGoogleAvatar=s96-c"

    @Test
    fun `durable cached Google avatar survives 48h expiry, restart, and remote 429 or offline failures`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var now = 1_700_000_000_000L
        val scope1 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val initialFetches = AtomicInteger(0)
        try {
            val store1 = AccountAvatarStore(
                folder = tempDir,
                nowMs = { now },
                scope = scope1,
                fetch = { _, _, _ ->
                    initialFetches.incrementAndGet()
                    AccountAvatarFetchResult.Updated(
                        bytes = pngV1,
                        etag = "\"etag-v1\"",
                        lastModified = "Mon, 01 Dec 2026 00:00:00 GMT",
                    )
                },
            )
            store1.syncActiveUrl(googleAvatarUrl)
            val loadedDay0 = store1.load(googleAvatarUrl)
            assertArrayEquals(pngV1, loadedDay0)
            assertEquals(1, initialFetches.get())
        } finally {
            scope1.cancel()
        }

        // Simulate 48 hours passing and a cold app restart where Google CDN returns 429 / offline.
        now += 48L * 60L * 60L * 1000L
        val revalidationCompleted = CompletableDeferred<Unit>()
        val scope2 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val seenEtags = CopyOnWriteArrayList<String?>()
        val seenLastModified = CopyOnWriteArrayList<String?>()
        try {
            val store2 = AccountAvatarStore(
                folder = tempDir,
                nowMs = { now },
                scope = scope2,
                fetch = { _, etag, lastModified ->
                    seenEtags.add(etag)
                    seenLastModified.add(lastModified)
                    revalidationCompleted.complete(Unit)
                    AccountAvatarFetchResult.Failed(statusCode = 429, retryAfterMs = 60_000L)
                },
            )
            store2.syncActiveUrl(googleAvatarUrl)
            // Must immediately return durable cached bytes without falling back to placeholder.
            val loadedDay2 = store2.load(googleAvatarUrl)
            assertArrayEquals(pngV1, loadedDay2)
            revalidationCompleted.await()
            delay(60L)
            assertEquals(listOf("\"etag-v1\""), seenEtags)
            assertEquals(listOf("Mon, 01 Dec 2026 00:00:00 GMT"), seenLastModified)
            // Explicit refresh failing with 403/offline must ALSO preserve the durable avatar.
            assertArrayEquals(pngV1, store2.refresh(googleAvatarUrl))
        } finally {
            scope2.cancel()
        }

        // A third cold restart after failed revalidation still reads the intact durable image.
        val scope3 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val store3 = AccountAvatarStore(
                folder = tempDir,
                nowMs = { now + 60_000L },
                scope = scope3,
                fetch = { _, _, _ -> AccountAvatarFetchResult.Failed(statusCode = 403) },
            )
            store3.syncActiveUrl(googleAvatarUrl)
            assertArrayEquals(pngV1, store3.load(googleAvatarUrl))
        } finally {
            scope3.cancel()
        }
    }

    @Test
    fun `stale-while-revalidate handles 304 Not Modified and 200 updated image bytes`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var now = 1_700_000_000_000L
        var nextResult: AccountAvatarFetchResult = AccountAvatarFetchResult.Updated(
            bytes = pngV1,
            etag = "\"v1\"",
        )
        val fetchCount = AtomicInteger(0)
        val updates = CopyOnWriteArrayList<Pair<String, ByteArray>>()
        val fetchDone = mutableListOf<CompletableDeferred<Unit>>()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                nowMs = { now },
                scope = scope,
                fetch = { _, _, _ ->
                    fetchCount.incrementAndGet()
                    val res = nextResult
                    fetchDone.lastOrNull()?.complete(Unit)
                    res
                },
            )
            store.setUpdateListener { url, bytes -> updates.add(url to bytes) }
            assertArrayEquals(pngV1, store.load(googleAvatarUrl))
            assertEquals(1, fetchCount.get())
            assertEquals(1, updates.size)

            // Still fresh after 12 hours -> zero network calls.
            now += 12L * 60L * 60L * 1000L
            assertArrayEquals(pngV1, store.load(googleAvatarUrl))
            delay(40L)
            assertEquals(1, fetchCount.get())

            // Past 24 hours -> serves v1 immediately and sends conditional revalidation -> 304 bumps freshness.
            now += 13L * 60L * 60L * 1000L
            nextResult = AccountAvatarFetchResult.NotModified(etag = "\"v1\"")
            val gate304 = CompletableDeferred<Unit>()
            fetchDone.add(gate304)
            assertArrayEquals(pngV1, store.load(googleAvatarUrl))
            gate304.await()
            delay(60L)
            assertEquals(2, fetchCount.get())
            assertEquals(1, updates.size) // No redundant update notification on 304.

            // Fresh again right after 304 -> zero network calls.
            now += 60L * 60L * 1000L
            assertArrayEquals(pngV1, store.load(googleAvatarUrl))
            delay(40L)
            assertEquals(2, fetchCount.get())

            // Past 24 hours again -> server returns new photo v2 -> updates disk, memory, and notifies listener.
            now += 25L * 60L * 60L * 1000L
            nextResult = AccountAvatarFetchResult.Updated(bytes = pngV2, etag = "\"v2\"")
            val gate200 = CompletableDeferred<Unit>()
            fetchDone.add(gate200)
            // Stale-while-revalidate returns v1 immediately while v2 downloads in background.
            assertArrayEquals(pngV1, store.load(googleAvatarUrl))
            gate200.await()
            val deadline = System.nanoTime() + 2_000_000_000L
            while (updates.size < 2 && System.nanoTime() < deadline) {
                delay(10L)
            }
            assertEquals(3, fetchCount.get())
            assertEquals(2, updates.size)
            assertArrayEquals(pngV2, updates.last().second)
            assertArrayEquals(pngV2, store.peekCached(googleAvatarUrl))
            assertArrayEquals(pngV2, store.load(googleAvatarUrl))
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `corrupted or empty disk cache file self-heals by deleting and refetching`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val key = AccountAvatarStore.storageKey(googleAvatarUrl)
        val imgFile = File(tempDir, "$key.img")
        val metaFile = File(tempDir, "$key.meta.json")
        imgFile.writeBytes("<html>captive portal</html>".toByteArray())
        metaFile.writeText("""{"url":"$googleAvatarUrl","checkedAtMs":9999999999999}""")

        val fetches = AtomicInteger(0)
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                scope = scope,
                fetch = { _, _, _ ->
                    fetches.incrementAndGet()
                    AccountAvatarFetchResult.Updated(bytes = pngV1)
                },
            )
            val recovered = store.load(googleAvatarUrl)
            assertArrayEquals(pngV1, recovered)
            assertEquals(1, fetches.get())
            assertArrayEquals(pngV1, imgFile.readBytes())
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `transient failures never poison disk cache and recover via backoff, resetRetryState, or restart`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var now = 1_700_000_000_000L
        var shouldSucceed = false
        val fetches = AtomicInteger(0)
        val scope1 = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        try {
            val store1 = AccountAvatarStore(
                folder = tempDir,
                retryBaseMs = 30_000L,
                nowMs = { now },
                scope = scope1,
                fetch = { _, _, _ ->
                    fetches.incrementAndGet()
                    if (shouldSucceed) {
                        AccountAvatarFetchResult.Updated(bytes = pngV1)
                    } else {
                        AccountAvatarFetchResult.Failed(statusCode = 429, retryAfterMs = 45_000L)
                    }
                },
            )

            // Initial failure returns null and leaves zero negative cache files on disk.
            assertNull(store1.load(googleAvatarUrl))
            assertEquals(1, fetches.get())
            assertEquals(0, tempDir.listFiles()?.size ?: 0)

            // Within Retry-After (45s) backoff -> does not hammer remote server.
            now += 20_000L
            assertNull(store1.load(googleAvatarUrl))
            assertEquals(1, fetches.get())

            // Resetting retry state (e.g. network recovery / foreground) immediately allows recovery.
            shouldSucceed = true
            store1.resetRetryState(cancelInFlight = false)
            assertArrayEquals(pngV1, store1.load(googleAvatarUrl))
            assertEquals(2, fetches.get())
        } finally {
            scope1.cancel()
        }

        // Also verify cold restart recovers immediately after an initial 404/network failure without waiting.
        val emptyDir = File(tempDir, "restart-check").apply { mkdirs() }
        val scopeA = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val storeA = AccountAvatarStore(
                folder = emptyDir,
                nowMs = { now },
                scope = scopeA,
                fetch = { _, _, _ -> AccountAvatarFetchResult.Failed(statusCode = 404) },
            )
            assertNull(storeA.load(googleAvatarUrl))
            assertEquals(0, emptyDir.listFiles()?.size ?: 0)
        } finally {
            scopeA.cancel()
        }
        val scopeB = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val storeB = AccountAvatarStore(
                folder = emptyDir,
                nowMs = { now + 1_000L },
                scope = scopeB,
                fetch = { _, _, _ -> AccountAvatarFetchResult.Updated(bytes = pngV2) },
            )
            assertArrayEquals(pngV2, storeB.load(googleAvatarUrl))
        } finally {
            scopeB.cancel()
        }
    }

    @Test
    fun `concurrent loads deduplicate single-flight and resetRetryState cancels stalled fetches`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val fetches = AtomicInteger(0)
        val firstStarted = CompletableDeferred<Unit>()
        val releaseFirst = CompletableDeferred<Unit>()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                scope = scope,
                fetch = { _, _, _ ->
                    val n = fetches.incrementAndGet()
                    if (n == 1) {
                        firstStarted.complete(Unit)
                        releaseFirst.await()
                        AccountAvatarFetchResult.Updated(bytes = pngV1)
                    } else {
                        AccountAvatarFetchResult.Updated(bytes = pngV2)
                    }
                },
            )

            // 6 concurrent callers share one single-flight request.
            val jobs = (1..6).map { async { store.load(googleAvatarUrl) } }
            firstStarted.await()
            assertEquals(1, fetches.get())
            releaseFirst.complete(Unit)
            val results = jobs.awaitAll()
            assertTrue(results.all { it != null && it.contentEquals(pngV1) })
            assertEquals(1, fetches.get())
        } finally {
            scope.cancel()
        }

        // Verify resetRetryState(cancelInFlight = true) aborts a hung request and starts fresh.
        val dir2 = File(tempDir, "cancel-hung").apply { mkdirs() }
        val hungStarted = CompletableDeferred<Unit>()
        val hungCalls = AtomicInteger(0)
        val scope2 = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            val store2 = AccountAvatarStore(
                folder = dir2,
                scope = scope2,
                fetch = { _, _, _ ->
                    val n = hungCalls.incrementAndGet()
                    if (n == 1) {
                        hungStarted.complete(Unit)
                        CompletableDeferred<AccountAvatarFetchResult>().await()
                    } else {
                        AccountAvatarFetchResult.Updated(bytes = pngV2)
                    }
                },
            )
            val hungJob = async { store2.load(googleAvatarUrl) }
            hungStarted.await()
            store2.resetRetryState(cancelInFlight = true)
            assertArrayEquals(pngV2, store2.load(googleAvatarUrl))
            assertEquals(2, hungCalls.get())
            hungJob.cancel()
        } finally {
            scope2.cancel()
        }
    }

    @Test
    fun `syncActiveUrl prunes old files on switch or sign-out and discards racing stale fetches`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val urlA = "https://lh3.googleusercontent.com/a/account-a=s96-c"
        val urlB = "https://www.kettu.test/api/v1/avatars/b.webp"
        val fetchAStarted = CompletableDeferred<Unit>()
        val releaseFetchA = CompletableDeferred<Unit>()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                scope = scope,
                fetch = { url, _, _ ->
                    if (url == urlA) {
                        fetchAStarted.complete(Unit)
                        releaseFetchA.await()
                        AccountAvatarFetchResult.Updated(bytes = pngV1)
                    } else {
                        AccountAvatarFetchResult.Updated(bytes = pngV2)
                    }
                },
            )
            store.syncActiveUrl(urlA)
            val jobA = async { store.load(urlA) }
            fetchAStarted.await()

            // Switch active avatar to urlB while urlA is still in flight.
            store.syncActiveUrl(urlB)
            releaseFetchA.complete(Unit)
            assertNull(jobA.await())

            assertNull(store.peekCached(urlA))
            assertArrayEquals(pngV2, store.load(urlB))
            val keyA = AccountAvatarStore.storageKey(urlA)
            val keyB = AccountAvatarStore.storageKey(urlB)
            assertFalse(File(tempDir, "$keyA.img").exists())
            assertTrue(File(tempDir, "$keyB.img").exists())

            // Re-syncing the exact same active URL is a no-op and keeps the durable copy intact.
            store.syncActiveUrl(urlB)
            assertArrayEquals(pngV2, store.peekCached(urlB))
            assertTrue(File(tempDir, "$keyB.img").exists())

            // Signing out (null active URL) removes all cached avatar files from disk and memory.
            store.syncActiveUrl(null)
            assertNull(store.peekCached(urlB))
            assertEquals(0, tempDir.listFiles()?.size ?: 0)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `okHttpFetcher enforces image validation, rejects HTML and SVG, parses Retry-After, and guards redirects`() = runBlocking {
        // Pure redirect & content-type guard assertions.
        assertEquals(
            "https://lh4.googleusercontent.com/a/next",
            AccountAvatarStore.resolveSafeRedirect(
                "https://lh3.googleusercontent.com/a/start",
                "https://lh4.googleusercontent.com/a/next",
            ),
        )
        assertNull(
            AccountAvatarStore.resolveSafeRedirect(
                "https://lh3.googleusercontent.com/a/start",
                "http://lh3.googleusercontent.com/a/downgrade",
            ),
        )
        assertNull(
            AccountAvatarStore.resolveSafeRedirect(
                "http://127.0.0.1:8080/a",
                "http://127.0.0.1:9090/cross-origin",
            ),
        )
        assertNull(
            AccountAvatarStore.resolveSafeRedirect(
                "https://lh3.googleusercontent.com/a/start",
                "https://user:pass@lh3.googleusercontent.com/a/next",
            ),
        )
        assertFalse(AccountAvatarStore.isAcceptableContentType("text/html; charset=utf-8"))
        assertFalse(AccountAvatarStore.isAcceptableContentType("image/svg+xml"))
        assertTrue(AccountAvatarStore.isAcceptableContentType("image/webp"))
        assertEquals(120_000L, AccountAvatarStore.parseRetryAfterMs("120", 1_000_000L))

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        val port = server.address.port
        try {
            server.createContext("/ok") { ex ->
                if (ex.requestHeaders.getFirst("If-None-Match") == "\"etag-1\"") {
                    ex.responseHeaders.add("ETag", "\"etag-1\"")
                    ex.sendResponseHeaders(304, -1)
                    ex.close()
                    return@createContext
                }
                ex.responseHeaders.add("Content-Type", "image/png")
                ex.responseHeaders.add("ETag", "\"etag-1\"")
                ex.sendResponseHeaders(200, pngV1.size.toLong())
                ex.responseBody.use { it.write(pngV1) }
            }
            server.createContext("/redirect") { ex ->
                ex.responseHeaders.add("Location", "/ok")
                ex.sendResponseHeaders(302, -1)
                ex.close()
            }
            server.createContext("/html") { ex ->
                val html = "<html>rate limited</html>".toByteArray()
                ex.responseHeaders.add("Content-Type", "text/html")
                ex.sendResponseHeaders(200, html.size.toLong())
                ex.responseBody.use { it.write(html) }
            }
            server.createContext("/rate-limit") { ex ->
                ex.responseHeaders.add("Retry-After", "90")
                ex.sendResponseHeaders(429, -1)
                ex.close()
            }
            server.createContext("/oversized") { ex ->
                val big = ByteArray(128).also { pngV1.copyInto(it) }
                ex.responseHeaders.add("Content-Type", "image/png")
                ex.sendResponseHeaders(200, big.size.toLong())
                ex.responseBody.use { it.write(big) }
            }
            server.start()

            val fetcher = AccountAvatarStore.okHttpFetcher(maxBytes = 64)

            val ok = fetcher.fetch("http://127.0.0.1:$port/redirect", null, null) as AccountAvatarFetchResult.Updated
            assertArrayEquals(pngV1, ok.bytes)
            assertEquals("\"etag-1\"", ok.etag)

            val notModified = fetcher.fetch("http://127.0.0.1:$port/ok", "\"etag-1\"", null)
            assertTrue(notModified is AccountAvatarFetchResult.NotModified)

            val html = fetcher.fetch("http://127.0.0.1:$port/html", null, null)
            assertTrue(html is AccountAvatarFetchResult.Failed)

            val rateLimited = fetcher.fetch("http://127.0.0.1:$port/rate-limit", null, null) as AccountAvatarFetchResult.Failed
            assertEquals(429, rateLimited.statusCode)
            assertEquals(90_000L, rateLimited.retryAfterMs)

            val oversized = fetcher.fetch("http://127.0.0.1:$port/oversized", null, null)
            assertTrue(oversized is AccountAvatarFetchResult.Failed)
        } finally {
            server.stop(0)
        }
    }
}
