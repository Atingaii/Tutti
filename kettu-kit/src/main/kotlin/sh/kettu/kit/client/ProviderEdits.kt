package sh.kettu.kit.client

import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderSyncApplyInput
import sh.kettu.kit.model.ProviderUpdatePatch

// Changes to one model provider on the computer. The computer replaces a provider's models and its
// addresses as a whole, so every change is made on what it has at that moment, never on what a page
// read before, and one change waits for the one ahead of it. The models stay as the computer sent
// them, since writing back only the fields this app knows would drop the others.

/** Why a change was not made. */
enum class ProviderSaveProblem {
    /** The computer's provider could not be read, so nothing was written. */
    UNREAD,
    PROVIDER_GONE,
    MODEL_GONE,
    MODEL_EXISTS,

    /** The computer did not take the change. */
    FAILED,
}

/** How a change went, with what the computer has now when it said so. */
data class ProviderSaveOutcome(
    val provider: HostModelProvider? = null,
    val problem: ProviderSaveProblem? = null,
    val error: Throwable? = null,
)

/** What a change writes, given what the computer has; no patch when there is nothing to write. */
class ProviderEditPlan(val patch: JsonObject? = null, val problem: ProviderSaveProblem? = null)

/** One change the user made to a provider. */
fun interface ProviderEdit {
    /** [latest] is the provider as the computer sent it. */
    fun plan(latest: JsonObject): ProviderEditPlan
}

/** Changes settings the computer keeps one by one. */
fun providerSettingEdit(patch: ProviderUpdatePatch): ProviderEdit = ProviderEdit { ProviderEditPlan(patch.toJson()) }

fun modelEnabledEdit(modelId: String, enabled: Boolean): ProviderEdit =
    modelEdit(modelId) { JsonObject(it + ("enabled" to JsonPrimitive(enabled))) }

fun modelContextEdit(modelId: String, contextWindow: Int?): ProviderEdit = modelEdit(modelId) {
    // The mark says the length is from public data; with it the computer would not keep the user's own.
    JsonObject(it - "contextFilled" + ("contextWindow" to (contextWindow?.let(::JsonPrimitive) ?: JsonNull)))
}

fun addModelEdit(model: ProviderModel): ProviderEdit = ProviderEdit { latest ->
    val models = latest.models()
    if (models.any { it.str("id") == model.id }) return@ProviderEdit ProviderEditPlan(problem = ProviderSaveProblem.MODEL_EXISTS)
    ProviderEditPlan(
        buildJsonObject {
            put("models", JsonArray(models + ModelJson.encodeToJsonElement(model)))
            // A computer that knows the field refuses a model that was added there in between.
            put("addedModelIds", JsonArray(listOf(JsonPrimitive(model.id))))
        },
    )
}

fun removeModelEdit(modelId: String): ProviderEdit = ProviderEdit { latest ->
    val models = latest.models()
    val kept = models.filter { it.str("id") != modelId }
    if (kept.size == models.size) ProviderEditPlan() else modelsPlan(kept)
}

/** Changes the addresses that were typed over [shown]; one left empty is removed. */
fun addressEdit(typed: ProviderEndpoints, shown: ProviderEndpoints): ProviderEdit = ProviderEdit { latest ->
    val next = (latest["endpoints"] as? JsonObject).orEmpty().toMutableMap()
    var changed = false
    fun take(key: String, address: String?, before: String?) {
        val value = address.orEmpty().trim()
        if (value == before.orEmpty().trim()) return
        changed = true
        if (value.isEmpty()) next.remove(key) else next[key] = JsonPrimitive(value)
    }
    take("anthropic", typed.anthropic, shown.anthropic)
    take("chat", typed.chat, shown.chat)
    take("responses", typed.responses, shown.responses)
    if (changed) ProviderEditPlan(buildJsonObject { put("endpoints", JsonObject(next)) }) else ProviderEditPlan()
}

/** What an address field shows once the computer has [next]: what the user typed over [shown] stays. */
fun rebasedAddress(typed: String, shown: String?, next: String?): String =
    if (typed.trim() == shown.orEmpty().trim()) next.orEmpty() else typed

private fun modelEdit(modelId: String, change: (JsonObject) -> JsonObject): ProviderEdit = ProviderEdit { latest ->
    val models = latest.models()
    if (models.none { it.str("id") == modelId }) return@ProviderEdit ProviderEditPlan(problem = ProviderSaveProblem.MODEL_GONE)
    modelsPlan(
        models.map { if (it.str("id") == modelId) JsonObject(change(it) + ("userModified" to JsonPrimitive(true))) else it },
    )
}

