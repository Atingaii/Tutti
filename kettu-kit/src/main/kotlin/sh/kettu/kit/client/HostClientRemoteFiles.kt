package sh.kettu.kit.client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import sh.kettu.kit.remote.ClientDataLane
import sh.kettu.kit.remote.CoreLaneService
import sh.kettu.kit.remote.LaneTarget
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.MuxStreamEvent
import sh.kettu.kit.remote.DATA_LANE_FEATURE
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.long
import sh.kettu.kit.core.str
import sh.kettu.kit.model.DiscoveredLoopbackPort
import sh.kettu.kit.model.FileArchiveResult
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.HostConfigSyncState
import sh.kettu.kit.model.HostFsListDirResult
import sh.kettu.kit.model.HostFsRootsResult
import sh.kettu.kit.model.HostFsWriteResult
import sh.kettu.kit.model.HostInboxStatus
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.RawFileRead
import sh.kettu.kit.model.UserForwardsStatus
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import kotlin.coroutines.coroutineContext

// Remote raw file download (`file.read` / `file.archive`), host-wide file browsing (`fs.*`),
// port forwards & file inbox (`forwards.*` / `inbox.status`), and E2EE Cloud Sync (`sync.*`) RPCs.

private const val DEFAULT_RAW_CHUNK_BYTES = 2 * 1024 * 1024

/** Reads a chunk of raw bytes from any remote file (`file.read`). */
suspend fun HostClient.readRawFile(
    path: String,
    projectPath: String? = null,
    offset: Long = 0L,
    length: Int = DEFAULT_RAW_CHUNK_BYTES,
): RawFileRead {
    val result = channel.request(
        "file.read",
        buildJsonObject {
            put("path", path)
            if (projectPath != null) put("projectPath", projectPath)
            put("offset", offset)
            put("length", length)
        },
    ) as? JsonObject ?: throw HostRpcException("internal", "Invalid file.read response")
    when (val kind = result.str("kind")) {
        null, "granted" -> Unit
        "not_found" -> throw HostRpcException("not_found", "File not found")
        "forbidden" -> throw HostRpcException("forbidden", "Access denied")
        "is_directory" -> throw HostRpcException("invalid_params", "Path is a directory")
        else -> throw HostRpcException("internal", "Unexpected file.read response ($kind)")
    }
    val bytes = result.bytes("bytes") ?: ByteArray(0)
    val fallbackName = path.substringAfterLast('/').substringAfterLast('\\').ifEmpty { "file" }
    return RawFileRead(
        name = result.str("name") ?: fallbackName,
        size = result.long("size") ?: bytes.size.toLong(),
        mimeType = result.str("mimeType") ?: "application/octet-stream",
        offset = result.long("offset") ?: offset,
        length = result.int("length") ?: bytes.size,
        bytes = bytes,
        mtimeMs = result.double("mtimeMs"),
    )
}

/**
 * Streams a remote file in chunks into a local directory and returns `(file, filename, mimeType)`.
 *
 * When [hostId] and remote version metadata ([expectedSize] paired with [expectedMtimeMs] or
 * [expectedVersion]) are available, checks the bounded completed-download cache under [cacheRoot]
 * before issuing `file.read` and reuses a verified local copy directly with zero RPC traffic.
 */
