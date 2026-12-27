package sh.kettu.kit.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.DiscoveredConfigProvider
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.HostProviderBalance
import sh.kettu.kit.model.ProviderAgentsChange
import sh.kettu.kit.model.ProviderCreateInput
import sh.kettu.kit.model.ProviderImportInput
import sh.kettu.kit.model.ProviderImportResult
import sh.kettu.kit.model.ProviderPresetsState
import sh.kettu.kit.model.ProviderSyncApplyInput
import sh.kettu.kit.model.ProviderSyncModelsResult
import sh.kettu.kit.model.ProviderTestInput
import sh.kettu.kit.model.ProviderTestResult
import sh.kettu.kit.model.ProviderUpdatePatch
import sh.kettu.kit.model.SessionProviderSwitchResult
import sh.kettu.kit.model.SessionProviderView

// Model provider management RPCs (`providers.*` & `agentProviders.*`).

suspend fun HostClient.listProviders(): List<HostModelProvider> =
    call("providers.list")

suspend fun HostClient.getProvider(providerId: String): HostModelProvider? =
    callNullable("providers.get", buildJsonObject { put("providerId", providerId) })

suspend fun HostClient.providerPresets(refresh: Boolean = false): ProviderPresetsState =
    call("providers.presets", buildJsonObject { put("refresh", refresh) })

suspend fun HostClient.createProvider(input: ProviderCreateInput): HostModelProvider =
    call("providers.create", input.toJson())

suspend fun HostClient.updateProvider(providerId: String, patch: ProviderUpdatePatch): HostModelProvider =
    call(
        "providers.update",
        buildJsonObject {
            put("providerId", providerId)
            put("patch", patch.toJson())
        },
    )

suspend fun HostClient.setProviderApiKey(providerId: String, apiKey: String): HostModelProvider =
    call(
        "providers.setKey",
        buildJsonObject {
            put("providerId", providerId)
            put("apiKey", apiKey)
        },
    )

suspend fun HostClient.clearProviderApiKey(providerId: String): HostModelProvider =
    call("providers.clearKey", buildJsonObject { put("providerId", providerId) })

suspend fun HostClient.removeProvider(providerId: String) {
    send("providers.remove", buildJsonObject { put("providerId", providerId) })
}

suspend fun HostClient.testProvider(input: ProviderTestInput): ProviderTestResult =
    call("providers.test", input.toJson())

suspend fun HostClient.refreshProviderBalance(providerId: String): HostProviderBalance? =
    callNullable("providers.refreshBalance", buildJsonObject { put("providerId", providerId) })

suspend fun HostClient.syncProviderModels(providerId: String): ProviderSyncModelsResult =
    call("providers.syncModels", buildJsonObject { put("providerId", providerId) })

suspend fun HostClient.applyProviderModelSync(input: ProviderSyncApplyInput): HostModelProvider =
    call("providers.applyModelSync", input.toJson())

suspend fun HostClient.discoverConfigProviders(agentId: String? = null): List<DiscoveredConfigProvider> =
    call(
        "providers.discover",
        buildJsonObject {
            if (agentId != null) put("agentId", agentId)
        },
    )

suspend fun HostClient.importConfigProvider(input: ProviderImportInput): ProviderImportResult =
    call("providers.import", input.toJson())

suspend fun HostClient.listAllAgentProviders(): Map<String, AgentProvidersConfig> = try {
    call("agentProviders.listAll")
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyMap() else throw e
}

/**
 * Turns one provider on or off for several agents, and says which of them it did not work for.
 *
 * An agent's providers are saved as one list, so the lists are read again first, and nothing is
 * written when they cannot be read. Otherwise the agent would lose its other providers.
 */
suspend fun HostClient.setProviderForAgents(
    providerId: String,
    on: Boolean,
    agentIds: List<String>,
): ProviderAgentsChange = coroutineScope {
    val known: Map<String, AgentProvidersConfig> = call("agentProviders.listAll")
    val answers = agentIds.map { agentId ->
        async {
            agentId to try {
                Result.success(
                    if (on) selectAgentProviders(agentId, known[agentId]?.bindings.orEmpty().withProvider(providerId))
                    else disconnectAgentProvider(agentId, providerId),
                )
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
        }
    }.awaitAll()
    ProviderAgentsChange(
        configs = answers.mapNotNull { (id, answer) -> answer.getOrNull()?.let { id to it } }.toMap(),
        failures = answers.mapNotNull { (id, answer) -> answer.exceptionOrNull()?.let { id to it.message.orEmpty() } }
            .toMap(),
    )
}

private suspend fun HostClient.selectAgentProviders(
    agentId: String,
    bindings: List<AgentProviderBinding>,
): AgentProvidersConfig = call(
    "agentProviders.setSelected",
    buildJsonObject {
        put("agentId", agentId)
        put("selections", JsonArray(bindings.map { it.toJson() }))
    },
)

private suspend fun HostClient.disconnectAgentProvider(agentId: String, providerId: String): AgentProvidersConfig =
    call(
        "agentProviders.disconnect",
        buildJsonObject {
            put("agentId", agentId)
            put("providerId", providerId)
        },
    )

/** The list with a provider on. One that is off only because its conversion was turned off keeps its place. */
private fun List<AgentProviderBinding>.withProvider(providerId: String): List<AgentProviderBinding> =
    if (none { it.providerId == providerId }) this + AgentProviderBinding(providerId)
    else map { if (it.providerId == providerId && it.convert == false) it.copy(convert = true) else it }

/**
 * Has the host fetch its protocol converter when it lacks it, ahead of the first session that needs
 * it. The host fetches it then too, so a failure here is not worth a word.
 */
suspend fun HostClient.prepareProtocolConverter() {
    try {
        send("protocolBridge.ensure")
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
    }
}

suspend fun HostClient.setAgentDefaultProvider(
    agentId: String,
    choice: AgentDefaultProviderChoice?,
): AgentProvidersConfig? = try {
    call(
        "agentProviders.setDefault",
        buildJsonObject {
            put("agentId", agentId)
            put("choice", choice?.toJson() ?: JsonNull)
        },
    )
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) null else throw e
}

suspend fun HostClient.setAgentOfficialDisabled(
    agentId: String,
    disabled: Boolean,
): AgentProvidersConfig? = try {
    call(
        "agentProviders.setOfficialDisabled",
        buildJsonObject {
            put("agentId", agentId)
            put("disabled", disabled)
        },
    )
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) null else throw e
}

suspend fun HostClient.setSessionProvider(
    sessionId: String,
    provider: SessionProviderView?,
    sameProtocol: Boolean = false,
): SessionProviderSwitchResult = call(
    "sessions.setProvider",
    buildJsonObject {
        put("sessionId", sessionId)
        put("provider", provider?.toJson() ?: JsonNull)
        if (sameProtocol) put("sameProtocol", true)
    },
)
