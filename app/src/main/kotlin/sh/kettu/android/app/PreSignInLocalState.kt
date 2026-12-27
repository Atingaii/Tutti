package cn.sparkon.tutti.app

import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.normalizedDeviceName

/**
 * Pure policy helpers governing device-local state preservation across anonymous -> signed-in,
 * sign-out, and account-switch transitions:
 * - Preserves an explicit local device name (`chosenDeviceName`) across sign-in and sign-out;
 * - Adopts an unambiguous custom device name already configured on anonymous (`accountId == null`)
 *   paired hosts if `chosenDeviceName` has not been set and was not explicitly reset to default;
 * - Never leaks names or hosts from Account A into Account B;
 * - Suppresses mid-OAuth (`SigningIn`) teardown so active self-hosted relay and LAN sessions stay
 *   connected while the user signs in.
 */
internal object PreSignInLocalState {
    private const val FALLBACK_DEVICE_NAME = "Android"

    private fun isDefaultDeviceName(name: String, defaultModel: String?): Boolean {
        val cleanModel = defaultModel?.let { normalizedDeviceName(it) }
        if (name.equals(FALLBACK_DEVICE_NAME, ignoreCase = true)) return true
        return cleanModel != null && name.equals(cleanModel, ignoreCase = true)
    }

    /**
     * Resolves the local device name to preserve before/on sign-in:
     * 1. Existing [chosenDeviceName] always wins;
     * 2. Explicit reset ([explicitlyReset] == true) stays default (`null`);
     * 3. Otherwise, if anonymous paired hosts (`accountId == null`) unanimously carry a single
     *    non-default custom [KnownHost.deviceName], adopts that name so it is not lost on first sign-in.
     */
    fun inferDeviceNameForSignIn(
        chosenDeviceName: String?,
        explicitlyReset: Boolean,
        hosts: List<KnownHost>,
        defaultModel: String?,
    ): String? {
        val existing = chosenDeviceName?.let { normalizedDeviceName(it) }
        if (existing != null) return existing
        if (explicitlyReset) return null

        val anonymousCustomNames = hosts
            .asSequence()
            .filter { it.accountId == null && !it.wasRemoved }
            .mapNotNull { it.deviceName?.let(::normalizedDeviceName) }
            .filter { !isDefaultDeviceName(it, defaultModel) }
            .toSet()

        return anonymousCustomNames.singleOrNull()
    }

    /**
     * Returns a custom device name to persist into `chosenDeviceName` when the user renames *this*
     * device on a paired computer while `chosenDeviceName` is still unset (`null`).
     */
    fun resolveAdoptedDeviceName(
        currentChosen: String?,
        renamedTo: String?,
        defaultModel: String?,
    ): String? {
        if (currentChosen?.let(::normalizedDeviceName) != null) return null
        val candidate = renamedTo?.let(::normalizedDeviceName) ?: return null
        if (isDefaultDeviceName(candidate, defaultModel)) return null
        return candidate
    }

    /** Outcome of evaluating an [AccountStatus] update against the last settled account ID. */
    data class TransitionAction(
        val nextSettledAccountId: String?,
        val notifyAccountChanged: Boolean,
        val refreshLocalStateOnSignIn: Boolean,
        val ignoreTransitional: Boolean,
    )

    /**
     * Computes how [AppModel] should handle an [AccountStatus] emission:
     * - While [AccountStatus.SigningIn], marks [ignoreTransitional] = true and leaves
     *   [nextSettledAccountId] unchanged so self-hosted relay and LAN sessions are not disrupted
     *   while the browser sign-in tab is open;
     * - On settled sign-in, sign-out, or account switch (`newAccountId != lastSettledAccountId`),
     *   signals [notifyAccountChanged] = true;
     * - On entering a signed-in account, signals [refreshLocalStateOnSignIn] = true so device name
     *   and self-hosted relay discovery state are preserved/refreshed before syncing metadata.
     */
    fun evaluateAccountTransition(
        status: AccountStatus,
        lastSettledAccountId: String?,
    ): TransitionAction {
        if (status is AccountStatus.SigningIn) {
            return TransitionAction(
                nextSettledAccountId = lastSettledAccountId,
                notifyAccountChanged = false,
                refreshLocalStateOnSignIn = false,
                ignoreTransitional = true,
            )
        }
        val newAccountId = (status as? AccountStatus.SignedIn)?.account?.profile?.id
        val changed = newAccountId != lastSettledAccountId
        val enteredSignIn = newAccountId != null && changed
        return TransitionAction(
            nextSettledAccountId = newAccountId,
            notifyAccountChanged = changed,
            refreshLocalStateOnSignIn = enteredSignIn,
            ignoreTransitional = false,
        )
    }
}
