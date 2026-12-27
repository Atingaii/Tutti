package sh.kettu.kit.model

// Where a model comes from, by one rule for every place that lists or names one: the source it comes in
// through (an account, a model provider or a gateway) and the upstream that serves it behind that.

/** What a model's origin is read from. */
data class ModelOriginItem(
    val key: String,
    val name: String,
    val modelId: String,
    /** Tells sources apart, also those of one name. */
    val sourceId: String,
    val sourceName: String,
    /** The source's address, written only where another source has its name. */
    val sourceHint: String = "",
)

data class ModelOrigin(
    /** The account, provider or gateway, with its address where another has the same name. */
    val source: String,
    /** The prefix of the model ID as it is, or an empty string when its source has just one. */
    val upstream: String,
) {
    /** `source · upstream`, as it stands before a model's name or under it. */
    val text: String get() = modelWords(source, upstream)

    /**
     * The line under a model's name, ending with the context length or why the model cannot be used. It leaves
     * out the source when that is the menu's only one and has no upstreams to tell apart.
     */
    fun line(severalSources: Boolean, ends: String?): String =
        modelWords(text.takeIf { severalSources || upstream.isNotEmpty() }, ends)
}

/** The parts that say something, with a dot between them. */
fun modelWords(vararg parts: String?): String = parts.filterNot { it.isNullOrBlank() }.joinToString(" \u00B7 ")

/** The prefix of a model ID before its last slash, or an empty string. */
fun modelIdNamespace(modelId: String): String {
    val id = modelId.trim()
    return if (id.endsWith("/")) "" else id.substringBeforeLast("/", "").trim()
}

/** The upstream a model ID names, without the source's own name some agents put first. */
private fun upstreamOf(item: ModelOriginItem): String {
    // As in `openrouter/anthropic/<model>`, an ID of an agent signed in to OpenRouter.
    val own = item.sourceName.trim() + "/"
    val id = item.modelId.trim()
    return modelIdNamespace(if (own != "/" && id.startsWith(own, ignoreCase = true)) id.drop(own.length) else id)
}

/** Each source's label: its name, and its address too when several sources have that name. */
private fun sourceLabels(items: List<ModelOriginItem>): Map<String, String> {
    val sources = items.associateBy { it.sourceId }.values
    val namesakes = sources.groupBy { it.sourceName.trim().lowercase() }
    return sources.associate { one ->
        val name = one.sourceName.trim()
        val hint = one.sourceHint.trim()
        val others = namesakes.getValue(name.lowercase())
        val label = when {
            name.isEmpty() -> hint
            others.size < 2 -> name
            others.count { it.sourceHint.trim().equals(hint, ignoreCase = true) } < 2 -> modelWords(name, hint)
            else -> modelWords(name, one.sourceId)
        }
        one.sourceId to label
    }
}

/**
 * The origin of every model of a menu by its key: its source, and its upstream when the source has several.
 * Models of one source, upstream and name take their full ID as the upstream.
 */
fun resolveModelOrigins(items: List<ModelOriginItem>): Map<String, ModelOrigin> {
    val labels = sourceLabels(items)
    val upstreams = items.groupBy({ it.sourceId }, { upstreamOf(it).lowercase() }).mapValues { it.value.toSet().size }
    fun upstream(item: ModelOriginItem) = if (upstreams.getValue(item.sourceId) > 1) upstreamOf(item) else ""
    fun reading(item: ModelOriginItem) =
        Triple(item.sourceId, upstream(item).lowercase(), item.name.trim().lowercase())
    val ids = items.groupBy(::reading) { it.modelId.trim() }.mapValues { it.value.toSet().size }
    return items.associate { item ->
        val alike = ids.getValue(reading(item)) > 1
        item.key to ModelOrigin(
            source = labels.getValue(item.sourceId),
            upstream = if (alike) item.modelId.trim() else upstream(item),
        )
    }
}

// The models of model providers

/** The models a menu offers: those switched on that the provider still has, or all it has when none is. */
fun HostModelProvider.offeredModels(): List<ProviderModel> {
    val there = models.filter { it.missingUpstream != true }
    return there.filter { it.enabled }.ifEmpty { there }
}

/** [models] of the provider for [resolveModelOrigins], under their values in a menu. */
fun HostModelProvider.originItems(models: List<ProviderModel> = offeredModels()): List<ModelOriginItem> =
    models.map { model ->
        ModelOriginItem(
            key = AgentProviderRouting.encodeProviderModelChoice(id, model.id),
            name = AgentProviderRouting.displayModelName(model.id, model.name),
            modelId = model.id,
            sourceId = id,
            sourceName = name,
            sourceHint = endpoints.primaryHost.orEmpty(),
        )
    }

/** Where [modelId] of a provider comes from, among the providers an agent has in its menu. */
fun List<HostModelProvider>.originOf(providerId: String, modelId: String): ModelOrigin? {
    val items = flatMap { provider ->
        val offered = provider.offeredModels()
        val missing = provider.id == providerId && offered.none { it.id == modelId }
        provider.originItems(if (missing) offered + ProviderModel(id = modelId) else offered)
    }
    return resolveModelOrigins(items)[AgentProviderRouting.encodeProviderModelChoice(providerId, modelId)]
}

// The agent's own models

/** A model's name for a list: without its upstream, and apart from what it says after the version. */
data class ModelName(val full: String, val short: String, val qualifier: String)

private val QUALIFIER = Regex("""\s+(?:·|\()""")
private val VIA_GATEWAY = Regex("""(?:^|\s·\s)via (\S.*)$""")
private val WINDOW_IN_ID = Regex("""\[(\d+[km])]$""", RegexOption.IGNORE_CASE)
private val PRICE = Regex("""[$€£¥]\s?\d""")

