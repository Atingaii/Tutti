package sh.kettu.kit.client

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.int
import sh.kettu.kit.core.long
import sh.kettu.kit.core.str
import sh.kettu.kit.model.HostFsEntry
import sh.kettu.kit.model.HostFsRoot
import sh.kettu.kit.model.HostFsRootsResult
import sh.kettu.kit.model.HostFsWriteResult
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.remote.NoiseChannel
import java.io.File
import java.io.IOException
import java.nio.file.Path
import java.util.Base64
import java.util.concurrent.atomic.AtomicInteger

class HostRemoteFilesTest {

    private class RecordingHostChannel(
        private val handler: suspend (method: String, params: JsonObject) -> JsonElement?,
    ) : HostChannel {
        val requests = mutableListOf<Pair<String, JsonObject>>()
        override val events: Flow<HostEvent> = emptyFlow()

        override suspend fun request(method: String, params: JsonObject): JsonElement? {
            requests += method to params
            return handler(method, params)
        }
    }

    private fun encodedBytesObject(slice: ByteArray): JsonObject = buildJsonObject {
        put("\$bytes", Base64.getUrlEncoder().withoutPadding().encodeToString(slice))
        put("size", slice.size)
    }

    private fun fileReadResponse(
        name: String,
        fullBytes: ByteArray,
        offset: Long,
        length: Int,
        mimeType: String? = "application/pdf",
        mtimeMs: Double? = 1_734_192_837_123.5,
        kind: String? = "granted",
        reportedSize: Long = fullBytes.size.toLong(),
    ): JsonObject {
        val start = offset.toInt().coerceIn(0, fullBytes.size)
        val end = (start + length).coerceIn(start, fullBytes.size)
        val slice = fullBytes.copyOfRange(start, end)
        return buildJsonObject {
            if (kind != null) put("kind", kind)
            put("name", name)
            put("size", reportedSize)
            if (mimeType != null) put("mimeType", mimeType)
            put("offset", offset)
            put("length", slice.size)
            if (mtimeMs != null) put("mtimeMs", mtimeMs)
            put("bytes", encodedBytesObject(slice))
        }
    }

    // ------------------------------------------------------------------------
    // Issue #270: HostFsRoot / HostFsRootsResult deserialization
    // ------------------------------------------------------------------------

    @Test
    fun `fsRoots decodes desktop Windows payload omitting HostFsRoot id`() = runTest {
        val payload = """
            {
              "home": "C:\\Users\\Alice",
              "sep": "\\",
              "roots": [
                { "label": "Home", "path": "C:\\Users\\Alice", "kind": "home" },
                { "label": "C:", "path": "C:\\", "kind": "drive" }
              ]
            }
        """.trimIndent()
        val channel = RecordingHostChannel { method, _ ->
            assertEquals("fs.roots", method)
            KettuJson.parseToJsonElement(payload)
        }

        val result = HostClient(channel).fsRoots()

        assertEquals("C:\\Users\\Alice", result.home)
        assertEquals("\\", result.sep)
        assertEquals("\\", result.effectiveSeparator)
        assertEquals(2, result.roots.size)

        val homeRoot = result.roots[0]
        assertNull(homeRoot.id)
        assertEquals("C:\\Users\\Alice", homeRoot.stableId)
        assertEquals("Home", homeRoot.label)
        assertEquals("C:\\Users\\Alice", homeRoot.path)
        assertEquals("home", homeRoot.kind)

        val driveRoot = result.roots[1]
        assertNull(driveRoot.id)
        assertEquals("C:\\", driveRoot.stableId)
        assertEquals("C:", driveRoot.label)
        assertEquals("C:\\", driveRoot.path)
        assertEquals("drive", driveRoot.kind)
    }

