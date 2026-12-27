package sh.kettu.kit.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.int
import java.io.File
import java.io.IOException
import java.nio.file.Path
import java.util.Base64
import java.util.concurrent.atomic.AtomicInteger

class HostClientMediaDownloadTest {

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

    private fun grantedMediaResponse(
        name: String,
        fullBytes: ByteArray,
        offset: Int,
        length: Int,
        reportedSize: Int = fullBytes.size,
        kind: String = "video",
        mimeType: String = "video/mp4",
    ): JsonObject {
        val start = offset.coerceIn(0, fullBytes.size)
        val end = (start + length).coerceIn(start, fullBytes.size)
        val slice = fullBytes.copyOfRange(start, end)
        return grantedChunkResponse(
            name = name,
            chunk = slice,
            offset = offset,
            reportedSize = reportedSize,
            kind = kind,
            mimeType = mimeType,
        )
    }

    private fun grantedChunkResponse(
        name: String,
        chunk: ByteArray,
        offset: Int,
        reportedSize: Int,
        kind: String = "video",
        mimeType: String = "video/mp4",
    ): JsonObject = buildJsonObject {
        put("kind", "granted")
        put(
            "media",
            buildJsonObject {
                put("name", name)
                put("kind", kind)
                put("mimeType", mimeType)
                put("size", reportedSize)
            },
        )
        put("offset", offset)
        put("length", chunk.size)
        put("bytes", Base64.getEncoder().encodeToString(chunk))
    }

    private fun mediaDirsIn(cacheRoot: File): List<File> =
        cacheRoot.listFiles().orEmpty().filter { it.name.startsWith("kettu-media-") }

    @Test
    fun `downloadMediaToDir streams multi-chunk and empty media completely into cache dir`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(100) { i -> ((i * 19 + 7) and 0xff).toByte() }
        val channel = RecordingHostChannel { method, params ->
            assertEquals("media.read", method)
            grantedMediaResponse(
                name = "clip.mp4",
                fullBytes = payload,
                offset = params.int("offset") ?: 0,
                length = params.int("length") ?: 32,
            )
        }

        val (file, media) = HostClient(channel).downloadMediaToDir(
            cacheRoot = cacheRoot,
            projectPath = "/work/app",
            path = "assets/clip.mp4",
            sessionId = "sess-1",
            chunkSize = 32,
        )

        assertEquals(4, channel.requests.size)
        assertEquals(listOf(0, 32, 64, 96), channel.requests.map { it.second.int("offset") })
        assertEquals("clip.mp4", media.name)
        assertEquals(payload.size, media.size)
        assertEquals("clip.mp4", file.name)
        assertTrue(file.exists())
        assertArrayEquals(payload, file.readBytes())
        assertTrue(file.canonicalPath.startsWith(cacheRoot.canonicalPath))
        assertEquals(1, mediaDirsIn(cacheRoot).size)