private fun modelsPlan(models: List<JsonObject>) = ProviderEditPlan(buildJsonObject { put("models", JsonArray(models)) })

/** Throws when a model cannot be read: saving the rest would remove it. */
private fun JsonObject.models(): List<JsonObject> = (this["models"] as? JsonArray)?.map { model ->
    (model as? JsonObject)?.takeIf { !it.str("id").isNullOrEmpty() } ?: throw unreadable()
} ?: throw unreadable()

private fun unreadable() = HostRpcException("internal", "The computer sent a provider this app cannot read.")

/**
 * Saves changes to one computer's providers, one at a time and in the order asked. One that has
 * begun is finished when the page that asked for it goes.
 */
class ProviderSaves(private val client: HostClient) {
    private val queue = Mutex()

    /** Runs [work] once the changes ahead of it are done. */
    suspend fun <T> inTurn(work: suspend () -> T): T = queue.withLock { work() }

    /** The provider after the changes under way, or null when the computer has it no longer. */
    suspend fun read(providerId: String): HostModelProvider? = inTurn { readNow(providerId)?.let(::decode) }

    suspend fun save(providerId: String, edit: ProviderEdit): ProviderSaveOutcome = change(providerId) { latest ->
        val plan = try {
            edit.plan(latest)
        } catch (e: HostRpcException) {
            return@change ProviderSaveOutcome(problem = ProviderSaveProblem.UNREAD, error = e)
        }
        val patch = plan.patch ?: return@change ProviderSaveOutcome(decode(latest), plan.problem)
        ProviderSaveOutcome(
            client.call<HostModelProvider>(
                "providers.update",
                buildJsonObject {
                    put("providerId", providerId)
                    put("patch", patch)
                },
            ),
        )
    }

    /** Saves a new key, or removes the one saved when [apiKey] is null. */
    suspend fun saveKey(providerId: String, apiKey: String?): ProviderSaveOutcome = change(providerId) {
        ProviderSaveOutcome(
            if (apiKey == null) client.clearProviderApiKey(providerId) else client.setProviderApiKey(providerId, apiKey),
        )
    }

    /** Adds the models a sync found. The computer does that on the models it has then. */
    suspend fun applySync(input: ProviderSyncApplyInput): ProviderSaveOutcome = change(input.providerId) {
        ProviderSaveOutcome(client.applyProviderModelSync(input))
    }

    /** Removes the provider; [ProviderSaveProblem.PROVIDER_GONE] is what is wanted here. */
    suspend fun remove(providerId: String): ProviderSaveOutcome = change(providerId) {
        client.removeProvider(providerId)
        ProviderSaveOutcome()
    }

    private suspend fun change(
        providerId: String,
        write: suspend (latest: JsonObject) -> ProviderSaveOutcome,
    ): ProviderSaveOutcome = withContext(NonCancellable) {
        inTurn {
            val latest = try {
                readNow(providerId)
            } catch (e: Exception) {
                return@inTurn ProviderSaveOutcome(problem = ProviderSaveProblem.UNREAD, error = e)
            } ?: return@inTurn ProviderSaveOutcome(problem = ProviderSaveProblem.PROVIDER_GONE)
            val outcome = try {
                write(latest)
            } catch (e: Exception) {
                ProviderSaveOutcome(problem = ProviderSaveProblem.FAILED, error = e)
            }
            if (outcome.provider != null || outcome.problem == ProviderSaveProblem.UNREAD) return@inTurn outcome
            // It may have been removed meanwhile, or have taken a change whose answer was lost.
            try {
                readNow(providerId)?.let { outcome.copy(provider = decode(it)) }
                    ?: ProviderSaveOutcome(problem = ProviderSaveProblem.PROVIDER_GONE)
            } catch (_: Exception) {
                outcome
            }
        }
    }

    private suspend fun readNow(providerId: String): JsonObject? =
        when (val raw = client.channel.request("providers.get", buildJsonObject { put("providerId", providerId) })) {
            null, JsonNull -> null
            is JsonObject -> raw
            else -> throw unreadable()
        }

    private fun decode(provider: JsonObject): HostModelProvider = ModelJson.decodeFromJsonElement(provider)
}
