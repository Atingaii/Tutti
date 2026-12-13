package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.SessionSwarmState
import sh.kettu.kit.model.SwarmBadgeSummary
import sh.kettu.kit.model.SwarmMemberInfo
import sh.kettu.kit.model.SwarmSnapshot

/**
 * Swarm RPC helpers reading from `sessions.snapshot`, `sessions.list`, and `sessions.send`
 * (1:1 parity with iOS `HostClient+Swarm.swift`).
 */

/**
 * Loads the live swarm snapshot for [sessionId] from `sessions.snapshot`.
 *
 * When [sessionId] is a swarm worker session (no direct `session.swarm`, only `session.subagent.swarmMember`),
 * automatically follows `coordinatorSessionId` (or `session.parentId`) to load the coordinator's live swarm board.
 */
suspend fun HostClient.sessionSwarmState(sessionId: String): SessionSwarmState {
    val raw = channel.request(
        "sessions.snapshot",
        buildJsonObject { put("sessionId", sessionId) },
    ) as? JsonObject ?: return SessionSwarmState()

    val sessionObj = raw["session"] as? JsonObject ?: return SessionSwarmState()
    val directSwarm = parseSwarmFromSession(sessionObj)
    val memberInfo = parseMemberInfoFromSession(sessionObj)

    if (directSwarm != null) {
        return SessionSwarmState(
            swarm = directSwarm,
            memberInfo = memberInfo,
            resolvedCoordinatorSessionId = directSwarm.coordinatorSessionId ?: sessionId,
        )
    }

    val coordinatorId = memberInfo?.coordinatorSessionId ?: sessionObj.str("parentId")
    if (memberInfo != null && !coordinatorId.isNullOrEmpty() && coordinatorId != sessionId) {
        val parentRaw = runCatching {
            channel.request(
                "sessions.snapshot",
                buildJsonObject { put("sessionId", coordinatorId) },
            ) as? JsonObject
        }.getOrNull()
        val parentSession = parentRaw?.get("session") as? JsonObject
        val parentSwarm = parentSession?.let(::parseSwarmFromSession)
        return SessionSwarmState(
            swarm = parentSwarm,
            memberInfo = memberInfo,
            resolvedCoordinatorSessionId = coordinatorId,
        )
    }

    return SessionSwarmState(
        swarm = null,
        memberInfo = memberInfo,
        resolvedCoordinatorSessionId = coordinatorId,
    )
}

/**
 * Scans `sessions.list` to extract compact swarm badge summaries (`active / total`) per session ID.
 * Supports both legacy JSON array responses and `session-list-delta` object responses.
 */
suspend fun HostClient.sessionSwarmBadges(): Map<String, SwarmBadgeSummary> {
    val raw = try {
        channel.request("sessions.list", JsonObject(emptyMap()))
    } catch (e: HostRpcException) {
        if (e.isMethodUnavailable) return emptyMap() else throw e
    }
    val list = when (raw) {
        is JsonArray -> raw
        is JsonObject -> raw["changed"] as? JsonArray ?: raw["sessions"] as? JsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }
    val badges = LinkedHashMap<String, SwarmBadgeSummary>()
    for (el in list) {
        val obj = el as? JsonObject ?: continue
        val id = obj.str("id") ?: continue
        val swarmEl = obj["swarm"] as? JsonObject ?: continue
        val active = swarmEl.int("active")
        val total = swarmEl.int("total")
        if (active != null && total != null) {
            badges[id] = SwarmBadgeSummary(
                active = active,
                total = total,
                title = swarmEl.str("title"),
            )
        } else {
            val snap = runCatching { ModelJson.decodeFromJsonElement<SwarmSnapshot>(swarmEl) }.getOrNull()
            if (snap != null) {
                badges[id] = snap.badgeSummary
            }
        }
    }
    return badges
}

/** Sends a direct message into a swarm member's own session via `sessions.send`. */
suspend fun HostClient.sendSwarmDirectMessage(
    memberSessionId: String,
    text: String,
) {
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return
    send(
        "sessions.send",
        buildJsonObject {
            put("sessionId", memberSessionId)
            put(
                "content",
                JsonArray(
                    listOf(
                        buildJsonObject {
                            put("type", "text")
                            put("text", trimmed)
                        },
                    ),
                ),
            )
        },
    )
}

private fun parseSwarmFromSession(sessionObj: JsonObject): SwarmSnapshot? {
    val swarmEl = sessionObj["swarm"]?.takeIf { it !is JsonNull } ?: return null
    return runCatching { ModelJson.decodeFromJsonElement<SwarmSnapshot>(swarmEl) }.getOrNull()
}

private fun parseMemberInfoFromSession(sessionObj: JsonObject): SwarmMemberInfo? {
    val subagent = sessionObj["subagent"] as? JsonObject ?: return null
    val infoEl = subagent["swarmMember"]?.takeIf { it !is JsonNull } ?: return null
    return runCatching { ModelJson.decodeFromJsonElement<SwarmMemberInfo>(infoEl) }.getOrNull()
}