    @Test
    fun `HostFsRoot decodes both with and without id across KettuJson`() {
        val withoutId = KettuJson.decodeFromString<HostFsRoot>(
            """{"label":"Home","path":"/home/alice","kind":"home"}""",
        )
        assertNull(withoutId.id)
        assertEquals("/home/alice", withoutId.stableId)

        val withNullId = KettuJson.decodeFromString<HostFsRoot>(
            """{"id":null,"label":"Root","path":"/","kind":"root"}""",
        )
        assertNull(withNullId.id)
        assertEquals("/", withNullId.stableId)

        val withBlankId = KettuJson.decodeFromString<HostFsRoot>(
            """{"id":"   ","label":"Downloads","path":"/home/alice/Downloads","kind":"downloads"}""",
        )
        assertEquals("/home/alice/Downloads", withBlankId.stableId)

        val withExplicitId = KettuJson.decodeFromString<HostFsRoot>(
            """{"id":"root-home","label":"Home","path":"/home/alice","kind":"home"}""",
        )
        assertEquals("root-home", withExplicitId.id)
        assertEquals("root-home", withExplicitId.stableId)

        val legacyResult = KettuJson.decodeFromString<HostFsRootsResult>(
            """{"platform":"linux","separator":"/","roots":[{"id":"home","label":"Home","path":"/home/alice"}]}""",
        )
        assertEquals("/", legacyResult.effectiveSeparator)
        assertEquals(1, legacyResult.roots.size)
        assertEquals("home", legacyResult.roots[0].stableId)

        val symlinkDir = KettuJson.decodeFromString<HostFsEntry>(
            """{"name":"link","path":"/tmp/link","kind":"symlink","targetKind":"dir","size":0,"mtimeMs":1000}""",
        )
        assertTrue(symlinkDir.isDirectory)
    }

    // ------------------------------------------------------------------------
    // Issue #265: Completed-download cache reuse, invalidation, atomicity & LRU
    // ------------------------------------------------------------------------

    @Test
    fun `downloadFileToDir reuses completed cached file with zero file_read calls`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(100) { i -> ((i * 31) and 0xff).toByte() }
        val mtimeMs = 1_734_192_837_123.5
        val readCalls = AtomicInteger(0)

        val channel = RecordingHostChannel { method, params ->
            assertEquals("file.read", method)
            readCalls.incrementAndGet()
            fileReadResponse(
                name = "report (final).pdf",
                fullBytes = payload,
                offset = params.long("offset") ?: 0L,
                length = params.int("length") ?: 32,
                mimeType = "application/pdf",
                mtimeMs = mtimeMs,
            )
        }
        val client = HostClient(channel)

        val firstProgress = mutableListOf<Pair<Long, Long>>()
        val (firstFile, firstName, firstMime) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/var/reports/report (final).pdf",
            chunkSize = 32,
            onProgress = { got, total -> firstProgress += got to total },
            hostId = "host-vps-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )

        assertEquals(4, readCalls.get())
        assertEquals("report (final).pdf", firstName)
        assertEquals("report (final).pdf", firstFile.name)
        assertEquals("application/pdf", firstMime)
        assertArrayEquals(payload, firstFile.readBytes())
        assertTrue(firstFile.canonicalPath.startsWith(cacheRoot.canonicalPath))
        assertEquals(payload.size.toLong() to payload.size.toLong(), firstProgress.last())

        // Simulate dismissing share sheet, leaving screen, and tapping the same unchanged file again.
        readCalls.set(0)
        val secondProgress = mutableListOf<Pair<Long, Long>>()
        val (secondFile, secondName, secondMime) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/var/reports/report (final).pdf",
            chunkSize = 32,
            onProgress = { got, total -> secondProgress += got to total },
            hostId = "host-vps-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )

