package sh.kettu.kit.client

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.CommandOrigin
import sh.kettu.kit.model.KettuRole
import sh.kettu.kit.model.RoleSuggests

/** Read the body on selection. Keep the file revision and session hints for edits only. */
@Serializable
data class BotTemplate(
    val slug: String,
    val title: String,
    val body: String,
    val description: String = "",
    val version: String? = null,
    val suggests: RoleSuggests = RoleSuggests(),
    val needs: Needs = Needs(),
) {
    @Serializable
    data class Needs(val skills: List<String> = emptyList(), val mcp: List<String> = emptyList())
}

suspend fun HostClient.botTemplate(role: KettuRole): BotTemplate {
    val draft = call<BotTemplate>("roles.read", buildJsonObject { put("name", role.ref) })
    if ((draft.version != null) != (role.origin == CommandOrigin.User) ||
        (role.version != null && draft.version != role.version) ||
        (role.ref != draft.slug && role.ref != role.origin.qualifier + ":" + draft.slug) ||
        role.title != draft.title
    ) {
        throw HostRpcException("template_changed", "The role template has changed.")
    }
    return draft
}

suspend fun HostClient.botInstructions(role: KettuRole): String = botTemplate(role).body

/** A create never carries a version, so a concurrent name collision cannot replace a file. */
suspend fun HostClient.createBotTemplate(slug: String, title: String, description: String, body: String) =
    saveBotTemplate(BotTemplate(slug = slug, title = title, description = description, body = body))

suspend fun HostClient.updateBotTemplate(source: BotTemplate, title: String, description: String, body: String) {
    require(!source.version.isNullOrBlank())
    saveBotTemplate(source.copy(title = title, description = description, body = body))
}

private suspend fun HostClient.saveBotTemplate(draft: BotTemplate) {
    send("roles.save", buildJsonObject {
        put("slug", draft.slug)
        draft.version?.let { put("version", it) }
        put("title", draft.title)
        put("description", draft.description)
        put("body", draft.body)
        put("suggests", buildJsonObject {
            draft.suggests.agent?.let { put("agent", it) }
            draft.suggests.model?.let { put("model", it) }
            draft.suggests.effort?.let { put("effort", it) }
        })
        put("needs", buildJsonObject {
            put("skills", JsonArray(draft.needs.skills.map(::JsonPrimitive)))
            put("mcp", JsonArray(draft.needs.mcp.map(::JsonPrimitive)))
        })
    })
}

suspend fun HostClient.deleteBotTemplate(source: BotTemplate) {
    val version = requireNotNull(source.version?.takeIf { it.isNotBlank() })
    send("roles.delete", buildJsonObject {
        put("slug", source.slug)
        put("version", version)
    })
}
