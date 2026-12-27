package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.bytesVal
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ArtifactConsent
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactExportFiles
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.ArtifactTypeName
import sh.kettu.kit.model.CloudflareAccountChoice
import sh.kettu.kit.model.CloudflareConnection
import sh.kettu.kit.model.CommentAnchor
import sh.kettu.kit.model.CommentThread
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.ShareAccess
import sh.kettu.kit.model.SharingFailureException
import sh.kettu.kit.model.SharingStatus
import sh.kettu.kit.model.SharingTarget
import sh.kettu.kit.model.VersionSummary
import java.util.Base64

// ============================================================================
// Artifacts 读写、版本、批注、导出、页面运行时与 Sharing 发布 RPC
// （1:1 对照 HostClient+Artifacts.swift / Sharing.swift）
// ============================================================================

private fun knownArtifactTypesJson(): JsonArray =
    JsonArray(ArtifactTypeName.knownRawValues.map(::JsonPrimitive))

suspend fun HostClient.artifacts(deleted: Boolean = false): List<ArtifactSummary> {
    val params = buildJsonObject {
        if (deleted) put("deleted", true)
        put("types", knownArtifactTypesJson())
    }
    val list = channel.request("artifacts.list", params) as? JsonArray ?: return emptyList()
    return list.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<ArtifactSummary>(it) }.getOrNull() }
}

suspend fun HostClient.readArtifact(id: String, version: Int? = null): ArtifactContent =
    call("artifacts.read", buildJsonObject {
        put("id", id)
        if (version != null) put("version", version)
        put("types", knownArtifactTypesJson())
    })

suspend fun HostClient.artifactFile(id: String, version: Int, path: String): ByteArray {
    val result = channel.request(
        "artifacts.file",
        buildJsonObject {
            put("id", id)
            put("version", version)
            put("path", path)
        },
    ) as? JsonObject
    return result.bytes("bytes")
        ?: throw HostRpcException("failed", "主机未返回有效的文件字节内容: $path")
}

suspend fun HostClient.artifactVersions(id: String): List<VersionSummary> {
    val list = channel.request("artifacts.versions", buildJsonObject { put("id", id) }) as? JsonArray
        ?: return emptyList()
    return list.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<VersionSummary>(it) }.getOrNull() }
}

suspend fun HostClient.renameArtifact(id: String, title: String) {
    send("artifacts.rename", buildJsonObject {
        put("id", id)
        put("title", title)
    })
}

suspend fun HostClient.deleteArtifact(id: String, permanently: Boolean = false) {
    send("artifacts.delete", buildJsonObject {
        put("id", id)
        if (permanently) put("permanently", true)
    })
}

suspend fun HostClient.undeleteArtifact(id: String) {
    send("artifacts.undelete", buildJsonObject { put("id", id) })
}

suspend fun HostClient.restoreArtifactVersion(id: String, version: Int, baseVersion: Int): Int {
    val result = channel.request(
        "artifacts.restoreVersion",
        buildJsonObject {
            put("id", id)
            put("version", version)
            put("baseVersion", baseVersion)
        },
    ) as? JsonObject
    return result?.int("version") ?: (baseVersion + 1)
}

suspend fun HostClient.watchArtifact(id: String) {
    send("artifacts.watch", buildJsonObject { put("id", id) })
}

suspend fun HostClient.unwatchArtifact(id: String) {
    send("artifacts.unwatch", buildJsonObject { put("id", id) })
}

// ----------------------------------------------------------------------------
// 批注线程
// ----------------------------------------------------------------------------

suspend fun HostClient.artifactComments(id: String): List<CommentThread> {
    val list = channel.request("artifacts.comments", buildJsonObject { put("id", id) }) as? JsonArray
        ?: return emptyList()
    return list.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<CommentThread>(it) }.getOrNull() }
}

suspend fun HostClient.comment(id: String, anchor: CommentAnchor, body: String): CommentThread =
    call("artifacts.comment", buildJsonObject {
        put("id", id)
        put("anchor", anchor.toWireJson())
        put("body", body)
    })

suspend fun HostClient.reply(id: String, threadId: String, body: String): CommentThread =
    call("artifacts.reply", buildJsonObject {
        put("id", id)
        put("threadId", threadId)
        put("body", body)
    })

