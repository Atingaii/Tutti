package cn.sparkon.tutti.app

import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ModelOrigin
import sh.kettu.kit.model.OwnModels
import sh.kettu.kit.model.ProviderConnectionState
import sh.kettu.kit.model.ProviderFormat
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SubagentNames
import sh.kettu.kit.model.modelName
import sh.kettu.kit.model.modelWords
import sh.kettu.kit.model.offeredModels
import sh.kettu.kit.model.officialModels
import sh.kettu.kit.model.originItems
import sh.kettu.kit.model.originOf
import sh.kettu.kit.model.resolveModelOrigins
import sh.kettu.kit.model.shownEffortLabel
import sh.kettu.kit.model.subagentNames

/** Why none of the provider's models can be used, or null when they can. */
fun HostModelProvider.trouble(): String? = when (status.state) {
    ProviderConnectionState.UNREACHABLE -> KettuStrings.t("Not running")
    ProviderConnectionState.AUTH_ERROR -> KettuStrings.t("Auth error")
    else -> null
}

/** What a model's line ends with in an agent's menu: why it cannot be used, or its context length. */
fun ProviderModel.ends(agentId: String, trouble: String?): String? = trouble
    ?: KettuStrings.t("No longer offered").takeIf { missingUpstream == true }
    ?: contextWindow(agentId)?.let(ProviderFormat::contextTokens)

/** The models an agent offers itself: those in [options] when a session tells its own, else the host's list. */
fun HostUiState.ownModels(agentId: String, options: List<ConfigOption>? = null): OwnModels = OwnModels(
    choices = (options ?: agentOptions.firstOrNull { it.agentId == agentId }?.config.orEmpty())
        .officialModels(agent = null, onProvider = false),
    account = agents.firstOrNull { it.id == agentId }?.account,
    fallback = KettuStrings.t("Official"),
)

/**
 * What stands before the name of the model in use: `source · upstream` for a model provider or a gateway, and
 * null for a model of the agent's own account, whose name is enough.
 */
fun HostUiState.modelOrigin(
    agentId: String,
    provider: SessionProviderView?,
    options: List<ConfigOption>,
): ModelOrigin? {
    if (provider != null) return providerOrigin(agentId, provider.providerId, provider.model)
    val value = options.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }?.stringValue
    val own = ownModels(agentId, options)
    return own.choices.firstOrNull { it.value == value }?.let(own::before)
}

/** The model providers the agent has in its menu, with [providerId] when a session is still on it. */
private fun HostUiState.menuProviders(agentId: String, providerId: String?): List<HostModelProvider> {
    val used = boundProviders(agentId).map { it.provider }
    return if (used.any { it.id == providerId }) used else used + providers.filter { it.id == providerId }
}

private fun HostUiState.providerOrigin(agentId: String, providerId: String, modelId: String): ModelOrigin =
    menuProviders(agentId, providerId).originOf(providerId, modelId) ?: ModelOrigin(providerId, "")

/** A model in one line: `source · upstream`, which is null for the agent's own account, and its name. */
data class ModelLabel(val origin: ModelOrigin?, val name: String) {
    val text: String get() = modelWords(origin?.text, name)
}

/** A stored model, an agent's own or a `kettu-provider:` one. */
fun HostUiState.modelLabel(agentId: String, rawValue: String?): ModelLabel? {
    val value = rawValue?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val decoded = AgentProviderRouting.decodeProviderModelChoice(value)
    if (decoded == null) {
        val own = ownModels(agentId)
        val choice = own.choices.firstOrNull { it.value == value } ?: return ModelLabel(null, value)
        return ModelLabel(own.before(choice), choice.modelName.full)
    }
    val (providerId, modelId) = decoded
    val provider = providers.firstOrNull { it.id == providerId } ?: return ModelLabel(null, modelId)
    return ModelLabel(
        providerOrigin(agentId, providerId, modelId),
        AgentProviderRouting.displayModelName(modelId, provider.models.firstOrNull { it.id == modelId }?.name),
    )
}