suspend fun HostClient.downloadFileToDir(
    cacheRoot: File,
    path: String,
    projectPath: String? = null,
    chunkSize: Int = DEFAULT_RAW_CHUNK_BYTES,
    onProgress: ((received: Long, total: Long) -> Unit)? = null,
    hostId: String? = null,
    expectedSize: Long? = null,
    expectedMtimeMs: Double? = null,
    expectedVersion: String? = null,
    downloadCache: RemoteDownloadCache? = null,
): Triple<File, String, String> {
    val normalizedHostId = hostId?.trim()?.takeIf { it.isNotEmpty() }
    val cache = downloadCache ?: normalizedHostId?.let { RemoteDownloadCache(cacheRoot) }
    val requestedVersion = if (cache != null && normalizedHostId != null && expectedSize != null) {
        RemoteFileVersion(
            hostId = normalizedHostId,
            remotePath = path,
            projectPath = projectPath,
            expectedSize = expectedSize,
            mtimeMs = expectedMtimeMs,
            version = expectedVersion,
        ).takeIf { it.isCacheable }
    } else {
        null
    }

    if (cache != null && requestedVersion != null) {
        val cached = withContext(Dispatchers.IO) { cache.lookup(requestedVersion) }
        if (cached != null) {
            onProgress?.invoke(cached.size, cached.size)
            return Triple(cached.file, cached.fileName, cached.mimeType)
        }
    }

    val first = readRawFile(path = path, projectPath = projectPath, offset = 0L, length = chunkSize)
    val safeName = sanitizeDownloadedFileName(first.name)
    val totalSize = first.size
    if (totalSize < 0L) {
        throw IOException("Invalid remote file size: $totalSize")
    }

    val actualVersionToken = expectedVersion?.trim()?.takeIf { it.isNotEmpty() && expectedSize == totalSize }
    val actualMtimeMs = if (expectedMtimeMs == null && actualVersionToken != null) {
        null
    } else {
        first.mtimeMs?.takeIf { it.isFinite() && it > 0.0 }
            ?: expectedMtimeMs?.takeIf { it.isFinite() && it > 0.0 && expectedSize == totalSize }
    }
    val commitVersion = if (cache != null && normalizedHostId != null) {
        RemoteFileVersion(
            hostId = normalizedHostId,
            remotePath = path,
            projectPath = projectPath,
            expectedSize = totalSize,
            mtimeMs = actualMtimeMs,
            version = actualVersionToken,
        ).takeIf { it.isCacheable }
    } else {
        null
    }

    if (cache != null && commitVersion != null && first.bytes.size.toLong() < totalSize && commitVersion != requestedVersion) {
        val cached = withContext(Dispatchers.IO) { cache.lookup(commitVersion) }
        if (cached != null) {
            onProgress?.invoke(cached.size, cached.size)
            return Triple(cached.file, cached.fileName, cached.mimeType)
        }
    }

    val useCacheCommit = cache != null && commitVersion != null
    val stagingFile = withContext(Dispatchers.IO) {
        if (useCacheCommit) {
            cache!!.createStagingFile()
        } else {
            val dir = File(cacheRoot, "kettu-dl-${UUID.randomUUID()}").apply { mkdirs() }
            File(dir, "$safeName.part")
        }
    }
    var received = first.bytes.size.toLong()
    var remoteMutated = false
    try {
        withContext(Dispatchers.IO) {
            FileOutputStream(stagingFile).use { fos ->
                if (first.bytes.isNotEmpty()) fos.write(first.bytes)
                onProgress?.invoke(received, totalSize)
                val remote=channel as? RemoteChannel
                if(received<first.size && remote?.hasFeature(DATA_LANE_FEATURE)==true){
                    val start=received
                    try {
                        val lane=ClientDataLane.workspaceFile(remote)
                        if(lane!=null)try {
                            val stream=lane.openStream(LaneTarget.Core(CoreLaneService.FILE_TRANSFER),meta=buildJsonObject{
                                put("op","pull-file")
                                put("path",path)
                                if(projectPath!=null)put("projectPath",projectPath)
                                put("offset",start)
                                put("length",first.size-start)
                            })
                            val header=java.io.ByteArrayOutputStream()
                            var acknowledged=false
                            while(received<first.size){
                                val event=withTimeoutOrNull(30000L){stream.events.receive()}?:break
                                if(event !is MuxStreamEvent.Data)break
                                val chunk=event.data
                                var pos=0
                                if(!acknowledged){
                                    while(pos<chunk.size && chunk[pos]!=10.toByte()){
                                        require(header.size()<4096)
                                        header.write(chunk[pos++].toInt())
                                    }
                                    if(pos<chunk.size){
                                        pos++
                                        val ack=kotlinx.serialization.json.Json.parseToJsonElement(header.toString("UTF-8")) as JsonObject
                                        require(ack["ok"]==JsonPrimitive(true) && ack.long("sizeBytes")==first.size &&
                                            ack.long("offset")==start && ack.long("length")==first.size-start)
                                        acknowledged=true
                                    }
                                }
                                val n=chunk.size-pos
                                require(n<=first.size-received)
                                if(n>0){
                                    remoteMutated = true
                                    fos.write(chunk,pos,n)
                                    received+=n
                                    onProgress?.invoke(received,first.size)
                                }
                                stream.consume(chunk.size)
                            }
                        } finally {lane.close()}
                    } catch(e:CancellationException){throw e}
                    catch(_:Exception){coroutineContext.ensureActive()}
                }
                while (received < totalSize) {
                    coroutineContext.ensureActive()
                    val next = readRawFile(
                        path = path,
                        projectPath = projectPath,
                        offset = received,
                        length = chunkSize,
                    )
                    if (next.size != totalSize ||
                        (first.mtimeMs != null && next.mtimeMs != null && next.mtimeMs != first.mtimeMs)
                    ) {
                        remoteMutated = true
                    }
                    if (next.offset != received || next.size != totalSize || next.bytes.size > totalSize - received) {
                        throw IOException("Remote file changed while downloading")
                    }
                    if (next.bytes.isEmpty()) break
                    fos.write(next.bytes)
                    received += next.bytes.size.toLong()
                    onProgress?.invoke(received, totalSize)
                }
                fos.flush()
            }
        }
        if (received != totalSize) {
            throw IOException("Incomplete download for $safeName: expected $totalSize bytes, received $received")
        }
        if (useCacheCommit && !remoteMutated) {
            val committed = withContext(Dispatchers.IO) {
                cache!!.commit(
                    version = commitVersion!!,
                    stagingFile = stagingFile,
                    fileName = safeName,
                    mimeType = first.mimeType,
                )
            }
            return Triple(committed.file, committed.fileName, committed.mimeType)
        }
        val outFile = withContext(Dispatchers.IO) {
            val outDir = if (useCacheCommit) {
                File(cacheRoot, "kettu-dl-${UUID.randomUUID()}").apply { mkdirs() }
            } else {
                stagingFile.parentFile ?: cacheRoot
            }
            val target = File(outDir, safeName)
            atomicMoveFile(stagingFile, target)
            target
        }
        return Triple(outFile, safeName, first.mimeType)
    } catch (t: Throwable) {
        withContext(NonCancellable + Dispatchers.IO) {
            stagingFile.delete()
            if (!useCacheCommit) {
                stagingFile.parentFile?.takeIf { it.name.startsWith("kettu-dl-") }?.delete()
            }
        }
        throw t
    }
}

