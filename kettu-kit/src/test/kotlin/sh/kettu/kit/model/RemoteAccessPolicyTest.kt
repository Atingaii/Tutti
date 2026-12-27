package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.remote.RelayRoutingMode

class RemoteAccessPolicyTest {

    @Test
    fun `writable and read-only remote setting key sets are disjoint and cover every RemoteSettingField`() {
        val writable = RemoteAccessPolicy.ANDROID_WRITABLE_REMOTE_SETTING_KEYS
        val readOnly = RemoteAccessPolicy.ANDROID_READ_ONLY_REMOTE_SETTING_KEYS

        assertEquals(
            setOf("name", "relayRegions", "allowUserForwards", "allowLanForwards", "inbox"),
            writable,
        )
        assertEquals(
            setOf(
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
            ),
            readOnly,
        )
        assertTrue(writable.intersect(readOnly).isEmpty(), "Writable and read-only remote keys must never overlap")

        for (field in RemoteSettingField.entries) {
            val isWritable = RemoteAccessPolicy.isRemoteSettingKeyWritableByAndroid(field.remoteKey)
            val isReadOnly = RemoteAccessPolicy.isRemoteSettingKeyReadOnlyForAndroid(field.remoteKey)
            assertTrue(
                isWritable xor isReadOnly,
                "Field $field (key=${field.remoteKey}) must be strictly writable or strictly read-only",
            )
            assertEquals(isWritable, RemoteAccessPolicy.isRemoteSettingWritableByAndroid(field))
        }
    }

    @Test
    fun `writable remote HostSettingsPatch builders are accepted for Android clients`() {
        val allowedFields = listOf(
            RemoteSettingField.HOST_NAME,
            RemoteSettingField.RELAY_REGIONS,
            RemoteSettingField.ALLOW_USER_FORWARDS,
            RemoteSettingField.ALLOW_LAN_FORWARDS,
            RemoteSettingField.INBOX_REQUIRE_CONFIRM,
        )
        for (field in allowedFields) {
            assertTrue(RemoteAccessPolicy.isRemoteSettingWritableByAndroid(field), "$field should be writable")
        }

        val allowedPatches = listOf(
            HostSettingsPatch(),
            HostSettingsPatch().sessionTitles(true),
            HostSettingsPatch().defaultAgent("claude-code"),
            HostSettingsPatch().hostName("Mac Studio"),
            HostSettingsPatch().hostName(null),
            HostSettingsPatch().relayRegions(listOf("hk-1", "sg-1")),
            HostSettingsPatch().relayRegions(null),
            HostSettingsPatch().allowUserForwards(true),
            HostSettingsPatch().allowLanForwards(false),
            HostSettingsPatch().inboxRequireConfirm(true),
            HostSettingsPatch()
                .hostName("Work Mac")
                .relayRegions(listOf("jp-1"))
                .allowUserForwards(true)
                .allowLanForwards(true)
                .inboxRequireConfirm(false),
        )

        for (patch in allowedPatches) {
            assertTrue(
                RemoteAccessPolicy.isRemoteSettingsPatchAllowedForAndroid(patch),
                "Expected Android-writable patch to be allowed: ${patch.json}",
            )
            assertTrue(
                RemoteAccessPolicy.readOnlyRemoteKeysInPatch(patch).isEmpty(),
                "Expected zero read-only remote keys in patch: ${patch.json}",
            )
        }
    }

