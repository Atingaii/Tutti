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
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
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
    val bytes = result.bytes("bytes") ?: ByteArray(0)
    return RawFileRead(
        name = result.str("name") ?: path.substringAfterLast('/').ifEmpty { "file" },
        size = result.long("size") ?: bytes.size.toLong(),
        mimeType = result.str("mimeType") ?: "application/octet-stream",
        offset = result.long("offset") ?: offset,
        length = result.int("length") ?: bytes.size,
        bytes = bytes,
        mtimeMs = result.double("mtimeMs"),
    )
}

/** Streams a remote file in chunks into a local directory and returns `(file, filename, mimeType)`. */
suspend fun HostClient.downloadFileToDir(
    cacheRoot: File,
    path: String,
    projectPath: String? = null,
    chunkSize: Int = DEFAULT_RAW_CHUNK_BYTES,
    onProgress: ((received: Long, total: Long) -> Unit)? = null,
): Triple<File, String, String> {
    val first = readRawFile(path = path, projectPath = projectPath, offset = 0L, length = chunkSize)
    val safeName = first.name.replace('/', '_').replace('\\', '_').takeUnless { it.isBlank() || it=="." || it==".." } ?: "file"
    val outFile = withContext(Dispatchers.IO) {
        val dir = File(cacheRoot, "kettu-dl-${UUID.randomUUID()}").apply { mkdirs() }
        File(dir, safeName)
    }
    try {
        withContext(Dispatchers.IO) {
            FileOutputStream(outFile).use { fos ->
                fos.write(first.bytes)
                var received = first.bytes.size.toLong()
                onProgress?.invoke(received,first.size)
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
                while(received<first.size){
                    coroutineContext.ensureActive()
                    val next=readRawFile(path,projectPath,received,chunkSize)
                    check(next.offset==received && next.size==first.size && next.bytes.isNotEmpty() && next.bytes.size<=first.size-received)
                    fos.write(next.bytes)
                    received+=next.bytes.size
                    onProgress?.invoke(received,first.size)
                }
                check(received==first.size)
            }
        }
        return Triple(outFile,safeName,first.mimeType)
    } catch(error:Throwable){
        outFile.delete()
        outFile.parentFile?.delete()
        throw error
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

suspend fun HostClient.fsWrite(
    path: String,
    text: String,
    expectedVersion: String? = null,
): HostFsWriteResult = call(
    "fs.write",
    buildJsonObject {
        put("path", path)
        put("text", text)
        if (expectedVersion != null) put("expectedVersion", expectedVersion)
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

suspend fun HostClient.fsDelete(path: String, trash: Boolean = true) {
    send("fs.delete", buildJsonObject {
        put("path", path)
        put("trash", trash)
    })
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
// ----------------------------------------------------------------------------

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

suspend fun HostClient.resolveSyncGateItems(
    approveIds: List<String>,
    rejectIds: List<String>,
): HostConfigSyncState = call(
    "sync.resolveGateItems",
    buildJsonObject {
        put("approveIds", JsonArray(approveIds.map { JsonPrimitive(it) }))
        put("rejectIds", JsonArray(rejectIds.map { JsonPrimitive(it) }))
    },
)

suspend fun HostClient.approveSyncKeyHandoff(requestId: String): HostConfigSyncState =
    call("sync.approveKeyHandoff", buildJsonObject { put("requestId", requestId) })

suspend fun HostClient.rejectSyncKeyHandoff(requestId: String): HostConfigSyncState =
    call("sync.rejectKeyHandoff", buildJsonObject { put("requestId", requestId) })