/** Packages remote paths into a streamed ZIP archive (`file.archive`). */
suspend fun HostClient.archiveFiles(
    paths: List<String>,
    projectPath: String? = null,
    filename: String? = null,
): FileArchiveResult {
    val result = channel.request(
        "file.archive",
        buildJsonObject {
            put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
            if (projectPath != null) put("projectPath", projectPath)
            if (filename != null) put("filename", filename)
        },
    ) as? JsonObject ?: throw HostRpcException("internal", "Invalid file.archive response")
    val bytes = result.bytes("bytes") ?: throw HostRpcException("internal", "Missing archive bytes")
    return FileArchiveResult(
        filename = result.str("filename") ?: filename ?: "archive.zip",
        bytes = bytes,
    )
}

// ----------------------------------------------------------------------------
// Host-wide filesystem browsing (`fs.*`)
// ----------------------------------------------------------------------------

suspend fun HostClient.fsRoots(): HostFsRootsResult = call("fs.roots")

suspend fun HostClient.fsListDir(
    path: String,
    includeHidden: Boolean = false,
): HostFsListDirResult = call(
    "fs.listDir",
    buildJsonObject {
        put("path", path)
        put("includeHidden", includeHidden)
    },
)

suspend fun HostClient.fsRead(path: String): FileContent =
    call("fs.read", buildJsonObject { put("path", path) })

/**
 * Writes UTF-8 [text] to a host filesystem file via `fs.write`.
 *
 * Pass the SHA-256 [expectedVersion] obtained from `fs.read` to detect concurrent edits on the
 * host (the host rejects with `conflict` if the file changed), or `null` to overwrite anyway.
 */
suspend fun HostClient.fsWrite(
    path: String,
    text: String,
    expectedVersion: String? = null,
): HostFsWriteResult = call(
    "fs.write",
    buildJsonObject {
        put("path", path)
        put("text", text)
        put("version", expectedVersion?.let(::JsonPrimitive) ?: JsonNull)
    },
)