        // Empty 0-byte media succeeds cleanly with a single RPC.
        val emptyChannel = RecordingHostChannel { _, params ->
            grantedMediaResponse(
                name = "empty.mp3",
                fullBytes = ByteArray(0),
                offset = params.int("offset") ?: 0,
                length = params.int("length") ?: 32,
                kind = "audio",
                mimeType = "audio/mpeg",
            )
        }
        val (emptyFile, emptyMedia) = HostClient(emptyChannel).downloadMediaToDir(
            cacheRoot = cacheRoot,
            projectPath = "/work/app",
            path = "assets/empty.mp3",
            chunkSize = 32,
        )
        assertEquals(1, emptyChannel.requests.size)
        assertEquals(0, emptyMedia.size)
        assertTrue(emptyFile.exists())
        assertEquals(0L, emptyFile.length())
    }

    @Test
    fun `downloadMediaToDir fails and removes temp dir when continuation chunk is non-granted`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val siblingMarker = File(cacheRoot, "keep-me.txt").apply { writeText("keep") }
        val payload = ByteArray(96) { (it + 1).toByte() }

        val cases = listOf(
            Triple("not_found", "not_found", "File not found"),
            Triple("forbidden", "forbidden", "Access denied"),
            Triple("not_media", "not_media", "Unsupported media type"),
            Triple("quota_exceeded", "unsupported", "Unsupported media response (quota_exceeded)"),
        )

        for ((wireKind, expectedReason, expectedMessage) in cases) {
            val channel = RecordingHostChannel { _, params ->
                val offset = params.int("offset") ?: 0
                if (offset == 0) {
                    grantedMediaResponse(
                        name = "movie.mp4",
                        fullBytes = payload,
                        offset = 0,
                        length = 32,
                    )
                } else {
                    buildJsonObject { put("kind", wireKind) }
                }
            }

            var caught: HostRpcException? = null
            try {
                HostClient(channel).downloadMediaToDir(
                    cacheRoot = cacheRoot,
                    projectPath = "/work/app",
                    path = "movie.mp4",
                    chunkSize = 32,
                )
            } catch (err: HostRpcException) {
                caught = err
            }

            assertNotNull(caught, "Expected HostRpcException for continuation kind=$wireKind")
            assertEquals("media_read_failed", caught!!.code)
            assertEquals(expectedReason, caught.reason)
            assertEquals(expectedMessage, caught.message)
            assertTrue(
                mediaDirsIn(cacheRoot).isEmpty(),
                "Expected no leaked kettu-media-* directory after continuation kind=$wireKind",
            )
            assertTrue(siblingMarker.exists(), "Cleanup must not disturb sibling files in cacheRoot")
        }
    }

    @Test
    fun `downloadMediaToDir fails and removes temp dir on empty continuation chunk instead of returning truncated file`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(100) { (it + 3).toByte() }

        val channel = RecordingHostChannel { _, params ->
            val offset = params.int("offset") ?: 0
            if (offset == 0) {
                grantedMediaResponse(
                    name = "recording.wav",
                    fullBytes = payload,
                    offset = 0,
                    length = 40,
                    kind = "audio",
                    mimeType = "audio/wav",
                )
            } else {
                // Host prematurely reports EOF with empty bytes even though reportedSize is still 100.
                grantedChunkResponse(
                    name = "recording.wav",
                    chunk = ByteArray(0),
                    offset = offset,
                    reportedSize = payload.size,
                    kind = "audio",
                    mimeType = "audio/wav",
                )
            }
        }

        var caught: IOException? = null
        try {
            HostClient(channel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "recording.wav",
                chunkSize = 40,
            )
        } catch (err: IOException) {
            caught = err
        }

        assertNotNull(caught, "Expected IOException on truncated empty continuation chunk")
        assertTrue(caught!!.message.orEmpty().contains("expected 100 bytes, received 40"))
        assertTrue(mediaDirsIn(cacheRoot).isEmpty(), "Truncated download must delete its kettu-media-* directory")
    }

    @Test
    fun `downloadMediaToDir rejects invalid or empty first chunk without creating temp dir`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()

        // Non-granted first chunk
        val notFoundChannel = RecordingHostChannel { _, _ -> buildJsonObject { put("kind", "not_found") } }
        var rpcErr: HostRpcException? = null
        try {
            HostClient(notFoundChannel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "missing.mp4",
            )
        } catch (err: HostRpcException) {
            rpcErr = err
        }
        assertNotNull(rpcErr)
        assertEquals("media_read_failed", rpcErr!!.code)
        assertEquals("not_found", rpcErr.reason)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())

        // Empty bytes on first chunk despite non-zero media.size
        val emptyFirstChannel = RecordingHostChannel { _, _ ->
            grantedChunkResponse(
                name = "empty-first.mp4",
                chunk = ByteArray(0),
                offset = 0,
                reportedSize = 64,
            )
        }
        var emptyFirstErr: IOException? = null
        try {
            HostClient(emptyFirstChannel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "empty-first.mp4",
                chunkSize = 32,
            )
        } catch (err: IOException) {
            emptyFirstErr = err
        }
        assertNotNull(emptyFirstErr)
        assertEquals(1, emptyFirstChannel.requests.size)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())

        // Negative media.size
        val negativeSizeChannel = RecordingHostChannel { _, _ ->
            grantedChunkResponse(
                name = "bad-size.mp4",
                chunk = ByteArray(0),
                offset = 0,
                reportedSize = -1,
            )
        }
        var negativeErr: IOException? = null
        try {
            HostClient(negativeSizeChannel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "bad-size.mp4",
            )
        } catch (err: IOException) {
            negativeErr = err
        }
        assertNotNull(negativeErr)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())
    }

    @Test
    fun `downloadMediaToDir fails and cleans up when remote size mutates or exceeds expected bytes`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val chunk = ByteArray(40) { 0x2A }

        // Remote file size changes between chunk 1 (100) and chunk 2 (120).
        val mutatedChannel = RecordingHostChannel { _, params ->
            val offset = params.int("offset") ?: 0
            grantedChunkResponse(
                name = "changing.mp4",
                chunk = chunk,
                offset = offset,
                reportedSize = if (offset == 0) 100 else 120,
            )
        }
        var mutatedErr: IOException? = null
        try {
            HostClient(mutatedChannel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "changing.mp4",
                chunkSize = 40,
            )
        } catch (err: IOException) {
            mutatedErr = err
        }
        assertNotNull(mutatedErr)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())

        // Continuation chunk overflows expected size even though reportedSize stayed constant.
        val overflowChannel = RecordingHostChannel { _, params ->
            val offset = params.int("offset") ?: 0
            grantedChunkResponse(
                name = "overflow.mp4",
                chunk = ByteArray(40) { 0x11 },
                offset = offset,
                reportedSize = 60,
            )
        }
        var overflowErr: IOException? = null
        try {
            HostClient(overflowChannel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "overflow.mp4",
                chunkSize = 40,
            )
        } catch (err: IOException) {
            overflowErr = err
        }
        assertNotNull(overflowErr)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())
    }

    @Test
    fun `downloadMediaToDir cleans up temp dir when continuation RPC throws`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val siblingMarker = File(cacheRoot, "sibling.bin").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val payload = ByteArray(90) { it.toByte() }
        val calls = AtomicInteger(0)

        val channel = RecordingHostChannel { _, params ->
            val call = calls.incrementAndGet()
            val offset = params.int("offset") ?: 0
            if (offset > 0) {
                throw HostRpcException("disconnected", "Connection lost on chunk $call")
            }
            grantedMediaResponse(
                name = "stream.mp4",
                fullBytes = payload,
                offset = 0,
                length = 30,
            )
        }

        var caught: HostRpcException? = null
        try {
            HostClient(channel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "stream.mp4",
                chunkSize = 30,
            )
        } catch (err: HostRpcException) {
            caught = err
        }

        assertNotNull(caught)
        assertEquals("disconnected", caught!!.code)
        assertTrue(mediaDirsIn(cacheRoot).isEmpty(), "RPC failure must clean up kettu-media-* temp dir")
        assertTrue(siblingMarker.exists())
    }

    @Test
    fun `downloadMediaToDir cleans up temp dir when coroutine is cancelled mid-transfer`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val payload = ByteArray(96) { it.toByte() }
        val secondChunkStarted = CompletableDeferred<Unit>()
        val holdSecondChunk = CompletableDeferred<Unit>()

        val channel = RecordingHostChannel { _, params ->
            val offset = params.int("offset") ?: 0
            if (offset == 0) {
                grantedMediaResponse(
                    name = "cancel-me.mp4",
                    fullBytes = payload,
                    offset = 0,
                    length = 32,
                )
            } else {
                secondChunkStarted.complete(Unit)
                holdSecondChunk.await()
                grantedMediaResponse(
                    name = "cancel-me.mp4",
                    fullBytes = payload,
                    offset = offset,
                    length = 32,
                )
            }
        }

        var caughtCancellation = false
        val job = launch {
            try {
                HostClient(channel).downloadMediaToDir(
                    cacheRoot = cacheRoot,
                    projectPath = "/work/app",
                    path = "cancel-me.mp4",
                    chunkSize = 32,
                )
            } catch (err: CancellationException) {
                caughtCancellation = true
                throw err
            }
        }

        secondChunkStarted.await()
        val inFlightDirs = mediaDirsIn(cacheRoot)
        assertEquals(1, inFlightDirs.size, "Temp dir should exist while streaming chunk 2")
        val inFlightDir = inFlightDirs.single()
        assertTrue(File(inFlightDir, "cancel-me.mp4").exists())

        job.cancelAndJoin()

        assertTrue(caughtCancellation, "CancellationException must propagate from downloadMediaToDir")
        assertFalse(inFlightDir.exists(), "Cancelled download must remove kettu-media-* temp dir")
        assertTrue(mediaDirsIn(cacheRoot).isEmpty())
    }

    @Test
    fun `downloadMediaToDir sanitizes traversal and blank filenames`(@TempDir tempDir: Path) = runTest {
        val cacheRoot = tempDir.toFile()
        val bytes = "abc".encodeToByteArray()

        for ((rawName, expectedName) in listOf(".." to "media", "." to "media", "   " to "media", "../dir/a.mp4" to ".._dir_a.mp4")) {
            val channel = RecordingHostChannel { _, params ->
                grantedMediaResponse(
                    name = rawName,
                    fullBytes = bytes,
                    offset = params.int("offset") ?: 0,
                    length = params.int("length") ?: 32,
                )
            }
            val (file, _) = HostClient(channel).downloadMediaToDir(
                cacheRoot = cacheRoot,
                projectPath = "/work/app",
                path = "media.mp4",
                chunkSize = 32,
            )
            assertEquals(expectedName, file.name)
            assertTrue(file.parentFile!!.name.startsWith("kettu-media-"))
            assertTrue(file.canonicalPath.startsWith(file.parentFile!!.canonicalPath))
            assertArrayEquals(bytes, file.readBytes())
        }
    }
}
