package sh.kettu.kit.model

import kotlinx.serialization.json.JsonObject

/**
 * Remote setting fields exposed in `HostSettings.Remote` and `HostSettingsPatch`.
 *
 * Each field maps to its top-level key under `settings.remote` on the desktop host so Android
 * clients can classify whether `settings.update` accepts or rejects the mutation.
 */
enum class RemoteSettingField(val remoteKey: String) {
    // Allowed by Desktop `HOST_SETTING_KEYS.remote` for paired Android clients.
    HOST_NAME("name"),
    RELAY_REGIONS("relayRegions"),
    ALLOW_USER_FORWARDS("allowUserForwards"),
    ALLOW_LAN_FORWARDS("allowLanForwards"),
    INBOX_REQUIRE_CONFIRM("inbox"),

    // Protected by Desktop `READ_ONLY_HOST_SETTING_KEYS.remote` (`invalid_params` for Android).
    REMOTE_ACCESS("enabled"),
    TERMINAL("terminal"),
    DISCOVERABLE("discoverable"),
    PREVENT_SLEEP("preventSleep"),
    RELAY("relay"),
    OWN_RELAY_ENABLED("ownRelayEnabled"),
    OWN_RELAY("ownRelay"),
    RELAY_MODE("relayMode"),
    OFFICIAL_RELAY("officialRelay"),
    COMMUNITY_RELAY("communityRelay"),
    OWN_RELAYS("ownRelays"),
    RELAY_ORDER("relayOrder"),
    WEBHOOK_RELAY_ID("webhookRelayId"),
    WEB_REMOTE_ADMIN("webRemoteAdmin"),
    DIRECT_ENABLED("direct"),
    DIRECT_WEB("direct"),
    DIRECT_PORT("direct"),
    DIRECT_ADDRESSES("direct"),
}

/**
 * Remote administration actions invoked over host-admin RPC from the Remote Access, Multi-Relay,
 * and Paired Device management screens.
 */
enum class RemoteAdminAction(val rpcMethod: String) {
    // Allowed for paired Android clients on current hosts.
    READ_STATUS("remote.status"),
    PENDING_DISCOVERY("remote.pendingDiscovery"),
    ANSWER_DISCOVERY("remote.answerDiscovery"),
    RENAME_DEVICE("remote.renameDevice"),
    READ_DEVICE_ACTIVITY("remote.activity"),
    RETRY_DIRECT("remote.retryDirect"),
    RETRY_RELAY("remote.retryRelay"),
    MEASURE_RELAYS("remote.measureRelays"),
    REMOVE_THIS_DEVICE("remote.removeDevice"),
    READ_FORWARDS("forwards.status"),
    LIST_LOOPBACK_PORTS("forwards.listPorts"),
    DISCONNECT_ALL_FORWARDS("forwards.disconnectAll"),
    READ_INBOX("inbox.status"),

    // Host-only / desktop-or-web-admin-only (`forbidden` for paired Android clients).
    OPEN_PAIRING("remote.pair"),
    CLOSE_PAIRING("remote.closePairing"),
    ANSWER_PAIRING("remote.answerPairing"),
    REMOVE_OTHER_DEVICE("remote.removeDevice"),
    RESET_REMOTE_ACCESS("remote.reset"),
    USE_OWN_RELAY("remote.useOwnRelay"),
    ADD_OWN_RELAY("remote.addOwnRelay"),
    UPDATE_OWN_RELAY("remote.updateOwnRelay"),
    REMOVE_OWN_RELAY("remote.removeOwnRelay"),
    REORDER_RELAYS("remote.reorderRelays"),
    SET_RELAY_MODE("remote.setRelayMode"),
}

/**
 * Resolved UI capabilities for a paired Android client managing a host's Remote Access &
 * Multi-Relay settings.
 *
 * Protected host-local controls stay unconditionally read-only for Android clients (`kind == "android"`),
 * because Desktop `host-admin.ts` only permits local host edits (and delegated `webRemoteAdmin`
 * exclusively for `kind == "web"`, or daemon pairing codes for `kind == "desktop"` / authorized `"web"`).
 */
