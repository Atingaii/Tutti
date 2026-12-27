package cn.sparkon.tutti.theme

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import androidx.core.content.FileProvider
import sh.kettu.kit.model.KettuNotificationSoundScenario
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.KettuThemePath
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.push.HostAttention
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

/**
 * Applies active theme notification sounds on Android:
 * - Stages playable audio assets into `cacheDir/theme_sounds/` so `FileProvider` can expose
 *   stable `content://` URIs for notification channels without extra permissions.
 * - Supports lightweight foreground cue playback via [MediaPlayer] with a 30-second cap.
 * - Falls back silently to the system default notification sound whenever a scenario is omitted,
 *   unsupported, or unreadable.
 */
class ThemeSoundManager(
    private val context: Context? = null,
) {
    private val activeFiles = ConcurrentHashMap<KettuNotificationSoundScenario, File>()
    private val stagedFiles = ConcurrentHashMap<KettuNotificationSoundScenario, File>()
    private val lock = Any()
    private var activeThemeId: String = KettuThemeConstants.BUILTIN_ID
    private var mediaPlayer: MediaPlayer? = null

    /** Updates active sound mappings and stages cached audio files for notification URIs. */
    fun apply(
        themeId: String,
        sounds: Map<KettuNotificationSoundScenario, String>,
        cachedAssets: Map<String, File>,
    ) {
        val next = LinkedHashMap<KettuNotificationSoundScenario, File>()
        for ((scenario, relPath) in sounds) {
            val file = cachedAssets[relPath] ?: continue
            if (file.isFile && KettuThemePath.isPlayableAudioOnAndroid(relPath)) {
                next[scenario] = file
            }
        }
        synchronized(lock) {
            activeThemeId = themeId
            activeFiles.clear()
            activeFiles.putAll(next)
            stageForNotifications(themeId, next)
        }
    }

    /** Clears active theme sounds and removes staged files so notifications use system default. */
    fun clear() {
        synchronized(lock) {
            activeThemeId = KettuThemeConstants.BUILTIN_ID
            activeFiles.clear()
            stagedFiles.clear()
            stopPlayerLocked()
            cleanupStagedDir()
        }
    }

    /** Returns the cached local sound file for [scenario], or null when default sound applies. */
    fun soundFileFor(scenario: KettuNotificationSoundScenario): File? = activeFiles[scenario]?.takeIf { it.isFile }

    /**
     * Returns a `FileProvider` content URI and stable version tag for [scenario] suitable for
     * Android notification channels, or null when the system default sound should be used.
     */
    fun notificationSoundFor(scenario: KettuNotificationSoundScenario): Pair<Uri, String>? {
        val ctx = context ?: return null
        val staged = stagedFiles[scenario]?.takeIf { it.isFile } ?: return null
        val uri = runCatching {
            FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", staged).also { u ->
                // Grant SystemUI read access so Android can play the staged theme sound.
                runCatching {
                    ctx.grantUriPermission("com.android.systemui", u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
        }.getOrNull() ?: return null
        val tag = staged.nameWithoutExtension
        return uri to tag
    }

    /**
     * Plays the active theme sound for [scenario] in the foreground.
     * Returns true when playback started cleanly; false signals the caller to use default behavior.
     */
    fun playForegroundSound(scenario: KettuNotificationSoundScenario): Boolean {
        val file = soundFileFor(scenario) ?: return false
        return synchronized(lock) {
            stopPlayerLocked()
            runCatching {
                val player = MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    setDataSource(file.absolutePath)
                    prepare()
                }
                if (player.duration <= 0 || player.duration > MAX_DURATION_MS) {
                    player.release()
                    return@runCatching false
                }
                player.setOnCompletionListener { mp ->
                    synchronized(lock) {
                        if (mediaPlayer === mp) mediaPlayer = null
                    }
                    runCatching { mp.release() }
                }
                player.setOnErrorListener { mp, _, _ ->
                    synchronized(lock) {
                        if (mediaPlayer === mp) mediaPlayer = null
                    }
                    runCatching { mp.release() }
                    true
                }
                mediaPlayer = player
                player.start()
                true
            }.getOrDefault(false)
        }
    }

    private fun stopPlayerLocked() {
        val cur = mediaPlayer
        mediaPlayer = null
        if (cur != null) {
            runCatching {
                if (cur.isPlaying) cur.stop()
                cur.release()
            }
        }
    }

    private fun stagedDir(): File? = context?.let { File(it.cacheDir, STAGED_SUBDIR) }

    private fun cleanupStagedDir() {
        val dir = stagedDir() ?: return
        dir.listFiles()?.forEach { f ->
            if (f.name.startsWith("kettu-theme-")) {
                runCatching { f.delete() }
            }
        }
    }

    private fun stageForNotifications(
        themeId: String,
        resolved: Map<KettuNotificationSoundScenario, File>,
    ) {
        stagedFiles.clear()
        cleanupStagedDir()
        if (themeId == KettuThemeConstants.BUILTIN_ID || resolved.isEmpty()) return
        val dir = stagedDir() ?: return
        if (!dir.exists()) dir.mkdirs()

        for ((scenario, src) in resolved) {
            runCatching {
                val bytes = src.readBytes()
                if (bytes.isEmpty() || bytes.size > KettuThemeConstants.MAX_AUDIO_BYTES) return@runCatching
                val digest = shortSha256(bytes)
                val ext = KettuThemePath.fileExtension(src.name).ifEmpty { ".wav" }
                val dest = File(dir, "kettu-theme-${scenario.wireValue}-$digest$ext")
                dest.writeBytes(bytes)
                stagedFiles[scenario] = dest
            }
        }
    }

    private fun shortSha256(bytes: ByteArray): String {
        val hash = MessageDigest.getInstance("SHA-256").digest(bytes)
        return buildString(12) {
            for (i in 0 until 6) {
                append(String.format("%02x", hash[i]))
            }
        }
    }

    companion object {
        private const val MAX_DURATION_MS = 30_000
        private const val STAGED_SUBDIR = "theme_sounds"

        /**
         * Resolves the notification sound scenario across all 5 theme scenarios (`approval`,
         * `turnEnded`, `bot`, `subtask`, `error`), honoring explicit host `soundScenario`
         * overrides first and falling back to attention kind plus session context.
         */
        fun scenarioFor(
            kind: HostAttention.Kind,
            soundScenario: KettuNotificationSoundScenario? = null,
            isBot: Boolean = false,
            isSubtask: Boolean = false,
        ): KettuNotificationSoundScenario {
            if (soundScenario != null) return soundScenario
            return when (kind) {
                HostAttention.Kind.PERMISSION -> KettuNotificationSoundScenario.APPROVAL
                HostAttention.Kind.ERROR -> KettuNotificationSoundScenario.ERROR
                HostAttention.Kind.ROUTINE_ENDED -> KettuNotificationSoundScenario.SUBTASK
                HostAttention.Kind.TURN_ENDED -> when {
                    isSubtask -> KettuNotificationSoundScenario.SUBTASK
                    isBot -> KettuNotificationSoundScenario.BOT
                    else -> KettuNotificationSoundScenario.TURN_ENDED
                }
            }
        }

        /** Resolves the notification sound scenario for [attention] using optional [summary] context. */
        fun scenarioFor(
            attention: HostAttention,
            summary: SessionSummary? = null,
        ): KettuNotificationSoundScenario {
            val origin = summary?.origin
            val isSubtask = origin == SessionOrigin.BOT_WORK ||
                origin == SessionOrigin.SUBAGENT ||
                origin == SessionOrigin.ROUTINE ||
                origin == SessionOrigin.TASK ||
                summary?.isBotWork == true ||
                summary?.parentId != null
            val isBot = !isSubtask && (origin == SessionOrigin.BOT_MAIN || summary?.isBotMain == true)
            return scenarioFor(
                kind = attention.kind,
                soundScenario = attention.soundScenario,
                isBot = isBot,
                isSubtask = isSubtask,
            )
        }
    }
}
