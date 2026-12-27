package cn.sparkon.tutti.ui.settings

import cn.sparkon.tutti.app.RelayDisplay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayPreference

/**
 * Pure entitlement gating and selection logic for `OfficialRelayRegionPickerSheet`.
 *
 * Official Relay (`RelayGroup.OFFICIAL`) nodes require [hasOfficialEntitlement] to be selected;
 * Community Sponsored Pool (`RelayGroup.COMMUNITY`), ungrouped legacy nodes, and `Automatic`
 * remain selectable for all signed-in accounts.
 */
internal object OfficialRelayRegionEntitlement {

    /** Disabled row opacity for locked Official Relay rows in the region picker sheet. */
    const val LOCKED_ROW_ALPHA: Float = 0.56f

    /** Returns true when [row] belongs to the paid Official Relay group and the account lacks access. */
    fun isRowLocked(
        row: RelayDisplay.ConnectionRegionRow,
        hasOfficialEntitlement: Boolean,
    ): Boolean = row.group == RelayGroup.OFFICIAL && !hasOfficialEntitlement

    /** Returns true when tapping [row] is permitted to update the relay preference. */
    fun canSelectRow(
        row: RelayDisplay.ConnectionRegionRow,
        hasOfficialEntitlement: Boolean,
    ): Boolean = !isRowLocked(row, hasOfficialEntitlement)

    /** Returns whether [row] should appear selected in the picker (locked rows never appear selected). */
    fun isRowSelected(
        normalizedPreference: RelayPreference,
        row: RelayDisplay.ConnectionRegionRow,
        hasOfficialEntitlement: Boolean,
    ): Boolean = !isRowLocked(row, hasOfficialEntitlement) &&
        normalizedPreference == RelayPreference.Official(row.regionId)

    /**
     * Resolves the next [RelayPreference] when the user taps [row], or returns `null` when
     * selection is blocked due to missing Official Relay entitlement.
     */
    fun nextPreferenceForTap(
        row: RelayDisplay.ConnectionRegionRow,
        hasOfficialEntitlement: Boolean,
    ): RelayPreference? = if (canSelectRow(row, hasOfficialEntitlement)) {
        RelayPreference.Official(row.regionId)
    } else {
        null
    }

    /** Filters [rows] down to those selectable under [hasOfficialEntitlement]. */
    fun selectableRows(
        rows: List<RelayDisplay.ConnectionRegionRow>,
        hasOfficialEntitlement: Boolean,
    ): List<RelayDisplay.ConnectionRegionRow> = rows.filter { canSelectRow(it, hasOfficialEntitlement) }
}