data class AndroidRemoteAccessCapabilities(
    val canEditHostName: Boolean,
    val canEditRelayRegions: Boolean,
    val canEditPortForwardsAndInbox: Boolean,
    val canDisconnectAllForwards: Boolean,
    val canMeasureRelays: Boolean,
    val canRetryDirect: Boolean,
    val canRetryRelay: Boolean,
    val canRenamePairedDevice: Boolean,
    val canEditRemoteAccessSwitch: Boolean = false,
    val canEditRemoteTerminal: Boolean = false,
    val canEditDiscoverable: Boolean = false,
    val canEditPreventSleep: Boolean = false,
    val canEditRelays: Boolean = false,
    val canEditMultiRelay: Boolean = false,
    val canEditDirectSettings: Boolean = false,
    val canOpenPairing: Boolean = false,
    val canResetRemoteAccess: Boolean = false,
    val canRemoveOtherDevices: Boolean = false,
) {
    /**
     * Returns true only when [targetDeviceId] matches [thisDeviceId]; Desktop `remote.removeDevice`
     * rejects removing any other paired device with `forbidden`.
     */
    fun canRemovePairedDevice(targetDeviceId: String, thisDeviceId: String?): Boolean =
        RemoteAccessPolicy.canAndroidRemoveDevice(targetDeviceId = targetDeviceId, thisDeviceId = thisDeviceId)
}

/**
 * Pure protocol-aligned capability classifier for Android paired devices against Desktop
 * `HOST_SETTING_KEYS.remote`, `READ_ONLY_HOST_SETTING_KEYS.remote`, and `host-admin.ts`.
 */
object RemoteAccessPolicy {
    /**
     * `settings.remote.*` keys that paired Android clients may write via `settings.update`
     * (mirrors Desktop `HOST_SETTING_KEYS.remote`).
     */
    val ANDROID_WRITABLE_REMOTE_SETTING_KEYS: Set<String> = setOf(
        "name",
        "relayRegions",
        "allowUserForwards",
        "allowLanForwards",
        "inbox",
    )

    /**
     * `settings.remote.*` keys that Desktop rejects with `invalid_params` when sent by an Android
     * paired device (mirrors Desktop `READ_ONLY_HOST_SETTING_KEYS.remote`).
     */
    val ANDROID_READ_ONLY_REMOTE_SETTING_KEYS: Set<String> = setOf(
        "enabled",
        "terminal",
        "direct",
        "relay",
        "relayMode",
        "officialRelay",
        "communityRelay",
        "ownRelays",
        "relayOrder",
        "webhookRelayId",
        "ownRelayEnabled",
        "ownRelay",
        "discoverable",
        "webRemoteAdmin",
        "preventSleep",
    )

    /** Remote / data-control RPC methods unconditionally allowed for paired Android clients. */
    val ANDROID_ALLOWED_REMOTE_RPC_METHODS: Set<String> = setOf(
        "remote.status",
        "remote.pendingDiscovery",
        "remote.answerDiscovery",
        "remote.renameDevice",
        "remote.activity",
        "remote.retryDirect",
        "remote.retryRelay",
        "remote.measureRelays",
        "forwards.status",
        "forwards.disconnectAll",
        "forwards.listPorts",
        "inbox.status",
    )

    /** Remote RPC methods permitted only when targeting the calling Android device itself. */
    val ANDROID_SELF_ONLY_REMOTE_RPC_METHODS: Set<String> = setOf(
        "remote.removeDevice",
    )

    /** Remote RPC methods unconditionally rejected with `forbidden` for Android paired clients. */
    val ANDROID_HOST_ONLY_REMOTE_RPC_METHODS: Set<String> = setOf(
        "remote.pair",
        "remote.closePairing",
        "remote.answerPairing",
        "remote.reset",
        "remote.useOwnRelay",
        "remote.addOwnRelay",
        "remote.updateOwnRelay",
        "remote.removeOwnRelay",
        "remote.reorderRelays",
        "remote.setRelayMode",
    )

    /** Returns true when `settings.remote.<key>` is writable by an Android paired device. */
    fun isRemoteSettingKeyWritableByAndroid(key: String): Boolean =
        key in ANDROID_WRITABLE_REMOTE_SETTING_KEYS

    /** Returns true when `settings.remote.<key>` is host-only/read-only for Android clients. */
    fun isRemoteSettingKeyReadOnlyForAndroid(key: String): Boolean =
        key in ANDROID_READ_ONLY_REMOTE_SETTING_KEYS

    /** Returns true when [field] may be modified by an Android paired device via `settings.update`. */
    fun isRemoteSettingWritableByAndroid(field: RemoteSettingField): Boolean =
        isRemoteSettingKeyWritableByAndroid(field.remoteKey)