    @Test
    fun `protected host-only remote HostSettingsPatch builders are rejected for Android clients`() {
        val protectedCases = listOf(
            HostSettingsPatch().remoteAccess(true) to "remote.enabled",
            HostSettingsPatch().remoteAccess(false) to "remote.enabled",
            HostSettingsPatch().terminal(true) to "remote.terminal",
            HostSettingsPatch().discoverable(true) to "remote.discoverable",
            HostSettingsPatch().preventSleep("ac") to "remote.preventSleep",
            HostSettingsPatch().relay(true) to "remote.relay",
            HostSettingsPatch().relay(HostSettings.RelayChoice.OFF) to "remote.relay",
            HostSettingsPatch().ownRelayEnabled(true) to "remote.ownRelayEnabled",
            HostSettingsPatch().officialRelay(true) to "remote.officialRelay",
            HostSettingsPatch().communityRelay(false) to "remote.communityRelay",
            HostSettingsPatch().relayMode(RelayRoutingMode.AUTO) to "remote.relayMode",
            HostSettingsPatch().relayOrder(listOf("official", "community")) to "remote.relayOrder",
            HostSettingsPatch().webhookRelayId("own_1") to "remote.webhookRelayId",
            HostSettingsPatch().directEnabled(false) to "remote.direct",
            HostSettingsPatch().directWeb(true) to "remote.direct",
            HostSettingsPatch().directPort(8877) to "remote.direct",
            HostSettingsPatch().directAddresses(listOf(DirectAddress("100.64.0.10", 8877))) to "remote.direct",
        )

        for ((patch, expectedKey) in protectedCases) {
            assertFalse(
                RemoteAccessPolicy.isRemoteSettingsPatchAllowedForAndroid(patch),
                "Expected protected patch $expectedKey to be rejected: ${patch.json}",
            )
            assertEquals(
                listOf(expectedKey),
                RemoteAccessPolicy.readOnlyRemoteKeysInPatch(patch),
            )
        }

        // Mixed patch containing both writable (`remote.name`) and read-only (`remote.terminal`, `remote.direct`) keys.
        val mixed = HostSettingsPatch()
            .hostName("My Mac")
            .terminal(true)
            .directPort(9000)
        assertFalse(RemoteAccessPolicy.isRemoteSettingsPatchAllowedForAndroid(mixed))
        assertEquals(
            setOf("remote.terminal", "remote.direct"),
            RemoteAccessPolicy.readOnlyRemoteKeysInPatch(mixed).toSet(),
        )
    }

    @Test
    fun `RemoteAdminAction and RPC method classification separates allowed operations from host-only forbidden ones`() {
        val allowedMethods = RemoteAccessPolicy.ANDROID_ALLOWED_REMOTE_RPC_METHODS
        val selfOnlyMethods = RemoteAccessPolicy.ANDROID_SELF_ONLY_REMOTE_RPC_METHODS
        val hostOnlyMethods = RemoteAccessPolicy.ANDROID_HOST_ONLY_REMOTE_RPC_METHODS

        assertTrue(allowedMethods.intersect(selfOnlyMethods).isEmpty())
        assertTrue(allowedMethods.intersect(hostOnlyMethods).isEmpty())
        assertTrue(selfOnlyMethods.intersect(hostOnlyMethods).isEmpty())

        val expectedAllowed = setOf(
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
        )
        val expectedForbidden = setOf(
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
        )

        assertEquals(RemoteAdminAction.entries.toSet(), expectedAllowed + expectedForbidden)

        for (action in expectedAllowed) {
            assertTrue(RemoteAccessPolicy.isRemoteActionAllowedForAndroid(action), "$action should be allowed")
            assertTrue(
                RemoteAccessPolicy.isRemoteRpcMethodAllowedForAndroid(
                    method = action.rpcMethod,
                    isSelfTarget = action == RemoteAdminAction.REMOVE_THIS_DEVICE,
                ),
                "RPC ${action.rpcMethod} should be allowed for $action",
            )
        }
        for (action in expectedForbidden) {
            assertFalse(RemoteAccessPolicy.isRemoteActionAllowedForAndroid(action), "$action must be forbidden")
            assertFalse(
                RemoteAccessPolicy.isRemoteRpcMethodAllowedForAndroid(
                    method = action.rpcMethod,
                    isSelfTarget = false,
                ),
                "RPC ${action.rpcMethod} must be forbidden for $action",
            )
        }

        // Removing another device is rejected while self-removal is allowed.
        assertTrue(RemoteAccessPolicy.isRemoteRpcMethodAllowedForAndroid("remote.removeDevice", isSelfTarget = true))
        assertFalse(RemoteAccessPolicy.isRemoteRpcMethodAllowedForAndroid("remote.removeDevice", isSelfTarget = false))
        // Unknown methods fail closed.
        assertFalse(RemoteAccessPolicy.isRemoteRpcMethodAllowedForAndroid("remote.unknownFutureAction"))
    }

