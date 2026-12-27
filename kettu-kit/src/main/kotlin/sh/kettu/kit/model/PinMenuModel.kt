package sh.kettu.kit.model

/** Item category for choosing available pin places in menus and pickers. */
enum class PinTargetKind {
    /** Top-level user session belonging to a project. */
    SESSION,

    /** Top-level user session in No project (scratch). */
    SCRATCH_SESSION,

    /** Workflow task. */
    TASK,

    /** Registered project. */
    PROJECT,

    /** No project group. */
    NO_PROJECT,

    /** Bot. */
    BOT,
}

/** User-facing pin place in fixed menu order: in project -> on this computer -> globally. */
enum class PinPlace {
    PROJECT,
    COMPUTER,
    GLOBAL;

    /** Maps this UI place to the wire [PinScope] value. */
    fun toWireScope(): PinScope = when (this) {
        PROJECT -> PinScope.PROJECT
        COMPUTER -> PinScope.GLOBAL
        GLOBAL -> PinScope.SIDEBAR
    }
}

/** One selectable (or disabled) place entry inside a Pin submenu or sheet. */
data class PinPlaceOption(
    val place: PinPlace,
    val selected: Boolean,
    val enabled: Boolean,
    val disabledReason: DisabledReason? = null,
) {
    enum class DisabledReason {
        UPDATE_HOST_FIRST,
    }
}

/** Resolved presentation specification for a Pin action on a row or detail page. */
sealed class PinMenuSpec {
    /** Only one possible place remains: render a plain Pin / Unpin item without a submenu. */
    data class PlainToggle(
        val isPinned: Boolean,
        val targetPlace: PinPlace,
    ) : PinMenuSpec()

    /** Opens the list of places (plus Unpin after a separator once pinned). */
    data class Places(
        val options: List<PinPlaceOption>,
        val showUnpin: Boolean,
        val currentPlace: PinPlace?,
    ) : PinMenuSpec()
}

/**
 * Computes the Pin menu model for [kind] according to:
 * - Current pin state ([isPinned], [rawScope]; absent/unknown means on its computer).
 * - Whether Home is listed by computer with several computers shown ([showComputerPlace]).
 * - Whether the owning computer advertises `NoProject.sidebarPins` ([hostSupportsSidebarPins]).
 */
fun buildPinMenuSpec(
    kind: PinTargetKind,
    isPinned: Boolean,
    rawScope: PinScope?,
    showComputerPlace: Boolean,
    hostSupportsSidebarPins: Boolean,
): PinMenuSpec {
    val effectiveScope: PinScope? = if (!isPinned) {
        null
    } else {
        when (kind) {
            PinTargetKind.SESSION,
            PinTargetKind.SCRATCH_SESSION,
            PinTargetKind.TASK,
            -> rawScope ?: PinScope.GLOBAL

            PinTargetKind.PROJECT,
            PinTargetKind.NO_PROJECT,
            PinTargetKind.BOT,
            -> if (rawScope == PinScope.SIDEBAR) PinScope.SIDEBAR else PinScope.GLOBAL
        }
    }

    val includeProject = when (kind) {
        PinTargetKind.SESSION -> true
        PinTargetKind.SCRATCH_SESSION -> hostSupportsSidebarPins
        PinTargetKind.TASK -> hostSupportsSidebarPins
        PinTargetKind.PROJECT,
        PinTargetKind.NO_PROJECT,
        PinTargetKind.BOT,
        -> false
    }

    // "Pin on this computer" is shown when listed by computer with several computers shown.
    // On an older computer without `sidebarPins`, keep it enabled beside the disabled global option
    // so every place the older computer knows still works in flat / single-computer views too.
    val includeComputer = showComputerPlace || !hostSupportsSidebarPins

    val options = buildList {
        if (includeProject) {
            add(
                PinPlaceOption(
                    place = PinPlace.PROJECT,
                    selected = effectiveScope == PinScope.PROJECT,
                    enabled = true,
                ),
            )
        }
        if (includeComputer) {
            add(
                PinPlaceOption(
                    place = PinPlace.COMPUTER,
                    selected = effectiveScope == PinScope.GLOBAL,
                    enabled = true,
                ),
            )
        }
        val globalSelected = if (includeComputer) {
            effectiveScope == PinScope.SIDEBAR
        } else {
            effectiveScope == PinScope.SIDEBAR || effectiveScope == PinScope.GLOBAL
        }
        add(
            PinPlaceOption(
                place = PinPlace.GLOBAL,
                selected = globalSelected,
                enabled = hostSupportsSidebarPins,
                disabledReason = if (hostSupportsSidebarPins) {
                    null
                } else {
                    PinPlaceOption.DisabledReason.UPDATE_HOST_FIRST
                },
            ),
        )
    }

    if (options.size == 1 && options[0].enabled) {
        return PinMenuSpec.PlainToggle(
            isPinned = isPinned,
            targetPlace = options[0].place,
        )
    }

    return PinMenuSpec.Places(
        options = options,
        showUnpin = isPinned,
        currentPlace = options.firstOrNull { it.selected }?.place,
    )
}
