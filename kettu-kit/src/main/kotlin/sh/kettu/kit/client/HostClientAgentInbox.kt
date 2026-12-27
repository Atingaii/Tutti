package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.int
import sh.kettu.kit.model.AgentInboxAnswer
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.AgentInboxListStatus
import sh.kettu.kit.model.ModelJson

// ============================================================================
// HostClient RPC extensions for non-blocking Agent Inbox (`agentInbox.*`).
// Compatible with older hosts via graceful degradation on `unknown_method`.
// ============================================================================

/**
 * Lists non-blocking Agent inbox items (`agentInbox.list`).
 * Gracefully degrades to an empty list on older hosts that predate `agentInbox.*`.
 */
suspend fun HostClient.agentInboxList(
    status: AgentInboxListStatus = AgentInboxListStatus.ALL,
    limit: Int? = null,
): List<AgentInboxItem> = try {
    val params = buildJsonObject {
        put("status", status.rawValue)
        if (limit != null) put("limit", limit)
    }
    val result = channel.request("agentInbox.list", params) as? JsonObject
    val items = result?.get("items") as? JsonArray ?: return emptyList()
    items.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<AgentInboxItem>(it) }.getOrNull() }
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

/** Answers a non-blocking Agent inbox item (`agentInbox.answer`) and returns the updated item. */
suspend fun HostClient.agentInboxAnswer(
    id: String,
    answer: AgentInboxAnswer,
    label: String? = null,
): AgentInboxItem {
    val params = buildJsonObject {
        put("id", id)
        put("answer", answer.toJsonElement())
        label?.trim()?.takeIf { it.isNotEmpty() }?.let { put("label", it) }
    }
    val result = channel.request("agentInbox.answer", params) as? JsonObject
        ?: throw HostRpcException("internal", "Malformed response for agentInbox.answer")
    val itemEl = result["item"]
        ?: throw HostRpcException("internal", "Missing item in agentInbox.answer response")
    return ModelJson.decodeFromJsonElement(itemEl)
}

/** Marks a single Agent inbox item read or unread (`agentInbox.markRead`). */
suspend fun HostClient.agentInboxMarkRead(
    id: String,
    unread: Boolean = false,
): AgentInboxItem {
    val params = buildJsonObject {
        put("id", id)
        put("unread", unread)
    }
    val result = channel.request("agentInbox.markRead", params) as? JsonObject
        ?: throw HostRpcException("internal", "Malformed response for agentInbox.markRead")
    val itemEl = result["item"]
        ?: throw HostRpcException("internal", "Missing item in agentInbox.markRead response")
    return ModelJson.decodeFromJsonElement(itemEl)
}

/**
 * Marks all unread Agent inbox items on this host as read (`agentInbox.markAllRead`).
 * Gracefully degrades to `0` on older hosts.
 */
suspend fun HostClient.agentInboxMarkAllRead(): Int = try {
    val result = channel.request("agentInbox.markAllRead", JsonObject(emptyMap())) as? JsonObject
    result?.int("count") ?: 0
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) 0 else throw e
}

/** Defers an open Agent inbox item until [untilMs] (or host default 1h when null) (`agentInbox.later`). */
suspend fun HostClient.agentInboxLater(
    id: String,
    untilMs: Long? = null,
): AgentInboxItem {
    val params = buildJsonObject {
        put("id", id)
        if (untilMs != null) put("until", untilMs)
    }
    val result = channel.request("agentInbox.later", params) as? JsonObject
        ?: throw HostRpcException("internal", "Malformed response for agentInbox.later")
    val itemEl = result["item"]
        ?: throw HostRpcException("internal", "Missing item in agentInbox.later response")
    return ModelJson.decodeFromJsonElement(itemEl)
}

/** Reopens a completed Agent inbox item back to open status (`agentInbox.reopen`). */
suspend fun HostClient.agentInboxReopen(id: String): AgentInboxItem {
    val result = channel.request(
        "agentInbox.reopen",
        buildJsonObject { put("id", id) },
    ) as? JsonObject ?: throw HostRpcException("internal", "Malformed response for agentInbox.reopen")
    val itemEl = result["item"]
        ?: throw HostRpcException("internal", "Missing item in agentInbox.reopen response")
    return ModelJson.decodeFromJsonElement(itemEl)
}

/** Archives an open Agent inbox item silently (`agentInbox.archive`). */
suspend fun HostClient.agentInboxArchive(id: String): AgentInboxItem {
    val result = channel.request(
        "agentInbox.archive",
        buildJsonObject { put("id", id) },
    ) as? JsonObject ?: throw HostRpcException("internal", "Malformed response for agentInbox.archive")
    val itemEl = result["item"]
        ?: throw HostRpcException("internal", "Missing item in agentInbox.archive response")
    return ModelJson.decodeFromJsonElement(itemEl)
}

/**
 * Bulk-archives open report notices on this host (`agentInbox.archiveReports`).
 * Gracefully degrades to `0` on older hosts.
 */
suspend fun HostClient.agentInboxArchiveReports(
    autoGeneratedOnly: Boolean = false,
): Int = try {
    val params = if (autoGeneratedOnly) {
        buildJsonObject { put("autoGeneratedOnly", true) }
    } else {
        JsonObject(emptyMap())
    }
    val result = channel.request("agentInbox.archiveReports", params) as? JsonObject
    result?.int("count") ?: 0
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) 0 else throw e
}
