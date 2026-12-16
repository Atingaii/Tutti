package sh.kettu.kit.account

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull

/** A node ticket never belongs in paired host storage or diagnostics. */
class WorkspaceGrant private constructor(
    val url: String,
    internal val token: String,
    val priority: Int,
    val hosts: Map<String, Int>,
) {
    companion object {
        private val allowed = Regex("""https://[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?\.relay\.sparkon\.cn""")
        private val grant = Regex("""kr1\.[\w-]+\.[\w-]+""")
        private val hostId = Regex("[a-z2-7]{26}")

        internal fun legs(value: JsonElement?): Map<String, Int> {
            val hosts = mutableMapOf<String, Int>()
            for ((id, ms) in (value as? JsonObject).orEmpty()) {
                val leg = (ms as? JsonPrimitive)?.intOrNull ?: continue
                if (hostId.matches(id) && leg in 0..60000) hosts[id] = leg
            }
            return hosts
        }

        internal fun parse(value: JsonElement?): List<WorkspaceGrant> {
            val edges = (value as? JsonArray) ?: return emptyList()
            return edges.take(7).mapNotNull { item ->
                val node = item as? JsonObject ?: return@mapNotNull null
                val url = (node["url"] as? JsonPrimitive)?.content ?: return@mapNotNull null
                val token = (node["token"] as? JsonPrimitive)?.content ?: return@mapNotNull null
                val priority = (node["priority"] as? JsonPrimitive)?.intOrNull ?: return@mapNotNull null
                if (priority !in 0..100 || !allowed.matches(url) || token.length > 2048 || !grant.matches(token)) {
                    return@mapNotNull null
                }
                val hosts = legs(node["hosts"])
                WorkspaceGrant(url, token, priority, hosts)
            }.distinctBy { it.url }
        }
    }
}