/** Whether the choice stands for whichever model the agent starts with. */
val ConfigOption.Choice.isDefaultModel: Boolean
    get() = value.equals("default", ignoreCase = true) || Regex("""(?i)^default\b""").containsMatchIn(name)

/** The model's whole ID, with the prefix the agent's value has. */
val ConfigOption.Choice.rawModelId: String
    get() = modelId?.takeIf { it.isNotEmpty() && !value.endsWith("/$it") } ?: value

/** The provider of the agent's own the model is under, or an empty string. */
val ConfigOption.Choice.ownProvider: String
    get() {
        group?.takeIf { it.isNotBlank() }?.let { return it }
        modelId?.takeIf { it.isNotEmpty() }?.let { return if (value.endsWith("/$it")) value.removeSuffix("/$it") else "" }
        return name.substringBeforeLast("/", "").ifEmpty { value.substringBeforeLast("/", "") }
    }

val ConfigOption.Choice.modelName: ModelName
    get() {
        val provider = ownProvider
        val bare = when {
            provider.isNotEmpty() && name.startsWith("$provider/") && name.length > provider.length + 1 ->
                name.drop(provider.length + 1)
            !group.isNullOrBlank() || (!modelId.isNullOrEmpty() && provider.isEmpty()) -> name
            else -> name.substringAfterLast("/").ifEmpty { name }
        }
        val at = QUALIFIER.find(bare) ?: return ModelName(bare, bare, "")
        val short = bare.take(at.range.first)
        val rest = bare.drop(at.range.first).trim().removePrefix("\u00B7").trim()
        val qualifier = if (rest.startsWith("(") && rest.endsWith(")")) rest.drop(1).dropLast(1).trim() else rest
        val upstream = modelIdNamespace(rawModelId)
        val first = qualifier.split(Regex("""\s+(?=\()"""), limit = 2)
        if (isDefaultModel || upstream.isEmpty() || !first[0].equals(upstream, ignoreCase = true)) {
            return ModelName(bare, short, qualifier)
        }
        val left = first.getOrElse(1) { "" }.removePrefix("(").removeSuffix(")")
        return ModelName(if (left.isEmpty()) short else "$short ($left)", short, left)
    }

/**
 * The models an agent offers without a model provider of Kettu's: those of its account, of a gateway set up
 * in its own settings, or of the several providers it is signed in to itself.
 */
class OwnModels(
    val choices: List<ConfigOption.Choice>,
    account: AgentAccount?,
    /** What the source is called when the agent names no account. */
    fallback: String,
) {
    /** The name the gateway gives itself at the end of its models' descriptions, or null when it gives none. */
    private val gatewayName: String? = if (account != null && account.kind != "gateway") null else {
        choices.mapNotNull { choice -> VIA_GATEWAY.find(choice.description.orEmpty())?.groupValues?.get(1)?.trim() }
            .toSet().singleOrNull()?.replaceFirstChar { it.uppercase() }
    }

    /** Read from the models while the account is not known. */
    private val gateway = if (account != null) account.kind == "gateway" else gatewayName != null
    private val ownProviders =
        !gateway && choices.filterNot { it.isDefaultModel }.map { it.ownProvider }.toSet().size > 1

    /** What the agent's account or gateway is called. */
    val sourceName: String = gatewayName
        ?: account?.takeIf { it.kind != "none" }?.let { it.planName ?: it.label }?.ifBlank { null }
        ?: fallback

    val items: List<ModelOriginItem> = choices.map { choice ->
        val provider = if (ownProviders) choice.ownProvider else ""
        ModelOriginItem(
            key = choice.value,
            name = choice.modelName.full,
            modelId = choice.rawModelId,
            sourceId = if (provider.isEmpty()) "" else "own:$provider",
            sourceName = provider.ifEmpty { sourceName },
        )
    }

    /**
     * What stands before the model's name where it is shown alone, such as on the composer's button: nothing
     * for a model of the agent's own account.
     */
    fun before(choice: ConfigOption.Choice): ModelOrigin? {
        if (choice.isDefaultModel || !gateway && (!ownProviders || choice.ownProvider.isEmpty())) return null
        val origin = resolveModelOrigins(items)[choice.value] ?: return null
        val told = if (gateway && gatewayName == null) origin.copy(source = "") else origin
        return told.takeIf { it.text.isNotEmpty() }
    }

    /** The line under the model's name; the agent's Default stands for no one model and says what it does. */
    fun line(choice: ConfigOption.Choice, origin: ModelOrigin, severalSources: Boolean): String =
        if (choice.isDefaultModel) modelWords(ends(choice), about(choice)) else origin.line(severalSources, ends(choice))

    /** What the line under the name ends with: what the name says after the version, or the context length. */
    private fun ends(choice: ConfigOption.Choice): String {
        val qualifier = choice.modelName.qualifier.replaceFirstChar { it.uppercase() }
        val window = if (gateway) WINDOW_IN_ID.find(choice.rawModelId)?.groupValues?.get(1)?.uppercase() else null
        return modelWords(qualifier, window)
    }

    /** What is said of the model away from its row: the agent's own words without prices, or its ID. */
    fun about(choice: ConfigOption.Choice): String {
        val words = choice.description.orEmpty().split(" \u00B7 ").filterNot(PRICE::containsMatchIn)
            .joinToString(" \u00B7 ")
        val id = if (choice.isDefaultModel) "" else choice.rawModelId
        return if (gateway) modelWords(id, words.replace(VIA_GATEWAY, "")) else words.ifBlank { id }
    }
}