/** The same as one text: `source · upstream · name`. */
fun HostUiState.formatModelChoiceLabel(agentId: String, rawValue: String?): String? =
    modelLabel(agentId, rawValue)?.text

/** A model in a plain list: its value, its name and the line under that. */
data class ListedModel(val value: String, val name: String, val line: String)

/** The agent's own models for a plain list, for a place that takes none of a model provider. */
fun HostUiState.ownListedModels(agentId: String): List<ListedModel> = listed(agentId, ownModels(agentId), emptyList())

/**
 * The models a Bot's settings offer for an agent: its own unless they are switched off, then those of the model
 * providers it uses, under `kettu-provider:` values.
 */
fun HostUiState.selectableModels(agentId: String): List<ListedModel> =
    listed(agentId, ownModels(agentId).takeUnless { isOfficialDisabled(agentId) }, boundProviders(agentId))

private fun listed(agentId: String, own: OwnModels?, bound: List<HostModel.BoundProvider>): List<ListedModel> {
    val served = bound.map { bound ->
        bound.provider to bound.provider.offeredModels()
            .ifEmpty { listOf(bound.mainModel).filter { it.isNotBlank() }.map { ProviderModel(id = it) } }
    }
    val items = own?.items.orEmpty() + served.flatMap { (provider, models) -> provider.originItems(models) }
    val origins = resolveModelOrigins(items)
    val several = items.distinctBy { it.sourceId }.size > 1
    return own?.choices.orEmpty().map { choice ->
        ListedModel(choice.value, choice.modelName.short, own!!.line(choice, origins.getValue(choice.value), several))
    } + served.flatMap { (provider, models) ->
        provider.originItems(models).zip(models) { item, model ->
            val ends = model.ends(agentId, provider.trouble())
            ListedModel(item.key, item.name, origins.getValue(item.key).line(several, ends))
        }
    }
}

/** Where the model a session switches to comes from; [modelId] is the value of one of the agent's own models. */
fun HostUiState.switchOrigin(agentId: String, provider: SessionProviderView?, modelId: String): String {
    if (provider != null) return providerOrigin(agentId, provider.providerId, provider.model).text
    val own = ownModels(agentId)
    return (resolveModelOrigins(own.items)[modelId]?.text ?: own.sourceName)
}

/** The model that [options] run on: that of the model provider in use, else the one chosen in them. */
fun HostUiState.modelLabel(agentId: String, provider: SessionProviderView?, options: List<ConfigOption>): ModelLabel? {
    val option = options.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    val name = if (provider != null) {
        val listed = providers.firstOrNull { it.id == provider.providerId }?.models.orEmpty()
        AgentProviderRouting.displayModelName(provider.model, listed.firstOrNull { it.id == provider.model }?.name)
    } else {
        option?.choices?.firstOrNull { it.value == option.stringValue }?.modelName?.full ?: option?.valueName
    }
    return name?.ifBlank { null }?.let { ModelLabel(modelOrigin(agentId, provider, options), it) }
}

/** The session's model in one line, with where it comes from. */
fun SessionUiState.modelLine(host: HostUiState): String? =
    sessionView?.let { host.modelLabel(it.agentId, baseProvider, it.config)?.text }

/** What a sub-agent or a sub-session runs on, in the names of the menus it is read with. */
fun HostUiState.names(on: RunsOn): SubagentNames {
    val (agentId, provider, config) = on.menus
    if (on.ran != null) {
        val account = agents.firstOrNull { it.id == agentId }?.account
        return subagentNames(config, on.ran, provider?.providerId, menuProviders(agentId, provider?.providerId), account)
    }
    val label = modelLabel(agentId, provider, config) ?: return SubagentNames()
    val effort = config.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL }
    return SubagentNames(label.name, effort?.let { shownEffortLabel(it) }, label.origin)
}
