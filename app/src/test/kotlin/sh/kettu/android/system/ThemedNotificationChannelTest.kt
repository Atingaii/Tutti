package cn.sparkon.tutti.system

import android.app.NotificationManager
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ThemedNotificationChannelTest {

    private val baseId = KettuNotificationManager.CHANNEL_ATTENTION
    private val oldThemedId = "${baseId}_kettu-theme-approval-old111"
    private val newThemedId = "${baseId}_kettu-theme-approval-new222_g1"
    private val userRingtoneUri = "content://media/internal/audio/media/42"

    @Test
    fun `falls back to muted, blocked, or low-importance base channel instead of creating an audible themed channel`() {
        val mutedByImportance = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_LOW,
            soundMuted = false,
            shouldVibrate = false,
            canShowBadge = false,
        )
        val planLow = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = mutedByImportance,
            existingThemedChannel = null,
            outdatedThemedChannels = emptyList(),
        )
        assertEquals(ThemedChannelPlan.UseExisting(baseId), planLow)

        val blockedBase = mutedByImportance.copy(importance = NotificationManager.IMPORTANCE_NONE)
        val planBlocked = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = blockedBase,
            existingThemedChannel = null,
            outdatedThemedChannels = listOf(
                ChannelSettingsSnapshot(
                    id = oldThemedId,
                    importance = NotificationManager.IMPORTANCE_HIGH,
                    soundMuted = false,
                    shouldVibrate = true,
                    canShowBadge = true,
                ),
            ),
        )
        assertEquals(
            ThemedChannelPlan.UseExisting(baseId, deleteChannelIds = listOf(oldThemedId)),
            planBlocked,
        )

        val mutedBySoundNone = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = true,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val planSilentSound = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = mutedBySoundNone,
            existingThemedChannel = null,
            outdatedThemedChannels = emptyList(),
        )
        assertEquals(ThemedChannelPlan.UseExisting(baseId), planSilentSound)
    }

    @Test
    fun `inherits lowered non-silent importance, disabled vibration, and disabled badge from base channel`() {
        val base = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_DEFAULT,
            soundMuted = false,
            shouldVibrate = false,
            canShowBadge = false,
        )
        val plan = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = base,
            existingThemedChannel = null,
            outdatedThemedChannels = emptyList(),
        ) as ThemedChannelPlan.Create

        assertEquals(newThemedId, plan.channelId)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, plan.importance)
        assertEquals(ThemedChannelSound.ThemeCue, plan.sound)
        assertTrue(plan.useCustomSound)
        assertFalse(plan.shouldVibrate)
        assertFalse(plan.canShowBadge)
    }

    @Test
    fun `preserves mute, importance, vibration, and badge settings when rotating an outdated themed channel`() {
        val untouchedBase = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val userMutedOldThemed = ChannelSettingsSnapshot(
            id = oldThemedId,
            importance = NotificationManager.IMPORTANCE_LOW,
            soundMuted = true,
            shouldVibrate = false,
            canShowBadge = false,
        )
        val plan = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = untouchedBase,
            existingThemedChannel = null,
            outdatedThemedChannels = listOf(userMutedOldThemed),
        ) as ThemedChannelPlan.Create

        assertEquals(newThemedId, plan.channelId)
        assertEquals(NotificationManager.IMPORTANCE_LOW, plan.importance)
        assertEquals(ThemedChannelSound.Muted, plan.sound)
        assertFalse(plan.useCustomSound)
        assertFalse(plan.shouldVibrate)
        assertFalse(plan.canShowBadge)
        assertEquals(listOf(oldThemedId), plan.deleteChannelIds)
    }

    @Test
    fun `keeps blocked outdated themed channel blocked even if base channel is only lowered to low`() {
        val lowBase = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_LOW,
            soundMuted = false,
            shouldVibrate = false,
            canShowBadge = true,
        )
        val blockedOldThemed = ChannelSettingsSnapshot(
            id = oldThemedId,
            importance = NotificationManager.IMPORTANCE_NONE,
            soundMuted = true,
            shouldVibrate = false,
            canShowBadge = false,
        )
        val plan = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = lowBase,
            existingThemedChannel = null,
            outdatedThemedChannels = listOf(blockedOldThemed),
        ) as ThemedChannelPlan.Create

        assertEquals(NotificationManager.IMPORTANCE_NONE, plan.importance)
        assertEquals(ThemedChannelSound.Muted, plan.sound)
        assertFalse(plan.useCustomSound)
        assertFalse(plan.canShowBadge)
        assertEquals(listOf(oldThemedId), plan.deleteChannelIds)
    }

    @Test
    fun `respects base channel mute, block, or lowered importance when themed channel already exists and cleans up superseded channels`() {
        val mutedBase = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_LOW,
            soundMuted = false,
            shouldVibrate = false,
            canShowBadge = true,
        )
        val activeThemed = ChannelSettingsSnapshot(
            id = newThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = baseId,
                deleteChannelIds = listOf(oldThemedId, newThemedId),
            ),
            resolveThemedChannelPlan(
                defaultChannelId = baseId,
                themedChannelId = "${baseId}_kettu-theme-approval-new222_g2",
                defaultImportance = NotificationManager.IMPORTANCE_HIGH,
                defaultVibrate = true,
                baseChannel = mutedBase,
                existingThemedChannel = activeThemed,
                outdatedThemedChannels = listOf(
                    ChannelSettingsSnapshot(
                        id = oldThemedId,
                        importance = NotificationManager.IMPORTANCE_HIGH,
                        soundMuted = false,
                        shouldVibrate = true,
                        canShowBadge = true,
                    ),
                ),
            ),
        )

        val untouchedBase = mutedBase.copy(importance = NotificationManager.IMPORTANCE_HIGH, shouldVibrate = true)
        val userBlockedThemed = activeThemed.copy(importance = NotificationManager.IMPORTANCE_NONE, soundMuted = true)
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = newThemedId,
                deleteChannelIds = listOf(oldThemedId),
            ),
            resolveThemedChannelPlan(
                defaultChannelId = baseId,
                themedChannelId = "${baseId}_kettu-theme-approval-new222_g2",
                defaultImportance = NotificationManager.IMPORTANCE_HIGH,
                defaultVibrate = true,
                baseChannel = untouchedBase,
                existingThemedChannel = userBlockedThemed,
                outdatedThemedChannels = listOf(
                    ChannelSettingsSnapshot(
                        id = oldThemedId,
                        importance = NotificationManager.IMPORTANCE_HIGH,
                        soundMuted = false,
                        shouldVibrate = true,
                        canShowBadge = true,
                    ),
                ),
            ),
        )
    }

    @Test
    fun `preserves user-selected custom ringtone on base channel and on rotated themed channel`() {
        val customSoundBase = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
            userCustomSoundUri = userRingtoneUri,
        )
        // Base channel custom ringtone wins without spawning a themed channel, and old themed channel is removed.
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = baseId,
                deleteChannelIds = listOf(oldThemedId),
            ),
            resolveThemedChannelPlan(
                defaultChannelId = baseId,
                themedChannelId = newThemedId,
                defaultImportance = NotificationManager.IMPORTANCE_HIGH,
                defaultVibrate = true,
                baseChannel = customSoundBase,
                existingThemedChannel = null,
                outdatedThemedChannels = listOf(
                    ChannelSettingsSnapshot(
                        id = oldThemedId,
                        importance = NotificationManager.IMPORTANCE_HIGH,
                        soundMuted = false,
                        shouldVibrate = true,
                        canShowBadge = true,
                    ),
                ),
            ),
        )

        // Base channel custom ringtone also takes over when an untouched themed channel already exists.
        val untouchedExisting = ChannelSettingsSnapshot(
            id = newThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = baseId,
                deleteChannelIds = listOf(newThemedId),
            ),
            resolveThemedChannelPlan(
                defaultChannelId = baseId,
                themedChannelId = "${baseId}_kettu-theme-approval-new222_g2",
                defaultImportance = NotificationManager.IMPORTANCE_HIGH,
                defaultVibrate = true,
                baseChannel = customSoundBase,
                existingThemedChannel = untouchedExisting,
                outdatedThemedChannels = emptyList(),
            ),
        )

        // User-selected ringtone on an outdated themed channel carries over onto the rotated channel.
        val untouchedBase = customSoundBase.copy(userCustomSoundUri = null)
        val customSoundOldThemed = ChannelSettingsSnapshot(
            id = oldThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
            userCustomSoundUri = userRingtoneUri,
        )
        val rotated = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = newThemedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = untouchedBase,
            existingThemedChannel = null,
            outdatedThemedChannels = listOf(customSoundOldThemed),
        ) as ThemedChannelPlan.Create
        assertEquals(ThemedChannelSound.UserCustom(userRingtoneUri), rotated.sound)
        assertFalse(rotated.useCustomSound)
        assertEquals(listOf(oldThemedId), rotated.deleteChannelIds)
    }

    @Test
    fun `rotates existing themed channel when user disables vibration or badge on base channel`() {
        val baseNoVibrate = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = false,
            canShowBadge = false,
        )
        val existingThemed = ChannelSettingsSnapshot(
            id = newThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val rotatedId = "${baseId}_kettu-theme-approval-new222_g2"
        val plan = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = rotatedId,
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = baseNoVibrate,
            existingThemedChannel = existingThemed,
            outdatedThemedChannels = emptyList(),
        ) as ThemedChannelPlan.Create

        assertEquals(rotatedId, plan.channelId)
        assertEquals(ThemedChannelSound.ThemeCue, plan.sound)
        assertFalse(plan.shouldVibrate)
        assertFalse(plan.canShowBadge)
        assertEquals(listOf(newThemedId), plan.deleteChannelIds)

        // Next call settles on the rotated channel without another rotation.
        val settled = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = "${baseId}_kettu-theme-approval-new222_g3",
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = baseNoVibrate,
            existingThemedChannel = existingThemed.copy(id = rotatedId, shouldVibrate = false, canShowBadge = false),
            outdatedThemedChannels = emptyList(),
        )
        assertEquals(ThemedChannelPlan.UseExisting(rotatedId), settled)
    }

    @Test
    fun `cleans up stale themed channels when theme sound is turned off unless old channel is stricter or customized`() {
        val untouchedBase = ChannelSettingsSnapshot(
            id = baseId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val untouchedOld = ChannelSettingsSnapshot(
            id = oldThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        // Normal switch back to built-in theme deletes the old themed channel and returns to base.
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = baseId,
                deleteChannelIds = listOf(oldThemedId),
            ),
            resolveNoThemedSoundPlan(
                defaultChannelId = baseId,
                baseChannel = untouchedBase,
                outdatedThemedChannels = listOf(untouchedOld),
            ),
        )

        // User disabled the themed channel -> switching off theme keeps it disabled instead of re-enabling base.
        val blockedOld = untouchedOld.copy(importance = NotificationManager.IMPORTANCE_NONE, soundMuted = true)
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = oldThemedId,
                deleteChannelIds = listOf(newThemedId),
            ),
            resolveNoThemedSoundPlan(
                defaultChannelId = baseId,
                baseChannel = untouchedBase,
                outdatedThemedChannels = listOf(blockedOld, untouchedOld.copy(id = newThemedId)),
            ),
        )

        // If base itself is already blocked, all stale themed channels are cleaned up.
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = baseId,
                deleteChannelIds = listOf(oldThemedId),
            ),
            resolveNoThemedSoundPlan(
                defaultChannelId = baseId,
                baseChannel = untouchedBase.copy(importance = NotificationManager.IMPORTANCE_NONE),
                outdatedThemedChannels = listOf(blockedOld),
            ),
        )

        // User picked a custom ringtone on the themed channel -> preserved when theme sound is removed.
        val customOld = untouchedOld.copy(userCustomSoundUri = userRingtoneUri)
        assertEquals(
            ThemedChannelPlan.UseExisting(
                channelId = oldThemedId,
                deleteChannelIds = emptyList(),
            ),
            resolveNoThemedSoundPlan(
                defaultChannelId = baseId,
                baseChannel = untouchedBase,
                outdatedThemedChannels = listOf(customOld),
            ),
        )
    }

    @Test
    fun `classifies channel sound across API levels and repeated rotations`() {
        val stagedThemeUri = "content://cn.sparkon.tutti.fileprovider/theme_sounds/kettu-theme-approval-abc123.wav"

        // Muted channel.
        assertEquals(
            ChannelSoundState(soundMuted = true, userCustomSoundUri = null),
            classifyChannelSound(isThemedChannel = false, soundUri = null),
        )
        assertEquals(
            ChannelSoundState(soundMuted = true, userCustomSoundUri = null),
            classifyChannelSound(isThemedChannel = true, soundUri = ""),
        )

        // Base channel untouched vs user-set custom sound (API 30+ and API 26-29).
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = null),
            classifyChannelSound(
                isThemedChannel = false,
                soundUri = DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI,
                hasUserSetSound = false,
            ),
        )
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = userRingtoneUri),
            classifyChannelSound(
                isThemedChannel = false,
                soundUri = userRingtoneUri,
                hasUserSetSound = true,
            ),
        )
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = null),
            classifyChannelSound(
                isThemedChannel = false,
                soundUri = DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI,
                hasUserSetSound = null,
            ),
        )
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = userRingtoneUri),
            classifyChannelSound(
                isThemedChannel = false,
                soundUri = userRingtoneUri,
                hasUserSetSound = null,
            ),
        )

        // Themed channel with staged Kettu audio rotates normally; migrated non-theme URI stays preserved
        // even after hasUserSetSound resets to false on a newly created rotated channel.
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = null),
            classifyChannelSound(
                isThemedChannel = true,
                soundUri = stagedThemeUri,
                hasUserSetSound = false,
            ),
        )
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = userRingtoneUri),
            classifyChannelSound(
                isThemedChannel = true,
                soundUri = userRingtoneUri,
                hasUserSetSound = false,
            ),
        )
        assertEquals(
            ChannelSoundState(soundMuted = false, userCustomSoundUri = DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI),
            classifyChannelSound(
                isThemedChannel = true,
                soundUri = DEFAULT_SYSTEM_NOTIFICATION_SOUND_URI,
                hasUserSetSound = false,
            ),
        )
    }

    @Test
    fun `matches both legacy and generation-suffixed channel IDs and isolates sibling scenarios`() {
        val tag = "kettu-theme-approval-abc123"
        assertTrue(matchesThemedChannelTag("${baseId}_$tag", baseId, tag))
        assertTrue(matchesThemedChannelTag("${baseId}_${tag}_g1", baseId, tag))
        assertTrue(matchesThemedChannelTag("${baseId}_${tag}_g12", baseId, tag))
        assertFalse(matchesThemedChannelTag("${baseId}_kettu-theme-approval-def456_g1", baseId, tag))
        assertFalse(matchesThemedChannelTag("${KettuNotificationManager.CHANNEL_UPDATES}_kettu-theme-bot-abc123_g1", baseId, tag))
        assertEquals(0, themedChannelGeneration("${baseId}_$tag"))
        assertEquals(7, themedChannelGeneration("${baseId}_${tag}_g7"))
    }

    @Test
    fun `silent notification updates suppress re-alerting and reuse the active channel`() {
        val silentConfig = resolveNotificationAlertConfig(silent = true)
        assertTrue(silentConfig.silent)
        assertTrue(silentConfig.onlyAlertOnce)
        assertTrue(silentConfig.preserveApplied)

        val audibleConfig = resolveNotificationAlertConfig(silent = false)
        assertFalse(audibleConfig.silent)
        assertFalse(audibleConfig.onlyAlertOnce)
        assertFalse(audibleConfig.preserveApplied)

        // Re-posting silently on an active themed channel keeps the exact same channel without churn.
        val activeChannel = ChannelSettingsSnapshot(
            id = newThemedId,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val baseChannel = activeChannel.copy(id = baseId)
        val plan = resolveThemedChannelPlan(
            defaultChannelId = baseId,
            themedChannelId = "${baseId}_kettu-theme-approval-new222_g2",
            defaultImportance = NotificationManager.IMPORTANCE_HIGH,
            defaultVibrate = true,
            baseChannel = baseChannel,
            existingThemedChannel = activeChannel,
            outdatedThemedChannels = emptyList(),
        )
        assertEquals(ThemedChannelPlan.UseExisting(newThemedId, deleteChannelIds = emptyList()), plan)
        assertNull(activeChannel.userCustomSoundUri)
    }

    @Test
    fun `preserves raised importance and enabled vibration on updates channel`() {
        val updatesBase = ChannelSettingsSnapshot(
            id = KettuNotificationManager.CHANNEL_UPDATES,
            importance = NotificationManager.IMPORTANCE_HIGH,
            soundMuted = false,
            shouldVibrate = true,
            canShowBadge = true,
        )
        val plan = resolveThemedChannelPlan(
            defaultChannelId = KettuNotificationManager.CHANNEL_UPDATES,
            themedChannelId = "${KettuNotificationManager.CHANNEL_UPDATES}_kettu-theme-turnEnded-abc123_g1",
            defaultImportance = NotificationManager.IMPORTANCE_DEFAULT,
            defaultVibrate = false,
            baseChannel = updatesBase,
            existingThemedChannel = null,
            outdatedThemedChannels = emptyList(),
        ) as ThemedChannelPlan.Create

        assertEquals(NotificationManager.IMPORTANCE_HIGH, plan.importance)
        assertEquals(ThemedChannelSound.ThemeCue, plan.sound)
        assertTrue(plan.useCustomSound)
        assertTrue(plan.shouldVibrate)
        assertTrue(plan.canShowBadge)
    }
}
