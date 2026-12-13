package cn.sparkon.tutti.ui.plugins

import android.content.Context
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.PluginPanelId
import java.util.Locale
import kotlin.math.abs

// ============================================================================
// Plugin Brand Mark, Declarative Icon Mapping & Opened Panel Persistence
// (1:1 parity with iOS PR #222 PluginPanelIcon.swift)
// ============================================================================

private val PLUGIN_MONGRAM_PALETTE = listOf(
    Color(0xFF5E6AD2), // Linear indigo
    Color(0xFF362D59), // Sentry plum
    Color(0xFF171717), // Vercel noir
    Color(0xFF2563EB), // Blue
    Color(0xFF0D9488), // Teal
    Color(0xFFD97706), // Amber
    Color(0xFFDC2626), // Crimson
    Color(0xFF7C3AED), // Violet
)

/**
 * Renders a plugin's own mark inside Workbench tiles, Add-a-panel rows, and Plugin Panel headers:
 * - Data-URL (`data:image/...;base64,...`) decoded natively
 * - Remote `http(s)://` icon loaded via Coil
 * - Deterministic branded monogram tile using the plugin's title initial (never a generic puzzle icon).
 */
@Composable
fun PluginPanelMark(
    plugin: InstalledKettuPlugin,
    locale: String = Locale.getDefault().toLanguageTag(),
    size: Dp = 28.dp,
    cornerRadius: Dp = 8.dp,
    modifier: Modifier = Modifier,
) {
    val iconSpec = plugin.contents.icon?.trim()
    val shape = RoundedCornerShape(cornerRadius)
    val title = plugin.contents.shownTitle(locale).ifBlank { plugin.id }

    val decodedDataBitmap = remember(iconSpec) {
        if (iconSpec != null && iconSpec.startsWith("data:image/", ignoreCase = true)) {
            val comma = iconSpec.indexOf(',')
            if (comma > 0 && iconSpec.substring(0, comma).contains(";base64", ignoreCase = true)) {
                runCatching {
                    val bytes = Base64.decode(iconSpec.substring(comma + 1), Base64.DEFAULT)
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                }.getOrNull()
            } else {
                null
            }
        } else {
            null
        }
    }

    when {
        decodedDataBitmap != null -> {
            Image(
                bitmap = decodedDataBitmap,
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = modifier.size(size).clip(shape),
            )
        }
        iconSpec != null && (iconSpec.startsWith("http://") || iconSpec.startsWith("https://")) -> {
            AsyncImage(
                model = iconSpec,
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = modifier.size(size).clip(shape),
            )
        }
        else -> {
            val bg = remember(plugin.id) {
                val idx = abs(plugin.id.hashCode()) % PLUGIN_MONGRAM_PALETTE.size
                PLUGIN_MONGRAM_PALETTE[idx]
            }
            val monogram = remember(title) {
                title.trim().firstOrNull()?.uppercaseChar()?.toString() ?: "P"
            }
            Box(
                modifier = modifier
                    .size(size)
                    .clip(shape)
                    .background(bg),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = monogram,
                    color = Color.White,
                    fontSize = (size.value * 0.48f).sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                )
            }
        }
    }
}

/** Maps a declarative format-1 plugin view icon string to a native [KettuIcon]. */
fun pluginViewIcon(name: String?): KettuIcon = when (name?.trim()?.lowercase(Locale.ROOT)) {
    "inbox" -> KettuIcon.Inbox
    "bug" -> KettuIcon.Bug
    "alert", "warning", "alert-triangle" -> KettuIcon.Alert
    "alert-circle", "error" -> KettuIcon.AlertCircle
    "rocket", "deploy", "deployment" -> KettuIcon.Rocket
    "pr", "git-pr", "pull-request" -> KettuIcon.Pr
    "branch", "git-branch" -> KettuIcon.Branch
    "commit", "git-commit" -> KettuIcon.Commit
    "check", "done" -> KettuIcon.Check
    "check-circle", "passed", "success" -> KettuIcon.CheckCircle
    "x-circle", "failed" -> KettuIcon.XCircle
    "clock", "pending", "history" -> KettuIcon.Clock
    "link", "external" -> KettuIcon.External
    "star" -> KettuIcon.Star
    "folder" -> KettuIcon.Folder
    "file", "doc" -> KettuIcon.Doc
    "code" -> KettuIcon.Code
    "terminal" -> KettuIcon.Terminal
    "search" -> KettuIcon.Search
    "settings", "sliders" -> KettuIcon.Settings
    "refresh", "reload" -> KettuIcon.Refresh
    "plus", "add" -> KettuIcon.Plus
    "trash", "delete" -> KettuIcon.Trash
    "edit", "pencil" -> KettuIcon.Edit
    "play", "run" -> KettuIcon.Play
    "stop" -> KettuIcon.Stop
    "flag" -> KettuIcon.Flag
    "tag" -> KettuIcon.Tag
    "user" -> KettuIcon.User
    "users" -> KettuIcon.Users
    "bolt", "zap" -> KettuIcon.Bolt
    "chart", "activity" -> KettuIcon.Activity
    "globe", "web" -> KettuIcon.Globe
    "database" -> KettuIcon.Database
    "shield" -> KettuIcon.Shield
    "mail" -> KettuIcon.Mail
    "bell" -> KettuIcon.Bell
    "calendar" -> KettuIcon.Calendar
    else -> KettuIcon.Puzzle
}

/** Persists the user's opened/pinned Workbench plugin panels per host in SharedPreferences. */
object OpenedPluginPanels {
    private const val PREFS_NAME = "kettu_opened_plugin_panels"

    fun load(context: Context, hostId: String): List<PluginPanelId> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString("host_$hostId", null) ?: return emptyList()
        return raw.split('\n')
            .mapNotNull { PluginPanelId.parse(it.trim()) }
            .distinct()
    }

    fun add(context: Context, hostId: String, panelId: PluginPanelId): List<PluginPanelId> {
        val current = load(context, hostId).toMutableList()
        if (panelId !in current) {
            current.add(panelId)
            save(context, hostId, current)
        }
        return current
    }

    fun remove(context: Context, hostId: String, panelId: PluginPanelId): List<PluginPanelId> {
        val current = load(context, hostId).filter { it != panelId }
        save(context, hostId, current)
        return current
    }

    private fun save(context: Context, hostId: String, list: List<PluginPanelId>) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString("host_$hostId", list.joinToString("\n") { it.rawValue }).apply()
    }
}