suspend fun HostClient.resolve(id: String, threadId: String, resolved: Boolean): CommentThread =
    call("artifacts.resolve", buildJsonObject {
        put("id", id)
        put("threadId", threadId)
        put("resolved", resolved)
    })

suspend fun HostClient.markSent(id: String, threadIds: List<String>, sessionId: String) {
    send("artifacts.markSent", buildJsonObject {
        put("id", id)
        put("threadIds", JsonArray(threadIds.map { JsonPrimitive(it) }))
        put("sessionId", sessionId)
    })
}

// ----------------------------------------------------------------------------
// 导出 PDF / docx / md / pptx
// ----------------------------------------------------------------------------

/**
 * Requests a typed artifact (`document`, `slides`, or `sheet`) printed as PDF bytes by a desktop
 * host. Plain `WEB` and `CANVAS` artifacts are not supported by `artifacts.printPdf` and must be
 * printed locally by the client's WebView.
 */
suspend fun HostClient.printArtifactPdf(id: String, version: Int): ByteArray {
    val raw = channel.request(
        "artifacts.printPdf",
        buildJsonObject {
            put("id", id)
            put("version", version)
        },
    )
    return raw.bytesVal()
        ?: throw HostRpcException("internal", "主机对 artifacts.printPdf 返回了无效数据")
}

suspend fun HostClient.exportArtifact(id: String, version: Int, format: String): ArtifactExportFiles {
    val result = channel.request(
        "artifacts.export",
        buildJsonObject {
            put("id", id)
            put("version", version)
            put("format", format)
        },
    ) as? JsonObject ?: throw HostRpcException("internal", "主机对 artifacts.export 返回了无效响应")
    val filesArr = result["files"] as? JsonArray ?: JsonArray(emptyList())
    val files = filesArr.mapNotNull { el ->
        val obj = el as? JsonObject ?: return@mapNotNull null
        val path = obj.str("path") ?: return@mapNotNull null
        val bytes = obj.bytes("bytes") ?: return@mapNotNull null
        ArtifactExportFiles.ExportedFile(path = path, data = bytes)
    }
    return ArtifactExportFiles(title = result.str("title") ?: "", files = files)
}

// ----------------------------------------------------------------------------
// 页面权限与运行时 Frame 桥接
// ----------------------------------------------------------------------------

suspend fun HostClient.artifactConsents(): List<ArtifactConsent> {
    val list = channel.request("artifacts.consents") as? JsonArray ?: return emptyList()
    return list.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<ArtifactConsent>(it) }.getOrNull() }
}

suspend fun HostClient.revokeConsent(artifactId: String) {
    send("artifacts.revokeConsent", buildJsonObject { put("id", artifactId) })
}

suspend fun HostClient.openFrame(artifactId: String): String {
    val result = channel.request("artifacts.openFrame", buildJsonObject { put("id", artifactId) }) as? JsonObject
    return result?.str("path") ?: throw HostRpcException("invalid", "主机未能打开 Artifact 运行帧")
}

suspend fun HostClient.closeFrame(path: String) {
    send("artifacts.closeFrame", buildJsonObject { put("path", path) })
}

suspend fun HostClient.frameRuntime(
    path: String,
    message: JsonElement,
    stream: String? = null,
): JsonElement {
    return channel.request("artifacts.frameRuntime", buildJsonObject {
        put("path", path)
        put("message", message)
        if (stream != null) put("stream", stream)
    }) ?: JsonNull
}

suspend fun HostClient.answerConsent(requestId: String, allow: Boolean) {
    send("artifacts.consent", buildJsonObject {
        put("requestId", requestId)
        put("allow", allow)
    })
}

// ----------------------------------------------------------------------------
// Artifact Sharing（Kettu Cloud / Cloudflare 发布管理）
// ----------------------------------------------------------------------------

private fun parseSharingFailure(result: JsonObject?): SharingFailureException =
    SharingFailureException(
        reason = result?.str("failed") ?: "failed",
        detailMessage = result?.str("message"),
    )