        assertEquals(0, readCalls.get(), "Expected zero file.read RPCs on cache hit")
        assertEquals(firstFile.canonicalPath, secondFile.canonicalPath)
        assertEquals("report (final).pdf", secondName)
        assertEquals("report (final).pdf", secondFile.name)
        assertEquals("application/pdf", secondMime)
        assertArrayEquals(payload, secondFile.readBytes())
        assertEquals(listOf(payload.size.toLong() to payload.size.toLong()), secondProgress)
    }

    @Test
    fun `downloadFileToDir re-fetches and updates cache when mtime or size changes`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        var currentBytes = "version-one-bytes".encodeToByteArray()
        var currentMtime = 1_700_000_000_000.0
        val readCalls = AtomicInteger(0)

        val channel = RecordingHostChannel { _, params ->
            readCalls.incrementAndGet()
            fileReadResponse(
                name = "notes.txt",
                fullBytes = currentBytes,
                offset = params.long("offset") ?: 0L,
                length = params.int("length") ?: 1024,
                mimeType = "text/plain",
                mtimeMs = currentMtime,
            )
        }
        val client = HostClient(channel)

        val (v1File, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/srv/notes.txt",
            hostId = "host-1",
            expectedSize = currentBytes.size.toLong(),
            expectedMtimeMs = currentMtime,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(currentBytes, v1File.readBytes())

        // Same size, new mtime -> must re-download and supersede old cached file.
        currentBytes = "version-two-bytes".encodeToByteArray()
        currentMtime = 1_700_000_005_000.0
        readCalls.set(0)
        val (v2File, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/srv/notes.txt",
            hostId = "host-1",
            expectedSize = currentBytes.size.toLong(),
            expectedMtimeMs = currentMtime,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(currentBytes, v2File.readBytes())
        assertFalse(v1File.exists(), "Superseded cached version should be removed")

        // New size -> must re-download and cache new version.
        currentBytes = "version-three-is-longer-than-before".encodeToByteArray()
        currentMtime = 1_700_000_010_000.0
        readCalls.set(0)
        val (v3File, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/srv/notes.txt",
            hostId = "host-1",
            expectedSize = currentBytes.size.toLong(),
            expectedMtimeMs = currentMtime,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(currentBytes, v3File.readBytes())
        assertFalse(v2File.exists())

        // Subsequent tap on v3 hits cache with zero RPCs.
        readCalls.set(0)
        val (v3Again, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/srv/notes.txt",
            hostId = "host-1",
            expectedSize = currentBytes.size.toLong(),
            expectedMtimeMs = currentMtime,
        )
        assertEquals(0, readCalls.get())
        assertEquals(v3File.canonicalPath, v3Again.canonicalPath)
    }

    @Test
    fun `downloadFileToDir re-fetches when cached file is deleted or truncated or metadata unavailable`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(64) { it.toByte() }
        val mtimeMs = 1_710_000_000_000.0
        val readCalls = AtomicInteger(0)

        val channel = RecordingHostChannel { _, params ->
            readCalls.incrementAndGet()
            fileReadResponse(
                name = "archive.bin",
                fullBytes = payload,
                offset = params.long("offset") ?: 0L,
                length = params.int("length") ?: 1024,
                mimeType = "application/octet-stream",
                mtimeMs = mtimeMs,
            )
        }
        val client = HostClient(channel)

        val (cachedFile, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/archive.bin",
            hostId = "host-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )
        assertEquals(1, readCalls.get())

        // Case 1: Truncate cached file on disk -> integrity check fails, fresh download occurs.
        cachedFile.writeBytes(payload.copyOf(10))
        readCalls.set(0)
        val (repairedFile, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/archive.bin",
            hostId = "host-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(payload, repairedFile.readBytes())

        // Case 2: Delete cached file on disk -> fresh download occurs.
        assertTrue(repairedFile.delete())
        readCalls.set(0)
        val (restoredFile, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/archive.bin",
            hostId = "host-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(payload, restoredFile.readBytes())

        // Case 3: Unavailable metadata (mtimeMs == 0.0) -> must not blindly reuse cache.
        readCalls.set(0)
        val (freshWhenNoMeta, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/archive.bin",
            hostId = "host-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = 0.0,
        )
        assertEquals(1, readCalls.get())
        assertArrayEquals(payload, freshWhenNoMeta.readBytes())
    }

    @Test
    fun `partial or failed transfers are cleaned up and never indexed as completed`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(90) { (it + 1).toByte() }
        val mtimeMs = 1_720_000_000_000.0
        var failSecondChunk = true
        val readCalls = AtomicInteger(0)

        val channel = RecordingHostChannel { _, params ->
            val callNum = readCalls.incrementAndGet()
            val offset = params.long("offset") ?: 0L
            if (failSecondChunk && offset > 0L) {
                throw HostRpcException("disconnected", "Connection lost on chunk $callNum")
            }
            fileReadResponse(
                name = "dataset.csv",
                fullBytes = payload,
                offset = offset,
                length = params.int("length") ?: 30,
                mimeType = "text/csv",
                mtimeMs = mtimeMs,
            )
        }
        val client = HostClient(channel)
        val cache = RemoteDownloadCache(cacheRoot)

        var failure: Throwable? = null
        try {
            client.downloadFileToDir(
                cacheRoot = cacheRoot,
                path = "/data/dataset.csv",
                chunkSize = 30,
                hostId = "host-1",
                expectedSize = payload.size.toLong(),
                expectedMtimeMs = mtimeMs,
                downloadCache = cache,
            )
        } catch (err: HostRpcException) {
            failure = err
        }
        assertTrue(failure is HostRpcException)
        assertTrue(cache.snapshotEntries().isEmpty(), "Failed transfer must not be indexed")
        val stagingLeftovers = File(cache.baseDir, "staging").listFiles().orEmpty()
        assertTrue(stagingLeftovers.isEmpty(), "Partial staging files must be deleted on failure")

        // Retry after connection recovers -> full download succeeds and caches cleanly.
        failSecondChunk = false
        readCalls.set(0)
        val (completedFile, _, _) = client.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/data/dataset.csv",
            chunkSize = 30,
            hostId = "host-1",
            expectedSize = payload.size.toLong(),
            expectedMtimeMs = mtimeMs,
            downloadCache = cache,
        )
        assertEquals(3, readCalls.get())
        assertArrayEquals(payload, completedFile.readBytes())
        assertEquals(1, cache.snapshotEntries().size)

        // Short/truncated EOF response also fails without caching.
        val truncatedChannel = RecordingHostChannel { _, params ->
            val offset = params.long("offset") ?: 0L
            if (offset == 0L) {
                fileReadResponse(
                    name = "short.bin",
                    fullBytes = payload,
                    offset = 0L,
                    length = 30,
                    mtimeMs = mtimeMs,
                    reportedSize = payload.size.toLong(),
                )
            } else {
                fileReadResponse(
                    name = "short.bin",
                    fullBytes = ByteArray(0),
                    offset = offset,
                    length = 30,
                    mtimeMs = mtimeMs,
                    reportedSize = payload.size.toLong(),
                )
            }
        }
        var shortError: Throwable? = null
        try {
            HostClient(truncatedChannel).downloadFileToDir(
                cacheRoot = cacheRoot,
                path = "/data/short.bin",
                chunkSize = 30,
                hostId = "host-1",
                expectedSize = payload.size.toLong(),
                expectedMtimeMs = mtimeMs,
                downloadCache = cache,
            )
        } catch (err: IOException) {
            shortError = err
        }
        assertTrue(shortError is IOException)
        assertEquals(1, cache.snapshotEntries().size)

        // Non-granted kind response throws instead of writing an empty file.
        val notFoundChannel = RecordingHostChannel { _, _ ->
            buildJsonObject { put("kind", "not_found") }
        }
        var notFoundErr: Throwable? = null
        try {
            HostClient(notFoundChannel).downloadFileToDir(
                cacheRoot = cacheRoot,
                path = "/data/missing.bin",
                hostId = "host-1",
                expectedSize = 10L,
                expectedMtimeMs = mtimeMs,
                downloadCache = cache,
            )
        } catch (err: HostRpcException) {
            notFoundErr = err
        }
        assertEquals("not_found", (notFoundErr as? HostRpcException)?.code)
    }

    @Test
    fun `cache isolates identical paths across hosts and supports empty files`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val mtimeMs = 1_730_000_000_000.0
        val bytesA = "host-a-content".encodeToByteArray()
        val bytesB = "host-b-content".encodeToByteArray()

        val clientA = HostClient(
            RecordingHostChannel { _, params ->
                fileReadResponse("hosts", bytesA, params.long("offset") ?: 0L, params.int("length") ?: 1024, mtimeMs = mtimeMs)
            },
        )
        val clientB = HostClient(
            RecordingHostChannel { _, params ->
                fileReadResponse("hosts", bytesB, params.long("offset") ?: 0L, params.int("length") ?: 1024, mtimeMs = mtimeMs)
            },
        )

        val (fileA, _, _) = clientA.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/etc/hosts",
            hostId = "host-a",
            expectedSize = bytesA.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )
        val (fileB, _, _) = clientB.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/etc/hosts",
            hostId = "host-b",
            expectedSize = bytesB.size.toLong(),
            expectedMtimeMs = mtimeMs,
        )
        assertNotEquals(fileA.canonicalPath, fileB.canonicalPath)
        assertArrayEquals(bytesA, fileA.readBytes())
        assertArrayEquals(bytesB, fileB.readBytes())

        // Empty 0-byte file with valid mtime is also cached and reused cleanly.
        val emptyReads = AtomicInteger(0)
        val emptyClient = HostClient(
            RecordingHostChannel { _, params ->
                emptyReads.incrementAndGet()
                fileReadResponse("empty.txt", ByteArray(0), params.long("offset") ?: 0L, params.int("length") ?: 1024, mtimeMs = mtimeMs)
            },
        )
        val (empty1, _, _) = emptyClient.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/empty.txt",
            hostId = "host-a",
            expectedSize = 0L,
            expectedMtimeMs = mtimeMs,
        )
        val (empty2, _, _) = emptyClient.downloadFileToDir(
            cacheRoot = cacheRoot,
            path = "/tmp/empty.txt",
            hostId = "host-a",
            expectedSize = 0L,
            expectedMtimeMs = mtimeMs,
        )
        assertEquals(1, emptyReads.get())
        assertEquals(empty1.canonicalPath, empty2.canonicalPath)
        assertEquals(0L, empty2.length())
    }

    @Test
    fun `bounded LRU eviction removes oldest entries without corrupting active ones`(@TempDir tempDir: Path) {
        val cacheRoot = tempDir.toFile()
        var now = 1_000L
        val cache = RemoteDownloadCache(
            cacheRoot = cacheRoot,
            maxEntries = 2,
            maxTotalBytes = 100L,
            clock = { now },
        )

        fun putEntry(path: String, fileName: String, content: ByteArray): CachedRemoteDownload {
            val version = RemoteFileVersion(
                hostId = "host-1",
                remotePath = path,
                expectedSize = content.size.toLong(),
                mtimeMs = 1_700_000_000_000.0,
            )
            val staging = cache.createStagingFile().apply { writeBytes(content) }
            return cache.commit(version, staging, fileName, "application/octet-stream")
        }

        val bytesA = ByteArray(40) { 1 }
        val bytesB = ByteArray(40) { 2 }
        val bytesC = ByteArray(40) { 3 }
        val bytesOversize = ByteArray(120) { 4 }
        val bytesD = ByteArray(30) { 5 }

        val entryA = putEntry("/a.bin", "a.bin", bytesA)
        now += 100L
        val entryB = putEntry("/b.bin", "b.bin", bytesB)
        now += 100L

        // Touch A so B becomes the least-recently-used entry.
        val versionA = RemoteFileVersion("host-1", "/a.bin", expectedSize = 40L, mtimeMs = 1_700_000_000_000.0)
        val versionB = RemoteFileVersion("host-1", "/b.bin", expectedSize = 40L, mtimeMs = 1_700_000_000_000.0)
        assertEquals(entryA.file.canonicalPath, cache.lookup(versionA)?.file?.canonicalPath)
        now += 100L

        // Adding C exceeds maxEntries=2 and maxTotalBytes=100 -> evicts B, keeps A and C intact.
        val entryC = putEntry("/c.bin", "c.bin", bytesC)
        assertFalse(entryB.file.exists(), "Oldest unused entry B should be evicted from disk")
        assertNull(cache.lookup(versionB))
        assertTrue(entryA.file.exists())
        assertArrayEquals(bytesA, entryA.file.readBytes())
        assertTrue(entryC.file.exists())
        assertArrayEquals(bytesC, entryC.file.readBytes())
        assertEquals(2, cache.snapshotEntries().size)

        // Adding an entry larger than maxTotalBytes evicts older entries but preserves the active file.
        now += 100L
        val entryBig = putEntry("/big.bin", "big.bin", bytesOversize)
        assertFalse(entryA.file.exists())
        assertFalse(entryC.file.exists())
        assertTrue(entryBig.file.exists(), "Active entry being committed must not be evicted")
        assertArrayEquals(bytesOversize, entryBig.file.readBytes())
        assertEquals(1, cache.snapshotEntries().size)

        // Next smaller commit evicts the oversize entry to restore byte budget.
        now += 100L
        val entryD = putEntry("/d.bin", "d.bin", bytesD)
        assertFalse(entryBig.file.exists())
        assertTrue(entryD.file.exists())
        assertArrayEquals(bytesD, entryD.file.readBytes())
        assertEquals(1, cache.snapshotEntries().size)

        // Logical eviction cleans up the entry cleanly.
        cache.evictLogicalFile("host-1", "/d.bin")
        assertFalse(entryD.file.exists())
        assertTrue(cache.snapshotEntries().isEmpty())
    }

    @Test
    fun `cache recovers gracefully from corrupted index json`(@TempDir tempDir: Path) {
        val cacheRoot = tempDir.toFile()
        val cache = RemoteDownloadCache(cacheRoot)
        cache.baseDir.mkdirs()
        File(cache.baseDir, "index.json").writeText("{not valid json", Charsets.UTF_8)

        val version = RemoteFileVersion(
            hostId = "host-1",
            remotePath = "/hello.txt",
            expectedSize = 5L,
            mtimeMs = 1_700_000_000_000.0,
        )
        assertNull(cache.lookup(version))

        val staging = cache.createStagingFile().apply { writeBytes("hello".encodeToByteArray()) }
        val committed = cache.commit(version, staging, "hello.txt", "text/plain")
        assertEquals("hello", committed.file.readText())
        assertEquals(committed.file.canonicalPath, cache.lookup(version)?.file?.canonicalPath)
    }

    @Test
    fun `cache rejects invalid bounds and sanitizes unsafe filenames`(@TempDir tempDir: Path) {
        assertThrows(IllegalArgumentException::class.java) {
            RemoteDownloadCache(tempDir.toFile(), maxEntries = 0)
        }
        assertThrows(IllegalArgumentException::class.java) {
            RemoteDownloadCache(tempDir.toFile(), maxTotalBytes = -1L)
        }
        assertEquals("file", sanitizeDownloadedFileName(".."))
        assertEquals("file", sanitizeDownloadedFileName("."))
        assertEquals("file", sanitizeDownloadedFileName("   "))
        assertEquals("a_b_c.pdf", sanitizeDownloadedFileName("a/b\\c.pdf"))
        assertEquals("report (final).pdf", sanitizeDownloadedFileName("report (final).pdf"))
    }

    // ------------------------------------------------------------------------
    // Issue #394: fs.delete RPC payload contract ({ paths, permanently })
    // ------------------------------------------------------------------------

    @Test
    fun `fsDelete serializes paths array and permanently flag for trash and permanent deletion`() = runTest {
        val channel = RecordingHostChannel { _, _ -> JsonObject(emptyMap()) }
        val client = HostClient(channel)

        client.fsDelete("~/example.txt")
        client.fsDelete("/Users/alice/report.pdf", permanently = false)
        client.fsDelete("/Users/alice/report.pdf", permanently = true)
        client.fsDelete(listOf("/tmp/a.txt", "C:\\Users\\Alice\\b.log"), permanently = false)
        client.fsDelete(listOf("/tmp/c.txt", "/tmp/d.txt"), permanently = true)

        assertEquals(5, channel.requests.size)

        val (defaultMethod, defaultParams) = channel.requests[0]
        assertEquals("fs.delete", defaultMethod)
        assertEquals(
            buildJsonObject {
                put("paths", JsonArray(listOf(JsonPrimitive("~/example.txt"))))
                put("permanently", false)
            },
            defaultParams,
        )
        assertFalse("path" in defaultParams)
        assertFalse("trash" in defaultParams)
        assertEquals(
            """{"paths":["~/example.txt"],"permanently":false}""",
            KettuJson.encodeToString(JsonObject.serializer(), defaultParams),
        )

        val (trashMethod, trashParams) = channel.requests[1]
        assertEquals("fs.delete", trashMethod)
        assertEquals(
            """{"paths":["/Users/alice/report.pdf"],"permanently":false}""",
            KettuJson.encodeToString(JsonObject.serializer(), trashParams),
        )

        val (permanentMethod, permanentParams) = channel.requests[2]
        assertEquals("fs.delete", permanentMethod)
        assertEquals(
            """{"paths":["/Users/alice/report.pdf"],"permanently":true}""",
            KettuJson.encodeToString(JsonObject.serializer(), permanentParams),
        )

        val (multiTrashMethod, multiTrashParams) = channel.requests[3]
        assertEquals("fs.delete", multiTrashMethod)
        assertEquals(
            buildJsonObject {
                put(
                    "paths",
                    JsonArray(listOf(JsonPrimitive("/tmp/a.txt"), JsonPrimitive("C:\\Users\\Alice\\b.log"))),
                )
                put("permanently", false)
            },
            multiTrashParams,
        )

        val (multiPermanentMethod, multiPermanentParams) = channel.requests[4]
        assertEquals("fs.delete", multiPermanentMethod)
        assertEquals(
            buildJsonObject {
                put("paths", JsonArray(listOf(JsonPrimitive("/tmp/c.txt"), JsonPrimitive("/tmp/d.txt"))))
                put("permanently", true)
            },
            multiPermanentParams,
        )
    }

    @Test
    fun `fsDelete rejects empty paths list before sending RPC`() = runTest {
        val channel = RecordingHostChannel { _, _ -> JsonObject(emptyMap()) }
        val client = HostClient(channel)

        val error = runCatching { client.fsDelete(emptyList()) }.exceptionOrNull()
        assertTrue(error is IllegalArgumentException)
        assertTrue(channel.requests.isEmpty())
    }

    // ------------------------------------------------------------------------
    // Issue #402: Remote E2EE Cloud Sync RPC contract & host-local boundary
    // ------------------------------------------------------------------------

    @Test
    fun `remote sync RPC helpers only invoke supported HOST_ADMIN_METHODS with exact payloads`() = runTest {
        val statePayload = KettuJson.parseToJsonElement(
            """
            {
              "enabled": true,
              "status": "synced",
              "keyInitialized": true,
              "backendId": "kettu-cloud",
              "autoTrustPairedKeyHandoff": false,
              "requireExecutableGate": true
            }
            """.trimIndent(),
        )
        val channel = RecordingHostChannel { _, _ -> statePayload }
        val client = HostClient(channel)

        val status = client.syncStatus()
        client.syncNow()
        client.setSyncEnabled(true)
        client.setSyncDomain("memory", false)
        client.setSyncAutoTrustHandoff(false)
        client.setSyncRequireExecutableGate(true)
        client.setSyncBackend("kettu-cloud")
        client.requestSyncKeyHandoff()
        client.requestSyncKeyHandoff("host-peer-2")

        assertTrue(status.enabled)
        assertTrue(status.keyInitialized)
        assertEquals(9, channel.requests.size)

        val expected = listOf(
            "sync.status" to "{}",
            "sync.now" to "{}",
            "sync.setEnabled" to """{"enabled":true}""",
            "sync.setDomain" to """{"domain":"memory","enabled":false}""",
            "sync.setAutoTrustHandoff" to """{"enabled":false}""",
            "sync.setRequireExecutableGate" to """{"enabled":true}""",
            "sync.setBackend" to """{"backendId":"kettu-cloud"}""",
            "sync.handoff" to "{}",
            "sync.handoff" to """{"targetHostId":"host-peer-2"}""",
        )

        expected.forEachIndexed { index, (expectedMethod, expectedJson) ->
            val (actualMethod, actualParams) = channel.requests[index]
            assertEquals(expectedMethod, actualMethod)
            assertTrue(
                actualMethod in REMOTE_SYNC_ADMIN_METHODS,
                "Unexpected sync RPC outside remote HOST_ADMIN_METHODS: $actualMethod",
            )
            assertEquals(
                expectedJson,
                KettuJson.encodeToString(JsonObject.serializer(), actualParams),
            )
        }
    }

    @Test
    fun `host-local sync approval and key handoff decision RPCs are excluded from remote client boundary`() {
        val hostLocalOnlyMethods = setOf(
            "sync.resolveGateItems",
            "sync.approveKeyHandoff",
            "sync.rejectKeyHandoff",
        )
        hostLocalOnlyMethods.forEach { method ->
            assertFalse(
                method in REMOTE_SYNC_ADMIN_METHODS,
                "Host-local security boundary RPC must not be listed in REMOTE_SYNC_ADMIN_METHODS: $method",
            )
        }

        val forbiddenClientFunctions = setOf(
            "resolveSyncGateItems",
            "approveSyncKeyHandoff",
            "rejectSyncKeyHandoff",
        )
        val exposedNames = buildSet {
            Class.forName("sh.kettu.kit.client.HostClientRemoteFilesKt").declaredMethods.forEach { add(it.name) }
            HostClient::class.java.declaredMethods.forEach { add(it.name) }
        }
        forbiddenClientFunctions.forEach { fn ->
            assertFalse(
                fn in exposedNames,
                "Unsupported remote sync wrapper must not be exposed on HostClient: $fn",
            )
        }
    }

    // ------------------------------------------------------------------------
    // Issue #428: fs.write RPC contract ({ path, text, version } -> FileWritten)
    // ------------------------------------------------------------------------

    @Test
    fun `fsWrite serializes explicit version field and decodes desktop FileWritten response`() = runTest {
        val channel = RecordingHostChannel { method, params ->
            assertEquals("fs.write", method)
            assertFalse("expectedVersion" in params, "fs.write must not send legacy expectedVersion key")
            assertTrue("version" in params, "fs.write must explicitly send version key (string or null)")
            val versionElem = params.getValue("version")
            if (versionElem !is JsonNull) {
                val prim = versionElem as? JsonPrimitive
                assertTrue(prim != null && prim.isString && prim.content.isNotEmpty())
                if (prim!!.content == "sha256-stale") {
                    throw HostRpcException("conflict", "File changed since read")
                }
            }
            val text = params.str("text") ?: ""
            buildJsonObject {
                put("version", "sha256-written-${text.toByteArray().size}")
                put("size", text.toByteArray().size)
            }
        }
        val client = HostClient(channel)

        // Default expectedVersion = null must serialize explicit `"version":null`.
        val defaultOverwrite = client.fsWrite("~/notes.md", "hello world")
        assertEquals("sha256-written-11", defaultOverwrite.version)
        assertEquals(11L, defaultOverwrite.size)
        assertNull(defaultOverwrite.path)

        // Explicit expectedVersion = null on empty file (0-byte write).
        val emptyWrite = client.fsWrite("/Users/alice/empty.txt", "", expectedVersion = null)
        assertEquals("sha256-written-0", emptyWrite.version)
        assertEquals(0L, emptyWrite.size)
        assertNull(emptyWrite.path)

        // Optimistic-lock write with non-null expectedVersion.
        val versionedWrite = client.fsWrite(
            path = "C:\\Users\\Alice\\todo.txt",
            text = "line 1\nline 2",
            expectedVersion = "sha256-prev",
        )
        assertEquals("sha256-written-13", versionedWrite.version)
        assertEquals(13L, versionedWrite.size)
        assertNull(versionedWrite.path)

        // Conflict error from stale version propagates cleanly.
        val conflict = runCatching {
            client.fsWrite("/tmp/race.txt", "updated", expectedVersion = "sha256-stale")
        }.exceptionOrNull() as? HostRpcException
        assertTrue(conflict != null && conflict.isFileConflict)

        assertEquals(4, channel.requests.size)

        val (defaultMethod, defaultParams) = channel.requests[0]
        assertEquals("fs.write", defaultMethod)
        assertEquals(JsonNull, defaultParams["version"])
        assertEquals(
            """{"path":"~/notes.md","text":"hello world","version":null}""",
            KettuJson.encodeToString(JsonObject.serializer(), defaultParams),
        )
        assertEquals(
            JsonNull,
            (NoiseChannel.sortKeys(defaultParams) as JsonObject)["version"],
        )

        val (emptyMethod, emptyParams) = channel.requests[1]
        assertEquals("fs.write", emptyMethod)
        assertEquals(
            """{"path":"/Users/alice/empty.txt","text":"","version":null}""",
            KettuJson.encodeToString(JsonObject.serializer(), emptyParams),
        )

        val (versionedMethod, versionedParams) = channel.requests[2]
        assertEquals("fs.write", versionedMethod)
        assertEquals(
            """{"path":"C:\\Users\\Alice\\todo.txt","text":"line 1\nline 2","version":"sha256-prev"}""",
            KettuJson.encodeToString(JsonObject.serializer(), versionedParams),
        )

        val (conflictMethod, conflictParams) = channel.requests[3]
        assertEquals("fs.write", conflictMethod)
        assertEquals(
            """{"path":"/tmp/race.txt","text":"updated","version":"sha256-stale"}""",
            KettuJson.encodeToString(JsonObject.serializer(), conflictParams),
        )
    }

    @Test
    fun `HostFsWriteResult aligns with desktop FileWritten required fields and optional path`() {
        val desktopJson =
            """{"version":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855","size":0}"""
        val fromKettuJson = KettuJson.decodeFromString<HostFsWriteResult>(desktopJson)
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", fromKettuJson.version)
        assertEquals(0L, fromKettuJson.size)
        assertNull(fromKettuJson.path)

        val fromModelJson = ModelJson.decodeFromString<HostFsWriteResult>(desktopJson)
        assertEquals(fromKettuJson, fromModelJson)

        val withOptionalPath = ModelJson.decodeFromString<HostFsWriteResult>(
            """{"version":"abc123","size":42,"path":"/tmp/file.txt"}""",
        )
        assertEquals("abc123", withOptionalPath.version)
        assertEquals(42L, withOptionalPath.size)
        assertEquals("/tmp/file.txt", withOptionalPath.path)

        assertThrows(SerializationException::class.java) {
            ModelJson.decodeFromString<HostFsWriteResult>("""{"path":"/tmp/file.txt","size":42}""")
        }
        assertThrows(SerializationException::class.java) {
            ModelJson.decodeFromString<HostFsWriteResult>("""{"version":"abc123"}""")
        }
    }
}
