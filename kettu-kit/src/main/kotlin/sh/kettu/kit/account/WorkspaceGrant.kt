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
    val name: String,
    val hosts: Map<String, Int>,
    val online: Boolean,
    val bulk: Boolean,
    val penalty: Int,
) {
    companion object {
        private val allowed = Regex("""https://[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?\.relay\.sparkon\.cn""")
        private val grant = Regex("""kr1\.[\w-]+\.[\w-]+""")
        private val hostId = Regex("[a-z2-7]{26}")

        // Mirror the workspace allowlist. Never resolve a name or a noncanonical address.
        private fun publicIpv4(url: String): Boolean {
            if (!url.startsWith("https://") || url.length > 23) return false
            val octets = url.removePrefix("https://").split('.')
            if (octets.size != 4) return false
            val (a, b, c) = octets.map {
                val n = it.toIntOrNull() ?: return false
                if (n !in 0..255 || it != n.toString()) return false
                n
            }
            return a in 1..223 && a != 10 && a != 127 &&
                !(a == 100 && b in 64..127) && !(a == 169 && b == 254) &&
                !(a == 172 && b in 16..31) &&
                !(a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))) &&
                !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
                !(a == 203 && b == 0 && c == 113)
        }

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
                if (priority !in 0..100 || (!allowed.matches(url) && !publicIpv4(url)) || token.length > 2048 || !grant.matches(token)) {
                    return@mapNotNull null
                }
                val hosts = legs(node["hosts"])
                val name = (node["name"] as? JsonPrimitive)?.content?.take(48)?.takeIf { it.isNotBlank() } ?: url
                WorkspaceGrant(url, token, priority, name, hosts, node["online"]?.toString() != "false",
                    node["bulk"]?.toString() == "true", (node["penaltyMs"] as? JsonPrimitive)?.intOrNull?.coerceIn(0,500) ?: 0)
            }.distinctBy { it.url }
        }
    }
}