private suspend fun HostClient.sharingAction(method: String, params: JsonObject): SharingStatus {
    val result = channel.request(method, params) as? JsonObject
    val statusEl = result?.get("status")
    if (statusEl != null && statusEl !is JsonNull) {
        return ModelJson.decodeFromJsonElement(statusEl)
    }
    throw parseSharingFailure(result)
}

suspend fun HostClient.publishes(): Boolean {
    val info = channel.request("host.info") as? JsonObject
    return info?.bool("sharing") == true
}

suspend fun HostClient.sharingStatus(): SharingStatus = call("sharing.status")

suspend fun HostClient.publish(
    id: String,
    version: Int,
    access: ShareAccess,
    target: SharingTarget = SharingTarget.KETTU,
    code: String? = null,
): SharingStatus {
    val isCf = target == SharingTarget.CLOUDFLARE
    return sharingAction("sharing.publish", buildJsonObject {
        put("id", id)
        put("version", version)
        put("target", if (isCf) "cloudflare" else "kettu")
        put("access", if (isCf) ShareAccess.PUBLIC.rawValue else access.rawValue)
        if (!isCf && access == ShareAccess.CODE && code != null) {
            put("code", code)
        }
    })
}

suspend fun HostClient.updatePublished(id: String, version: Int): SharingStatus =
    sharingAction("sharing.update", buildJsonObject {
        put("id", id)
        put("version", version)
    })

suspend fun HostClient.setShareAccess(
    id: String,
    access: ShareAccess,
    code: String? = null,
): SharingStatus =
    sharingAction("sharing.setAccess", buildJsonObject {
        put("id", id)
        put("access", access.rawValue)
        if (access == ShareAccess.CODE && code != null) {
            put("code", code)
        }
    })

suspend fun HostClient.setShareCode(id: String, code: String): SharingStatus =
    sharingAction("sharing.setCode", buildJsonObject {
        put("id", id)
        put("code", code)
    })

suspend fun HostClient.newShareCode(id: String): SharingStatus =
    sharingAction("sharing.newCode", buildJsonObject { put("id", id) })

suspend fun HostClient.unpublish(id: String): SharingStatus =
    sharingAction("sharing.unpublish", buildJsonObject { put("id", id) })

suspend fun HostClient.setAutoPublish(enabled: Boolean): SharingStatus =
    sharingAction("sharing.setAuto", buildJsonObject { put("enabled", enabled) })

suspend fun HostClient.refreshSharing(): SharingStatus = call("sharing.refresh")

suspend fun HostClient.connectCloudflare(token: String, accountId: String? = null): CloudflareConnection {
    val result = channel.request("sharing.connect", buildJsonObject {
        put("token", token)
        put("accountId", accountId?.let { JsonPrimitive(it) } ?: JsonNull)
    }) as? JsonObject
    val accountsEl = result?.get("accounts") as? JsonArray
    if (accountsEl != null) {
        val choices = accountsEl.mapNotNull {
            runCatching { ModelJson.decodeFromJsonElement<CloudflareAccountChoice>(it) }.getOrNull()
        }
        return CloudflareConnection.Choose(choices)
    }
    val statusEl = result?.get("status")
    if (statusEl != null && statusEl !is JsonNull) {
        return CloudflareConnection.Connected(ModelJson.decodeFromJsonElement(statusEl))
    }
    throw parseSharingFailure(result)
}

suspend fun HostClient.removeCloudflare(): SharingStatus = call("sharing.remove")

/** 校验 Cloudflare API Token 字符范围与长度是否符合主机要求。 */
fun isCloudflareToken(token: String): Boolean {
    val bytes = token.toByteArray(Charsets.UTF_8)
    return bytes.size in 1..256 && bytes.all { (it.toInt() and 0xFF) in 0x21..0x7E }
}

suspend fun HostClient.openSharedLink(id: String): String {
    val result = channel.request("sharing.openLink", buildJsonObject { put("id", id) }) as? JsonObject
    val url = result?.str("url")
    if (!url.isNullOrEmpty()) return url
    throw parseSharingFailure(result)
}

suspend fun HostClient.shareVisitors(id: String): Int? {
    val raw = channel.request("sharing.visitors", buildJsonObject { put("id", id) })
    return (raw as? JsonPrimitive)?.content?.toIntOrNull()
}
