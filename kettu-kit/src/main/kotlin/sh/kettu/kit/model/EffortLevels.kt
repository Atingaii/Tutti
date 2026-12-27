package sh.kettu.kit.model

/**
 * One stop on a `thought_level` effort control, matching Desktop's `levels.ts`.
 */
data class EffortStop(
    val value: String,
    val name: String,
    val isDefault: Boolean = false,
    val description: String? = null,
)

/**
 * Ordered effort stops and the active stop value to display as selected.
 */
data class EffortDialState(
    val stops: List<EffortStop>,
    val shown: String?,
)

private val DEFAULT_VALUE_REGEX = Regex("^default$", RegexOption.IGNORE_CASE)
private val DEFAULT_NAME_REGEX = Regex("^default\\b", RegexOption.IGNORE_CASE)
private val DEFAULT_PAREN_SUFFIX_REGEX = Regex("\\s*[(\uff08].*$")

/**
 * Returns true when [choice] represents the agent's default effort level.
 */
fun isDefaultChoice(choice: ConfigOption.Choice): Boolean =
    DEFAULT_VALUE_REGEX.matches(choice.value) || DEFAULT_NAME_REGEX.containsMatchIn(choice.name)

/**
 * Drops the option's own heading prefix when every choice repeats it (for example Pi's
 * `"Thinking: low"`, `"Thinking: medium"`, `"Thinking: high"` under heading `"Thinking"`).
 */
fun withoutHeading(heading: String, levels: List<ConfigOption.Choice>): List<ConfigOption.Choice> {
    if (heading.isEmpty() || levels.isEmpty()) return levels
    val prefix = Regex("^${Regex.escape(heading)}\\s*:\\s*", RegexOption.IGNORE_CASE)
    val strip: (String) -> String = { name -> name.replaceFirst(prefix, "") }
    val allStripped = levels.all { choice ->
        val remainder = strip(choice.name)
        remainder != choice.name && remainder.isNotEmpty()
    }
    if (!allStripped) return levels
    return levels.map { choice -> choice.copy(name = strip(choice.name)) }
}

/**
 * Computes the ordered stops for a `thought_level` option and the value to highlight as active:
 * the agent's Default choice comes first when present (with trailing parenthetical hints removed),
 * followed by the non-default levels with redundant heading prefixes stripped.
 */
fun dialStops(
    effort: ConfigOption,
    value: String? = effort.stringValue,
): EffortDialState {
    val choices = effort.choices.orEmpty()
    val levels = withoutHeading(
        heading = effort.name,
        levels = choices.filterNot(::isDefaultChoice),
    ).map { choice ->
        EffortStop(
            value = choice.value,
            name = choice.name,
            isDefault = false,
            description = choice.description,
        )
    }
    val fallback = choices.firstOrNull(::isDefaultChoice)
    val stops = if (fallback != null) {
        // "Default (High)" names the level the agent picks, which the Default stop does not claim.
        val simplifiedName = fallback.name.replace(DEFAULT_PAREN_SUFFIX_REGEX, "").ifEmpty { fallback.name }
        listOf(
            EffortStop(
                value = fallback.value,
                name = simplifiedName,
                isDefault = true,
                description = fallback.description,
            ),
        ) + levels
    } else {
        levels
    }
    val shown = when {
        value != null && stops.any { it.value == value } -> value
        fallback != null -> fallback.value
        levels.isNotEmpty() -> levels[(levels.size - 1) / 2].value
        else -> null
    }
    return EffortDialState(stops = stops, shown = shown)
}

/**
 * Effort label displayed in the composer model chip suffix: null when the active stop is the
 * agent's Default choice, or the normalized level label otherwise.
 */
fun shownEffortLabel(
    effort: ConfigOption,
    value: String? = effort.stringValue,
): String? {
    val dial = dialStops(effort, value)
    val stop = dial.stops.firstOrNull { it.value == dial.shown }
    return if (stop != null && !stop.isDefault) stop.name.takeIf { it.isNotBlank() } else null
}

private val EFFORT_ORDER: List<String> = listOf(
    "none",
    "off",
    "minimal",
    "low",
    "medium",
    "high",
    "xhigh",
    "max",
    "ultra",
    "persistent",
)

/**
 * Resolves the reasoning effort carried to a target model: returns [wanted] when [offered]
 * supports it, otherwise the highest offered level below [wanted], or null when none applies.
 */
fun carriedEffort(offered: List<String>, wanted: String): String? {
    if (wanted in offered) return wanted
    val rank = EFFORT_ORDER.indexOf(wanted)
    if (rank < 0) return null
    var best: String? = null
    var bestRank = -1
    for (level in offered) {
        val at = EFFORT_ORDER.indexOf(level)
        if (at in 0 until rank && at > bestRank) {
            best = level
            bestRank = at
        }
    }
    return best
}

/** Resolves [carriedEffort] against a `thought_level` select option's choices. */
fun carriedLevel(level: ConfigOption?, wanted: String): String? {
    val offered = if (level?.type == "select") level.choices.orEmpty().map { it.value } else emptyList()
    return carriedEffort(offered, wanted)
}