suspend fun HostClient.fsMkdir(path: String) {
    send("fs.mkdir", buildJsonObject { put("path", path) })
}

suspend fun HostClient.fsRename(from: String, to: String) {
    send("fs.rename", buildJsonObject {
        put("from", from)
        put("to", to)
    })
}

/**
 * Deletes one or more host filesystem paths via `fs.delete`.
 *
 * Moves items to the host's Trash by default (`permanently = false`), or removes them
 * permanently when [permanently] is `true`.
 */
suspend fun HostClient.fsDelete(
    paths: List<String>,
    permanently: Boolean = false,
) {
    require(paths.isNotEmpty()) { "fs.delete requires at least one path" }
    send("fs.delete", buildJsonObject {
        put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
        put("permanently", permanently)
    })
}

/** Convenience single-path overload for [fsDelete]. */
suspend fun HostClient.fsDelete(
    path: String,
    permanently: Boolean = false,
) {
    fsDelete(paths = listOf(path), permanently = permanently)
}

// ----------------------------------------------------------------------------
// Remote port tunnels & file inbox (`forwards.*`, `inbox.status`)
// ----------------------------------------------------------------------------

suspend fun HostClient.forwardsStatus(): UserForwardsStatus = call("forwards.status")

suspend fun HostClient.disconnectAllForwards(): UserForwardsStatus = call("forwards.disconnectAll")

suspend fun HostClient.listLoopbackPorts(): List<DiscoveredLoopbackPort> {
    val result = channel.request("forwards.listPorts")
    val array = when (result) {
        is JsonArray -> result
        is JsonObject -> result["ports"] as? JsonArray
        else -> null
    } ?: return emptyList()
    return ModelJson.decodeFromJsonElement(array)
}

suspend fun HostClient.inboxStatus(): HostInboxStatus = call("inbox.status")

// ----------------------------------------------------------------------------
// Remote E2EE Cloud Sync management (`sync.*`)
//
// Only methods exposed in the host's remote `HOST_ADMIN_METHODS` allowlist are
// defined here. Executable gate approvals (`sync.resolveGateItems`) and 6-digit
// SAS key handoff decisions (`sync.approveKeyHandoff`, `sync.rejectKeyHandoff`)
// are intentionally host-local security boundaries and are never invoked remotely.
// ----------------------------------------------------------------------------

/** Remote `sync.*` RPC methods exposed by the host's `HOST_ADMIN_METHODS` contract. */
val REMOTE_SYNC_ADMIN_METHODS: Set<String> = setOf(
    "sync.status",
    "sync.now",
    "sync.setEnabled",
    "sync.setDomain",
    "sync.setBotPersonasBackupOnly",
    "sync.takeoverBot",
    "sync.setAutoTrustHandoff",
    "sync.setRequireExecutableGate",
    "sync.setBackend",
    "sync.handoff",
)

suspend fun HostClient.syncStatus(): HostConfigSyncState = call("sync.status")

suspend fun HostClient.syncNow(): HostConfigSyncState = call("sync.now")

suspend fun HostClient.setSyncEnabled(enabled: Boolean): HostConfigSyncState =
    call("sync.setEnabled", buildJsonObject { put("enabled", enabled) })

suspend fun HostClient.setSyncDomain(domain: String, enabled: Boolean): HostConfigSyncState =
    call(
        "sync.setDomain",
        buildJsonObject {
            put("domain", domain)
            put("enabled", enabled)
        },
    )

suspend fun HostClient.setSyncAutoTrustHandoff(enabled: Boolean): HostConfigSyncState =
    call("sync.setAutoTrustHandoff", buildJsonObject { put("enabled", enabled) })

suspend fun HostClient.setSyncRequireExecutableGate(enabled: Boolean): HostConfigSyncState =
    call("sync.setRequireExecutableGate", buildJsonObject { put("enabled", enabled) })

suspend fun HostClient.setSyncBackend(backendId: String): HostConfigSyncState =
    call("sync.setBackend", buildJsonObject { put("backendId", backendId) })

suspend fun HostClient.requestSyncKeyHandoff(targetHostId: String? = null): HostConfigSyncState =
    call(
        "sync.handoff",
        buildJsonObject {
            if (targetHostId != null) put("targetHostId", targetHostId)
        },
    )