    @Test
    fun `canAndroidRemoveDevice permits only matching non-blank self device ID`() {
        assertTrue(RemoteAccessPolicy.canAndroidRemoveDevice("abc123", "abc123"))
        assertFalse(RemoteAccessPolicy.canAndroidRemoveDevice("other456", "abc123"))
        assertFalse(RemoteAccessPolicy.canAndroidRemoveDevice("abc123", null))
        assertFalse(RemoteAccessPolicy.canAndroidRemoveDevice("abc123", ""))
        assertFalse(RemoteAccessPolicy.canAndroidRemoveDevice("abc123", "   "))
        assertFalse(RemoteAccessPolicy.canAndroidRemoveDevice("", ""))
    }

    @Test
    fun `resolveAndroidCapabilities keeps host-only controls read-only even for same-account owner`() {
        val ownerFull = RemoteAccessPolicy.resolveAndroidCapabilities(
            isSameAccount = true,
            remoteDataControlSupported = true,
            relayMeasureSupported = true,
        )
        // Allowed Android actions & writable settings remain enabled.
        assertTrue(ownerFull.canEditHostName)
        assertTrue(ownerFull.canEditRelayRegions)
        assertTrue(ownerFull.canEditPortForwardsAndInbox)
        assertTrue(ownerFull.canDisconnectAllForwards)
        assertTrue(ownerFull.canMeasureRelays)
        assertTrue(ownerFull.canRetryDirect)
        assertTrue(ownerFull.canRetryRelay)
        assertTrue(ownerFull.canRenamePairedDevice)
        assertTrue(ownerFull.canRemovePairedDevice("dev-self", "dev-self"))
        assertFalse(ownerFull.canRemovePairedDevice("dev-other", "dev-self"))

        // Every protected host-only control stays strictly false even for same-account owner.
        assertFalse(ownerFull.canEditRemoteAccessSwitch)
        assertFalse(ownerFull.canEditRemoteTerminal)
        assertFalse(ownerFull.canEditDiscoverable)
        assertFalse(ownerFull.canEditPreventSleep)
        assertFalse(ownerFull.canEditRelays)
        assertFalse(ownerFull.canEditMultiRelay)
        assertFalse(ownerFull.canEditDirectSettings)
        assertFalse(ownerFull.canOpenPairing)
        assertFalse(ownerFull.canResetRemoteAccess)
        assertFalse(ownerFull.canRemoveOtherDevices)

        // Older host without remoteDataControl or relayMeasure.
        val ownerLegacyHost = RemoteAccessPolicy.resolveAndroidCapabilities(
            isSameAccount = true,
            remoteDataControlSupported = false,
            relayMeasureSupported = false,
        )
        assertTrue(ownerLegacyHost.canEditHostName)
        assertTrue(ownerLegacyHost.canEditRelayRegions)
        assertFalse(ownerLegacyHost.canEditPortForwardsAndInbox)
        assertFalse(ownerLegacyHost.canDisconnectAllForwards)
        assertFalse(ownerLegacyHost.canMeasureRelays)

        // Different account narrows owner-editable remote settings while keeping diagnostics/self-removal.
        val otherAccount = RemoteAccessPolicy.resolveAndroidCapabilities(
            isSameAccount = false,
            remoteDataControlSupported = true,
            relayMeasureSupported = true,
        )
        assertFalse(otherAccount.canEditHostName)
        assertFalse(otherAccount.canEditRelayRegions)
        assertFalse(otherAccount.canEditPortForwardsAndInbox)
        assertFalse(otherAccount.canDisconnectAllForwards)
        assertTrue(otherAccount.canMeasureRelays)
        assertTrue(otherAccount.canRetryDirect)
        assertTrue(otherAccount.canRetryRelay)
        assertTrue(otherAccount.canRenamePairedDevice)
        assertTrue(otherAccount.canRemovePairedDevice("dev-self", "dev-self"))
        assertFalse(otherAccount.canRemovePairedDevice("dev-other", "dev-self"))
    }
}