    /**
     * Lists every protected `remote.<key>` present in [patch] that Desktop rejects with
     * `invalid_params` when sent from an Android paired device.
     */
    fun readOnlyRemoteKeysInPatch(patch: HostSettingsPatch): List<String> {
        val remoteObj = patch.json["remote"] as? JsonObject ?: return emptyList()
        return remoteObj.keys
            .filter { it in ANDROID_READ_ONLY_REMOTE_SETTING_KEYS }
            .map { "remote.$it" }
    }

    /**
     * Returns true when every `remote.*` key in [patch] belongs to the Android writable allowlist
     * (returns true when [patch] does not touch the `remote` section).
     */
    fun isRemoteSettingsPatchAllowedForAndroid(patch: HostSettingsPatch): Boolean {
        val remoteObj = patch.json["remote"] as? JsonObject ?: return true
        return remoteObj.keys.all { it in ANDROID_WRITABLE_REMOTE_SETTING_KEYS }
    }

    /** Returns true when [action] is permitted for a paired Android client. */
    fun isRemoteActionAllowedForAndroid(action: RemoteAdminAction): Boolean = when (action) {
        RemoteAdminAction.READ_STATUS,
        RemoteAdminAction.PENDING_DISCOVERY,
        RemoteAdminAction.ANSWER_DISCOVERY,
        RemoteAdminAction.RENAME_DEVICE,
        RemoteAdminAction.READ_DEVICE_ACTIVITY,
        RemoteAdminAction.RETRY_DIRECT,
        RemoteAdminAction.RETRY_RELAY,
        RemoteAdminAction.MEASURE_RELAYS,
        RemoteAdminAction.REMOVE_THIS_DEVICE,
        RemoteAdminAction.READ_FORWARDS,
        RemoteAdminAction.LIST_LOOPBACK_PORTS,
        RemoteAdminAction.DISCONNECT_ALL_FORWARDS,
        RemoteAdminAction.READ_INBOX,
        -> true

        RemoteAdminAction.OPEN_PAIRING,
        RemoteAdminAction.CLOSE_PAIRING,
        RemoteAdminAction.ANSWER_PAIRING,
        RemoteAdminAction.REMOVE_OTHER_DEVICE,
        RemoteAdminAction.RESET_REMOTE_ACCESS,
        RemoteAdminAction.USE_OWN_RELAY,
        RemoteAdminAction.ADD_OWN_RELAY,
        RemoteAdminAction.UPDATE_OWN_RELAY,
        RemoteAdminAction.REMOVE_OWN_RELAY,
        RemoteAdminAction.REORDER_RELAYS,
        RemoteAdminAction.SET_RELAY_MODE,
        -> false
    }

    /**
     * Classifies a raw RPC method string for Android paired clients.
     * For self-only methods (`remote.removeDevice`), set [isSelfTarget] to true when the target
     * device ID matches this Android device's own ID.
     */
    fun isRemoteRpcMethodAllowedForAndroid(
        method: String,
        isSelfTarget: Boolean = false,
    ): Boolean = when (method) {
        in ANDROID_ALLOWED_REMOTE_RPC_METHODS -> true
        in ANDROID_SELF_ONLY_REMOTE_RPC_METHODS -> isSelfTarget
        else -> false
    }

    /**
     * Returns true only when this Android client is removing itself (`targetDeviceId == thisDeviceId`).
     */
    fun canAndroidRemoveDevice(
        targetDeviceId: String,
        thisDeviceId: String?,
    ): Boolean = !thisDeviceId.isNullOrBlank() && targetDeviceId == thisDeviceId

    /**
     * Resolves the UI capability set for an Android client viewing a host's Remote Access page.
     * Protected host-only fields remain `false` regardless of [isSameAccount].
     */
    fun resolveAndroidCapabilities(
        isSameAccount: Boolean,
        remoteDataControlSupported: Boolean = false,
        relayMeasureSupported: Boolean = true,
    ): AndroidRemoteAccessCapabilities = AndroidRemoteAccessCapabilities(
        canEditHostName = isSameAccount,
        canEditRelayRegions = isSameAccount,
        canEditPortForwardsAndInbox = isSameAccount && remoteDataControlSupported,
        canDisconnectAllForwards = isSameAccount && remoteDataControlSupported,
        canMeasureRelays = relayMeasureSupported,
        canRetryDirect = true,
        canRetryRelay = true,
        canRenamePairedDevice = true,
    )
}
