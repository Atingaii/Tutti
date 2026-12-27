package cn.sparkon.tutti.ui.hosts

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import sh.kettu.kit.client.setMemoryProviders
import sh.kettu.kit.model.BUILTIN_MEMORY_BACKEND_ID
import sh.kettu.kit.model.MemoryLayer
import sh.kettu.kit.model.MemoryLayerBackendStatus
import sh.kettu.kit.model.MemoryProvidersConfig
import sh.kettu.kit.model.PluginMemoryBackendInfo
import sh.kettu.kit.model.buildResetLayerProviders
import sh.kettu.kit.model.isValidExternalMemoryUrl
import sh.kettu.kit.model.memoryBackendDisplayName
import sh.kettu.kit.model.parsePluginMemoryBackendId

internal fun memoryBuiltinDisplayName(): String = KettuStrings.t("Kettu built-in (Markdown)")

internal fun memoryLayerShortLabel(layer: MemoryLayer): String = when (layer) {
    MemoryLayer.GLOBAL -> KettuStrings.t("Global")
    MemoryLayer.PROJECT -> KettuStrings.t("Project")
    MemoryLayer.BOT -> KettuStrings.t("Bot")
}

internal fun memoryLayerRawShortLabel(raw: String): String =
    MemoryLayer.fromRaw(raw)?.let(::memoryLayerShortLabel) ?: raw

internal fun formatMemoryLayersList(layers: List<String>): String {
    val labels = layers.map(::memoryLayerRawShortLabel)
    val sep = if (KettuStrings.isChinese()) "、" else ", "
    return labels.joinToString(sep)
}

internal fun formatMemoryLayerEnumsList(layers: List<MemoryLayer>): String {
    val labels = layers.map(::memoryLayerShortLabel)
    val sep = if (KettuStrings.isChinese()) "、" else ", "
    return labels.joinToString(sep)
}

internal fun memoryBackendStateAnnotation(state: String): String? = when (state) {
    "ready" -> null
    "needs_setup" -> KettuStrings.t("Needs setup")
    "disabled" -> KettuStrings.t("Disabled")
    "missing" -> KettuStrings.t("Not installed")
    else -> KettuStrings.t("Error")
}

internal fun memoryBackendOptionLabel(backend: PluginMemoryBackendInfo): String {
    val note = memoryBackendStateAnnotation(backend.state)
    return if (note != null) "${backend.name} ($note)" else backend.name
}

@Composable
internal fun memoryBackendStatusColor(state: String): Color {
    val colors = Palette.colors
    return when (state) {
        "ready" -> colors.online
        "needs_setup" -> colors.warning
        "error", "missing" -> colors.dangerStrong
        else -> colors.faint
    }
}

internal fun openMemoryPluginsMarketplace(hostId: String, onNavigate: (AppRoute) -> Unit) {
    onNavigate(
        AppRoute.Marketplace(
            hostId = hostId,
            tab = MarketTabKind.Discover,
            initialFilter = "plugins",
        ),
    )
}

internal fun openMemoryBackendPlugin(
    hostId: String,
    backendId: String,
    state: String,
    onNavigate: (AppRoute) -> Unit,
) {
    val parsed = parsePluginMemoryBackendId(backendId)
    if (state == "missing" || parsed == null) {
        openMemoryPluginsMarketplace(hostId, onNavigate)
    } else {
        onNavigate(AppRoute.PluginHome(hostId, parsed.pluginId))
    }
}

internal fun openExternalMemoryUrl(context: Context, url: String?) {
    if (!isValidExternalMemoryUrl(url)) return
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
        context.startActivity(intent)
    }
}

/** Subtle clickable provider source pill shown beside layer headers, Bot memory, and entry details. */
@Composable
internal fun MemorySourcePill(
    status: MemoryLayerBackendStatus,
    backends: List<PluginMemoryBackendInfo>?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (status.isBuiltin) return
    val colors = Palette.colors
    val name = memoryBackendDisplayName(status.backendId, backends, memoryBuiltinDisplayName())
    val stateNote = memoryBackendStateAnnotation(status.state)
    val dotColor = memoryBackendStatusColor(status.state)

    Surface(
        modifier = modifier
            .clip(RoundedCornerShape(999.dp))
            .clickable(onClick = onClick),
        shape = RoundedCornerShape(999.dp),
        color = colors.subtle,
        border = BorderStroke(0.5.dp, colors.line),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Text(
                text = if (stateNote != null) "$name · $stateNote" else name,
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            KettuIconView(icon = KettuIcon.OpenLink, size = 11.dp, tint = colors.ink3)
        }
    }
}

/**
 * Centered guide card shown inside a memory layer whose external provider is degraded
 * (`needs_setup`, `disabled`, `error`, or `missing`). Never silently switches back to built-in.
 */
@Composable
internal fun MemoryDegradedLayerCard(
    app: AppModel,
    host: HostModel,
    layer: MemoryLayer,
    status: MemoryLayerBackendStatus,
    providers: MemoryProvidersConfig,
    backends: List<PluginMemoryBackendInfo>?,
    onNavigate: (AppRoute) -> Unit,
    onSwitchedToBuiltin: () -> Unit,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var actionError by remember { mutableStateOf<String?>(null) }

    val providerName = memoryBackendDisplayName(status.backendId, backends, memoryBuiltinDisplayName())
    val isMissing = status.state == "missing"
    val title = when (status.state) {
        "needs_setup" -> KettuStrings.tf("%@ needs setup", providerName)
        "disabled" -> KettuStrings.tf("%@ is turned off", providerName)
        "missing" -> KettuStrings.tf("%@ is not installed", providerName)
        else -> KettuStrings.tf("%@ ran into an error", providerName)
    }
    val body = when (status.state) {
        "needs_setup" -> KettuStrings.tf(
            "Complete required settings in %@ to load and save memories in this layer.",
            providerName,
        )
        "disabled" -> KettuStrings.tf(
            "Enable %@ in Marketplace to keep using it here, or switch this layer back to Kettu built-in.",
            providerName,
        )
        "missing" -> KettuStrings.tf(
            "%@ is no longer installed on this computer. Reinstall it or switch this layer back to Kettu built-in.",
            providerName,
        )
        else -> KettuStrings.tf(
            "Kettu could not reach %@ for this layer. Check its settings or switch back to Kettu built-in.",
            providerName,
        )
    }

    KettuCard(modifier = modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = if (compact) 4.dp else 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 8.dp),
        ) {
            val iconBg = if (status.state == "needs_setup") colors.warningTint else colors.subtle
            val iconTint = when (status.state) {
                "needs_setup" -> colors.warning
                "error", "missing" -> colors.dangerStrong
                else -> colors.ink2
            }
            Box(
                modifier = Modifier
                    .size(if (compact) 32.dp else 38.dp)
                    .clip(CircleShape)
                    .background(iconBg),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = if (isMissing) KettuIcon.Plug else KettuIcon.Alert,
                    size = if (compact) 16.dp else 18.dp,
                    tint = iconTint,
                )
            }

            Text(
                text = title,
                style = KettuType.rowTitle,
                color = colors.ink,
                textAlign = TextAlign.Center,
            )

            Text(
                text = body,
                style = KettuType.facts,
                color = colors.ink2,
                textAlign = TextAlign.Center,
            )

            if (status.state == "error" && !status.error.isNullOrBlank()) {
                Text(
                    text = status.error!!,
                    style = KettuType.code,
                    color = colors.dangerStrong,
                    textAlign = TextAlign.Center,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (!actionError.isNullOrBlank()) {
                Text(
                    text = actionError!!,
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                    textAlign = TextAlign.Center,
                )
            }

            Spacer(Modifier.height(2.dp))

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuButton(
                    text = if (isMissing) {
                        KettuStrings.t("Browse memory plugins")
                    } else {
                        KettuStrings.t("Open plugin settings")
                    },
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        openMemoryBackendPlugin(
                            hostId = host.id,
                            backendId = status.backendId,
                            state = status.state,
                            onNavigate = onNavigate,
                        )
                    },
                )
                KettuButton(
                    text = if (busy) KettuStrings.t("Switching…") else KettuStrings.t("Switch back to Kettu built-in"),
                    style = KettuButtonStyle.Subtle,
                    compact = compact,
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        busy = true
                        actionError = null
                        scope.launch {
                            val next = buildResetLayerProviders(providers, layer, backends)
                            runCatching { host.client.setMemoryProviders(next) }
                                .onSuccess {
                                    app.showToast(
                                        KettuStrings.tf(
                                            "%@ memory switched back to Kettu built-in",
                                            memoryLayerShortLabel(layer),
                                        ),
                                    )
                                    onSwitchedToBuiltin()
                                }
                                .onFailure { err ->
                                    actionError = err.message ?: KettuStrings.t("Memory operation failed")
                                }
                            busy = false
                        }
                    },
                )
            }
        }
    }
}

/** Small subtle semantic search indicator badge rendered inside memory search inputs. */
@Composable
internal fun SemanticSearchBadge(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(999.dp),
        color = colors.primaryBg,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 7.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            KettuIconView(icon = KettuIcon.Sparkles, size = 11.dp, tint = colors.primaryInk)
            Text(
                text = KettuStrings.t("Semantic"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.primaryInk,
            )
        }
    }
}

/** Helper checking whether a backend is an installed plugin ID matching a `memoryBackend` entry. */
internal fun hasConfiguredExternalMemory(providers: MemoryProvidersConfig): Boolean {
    if (providers.defaultBackend != BUILTIN_MEMORY_BACKEND_ID) return true
    val ov = providers.layerOverrides ?: return false
    return listOf(ov.global, ov.project, ov.bot).any { !it.isNullOrBlank() && it != BUILTIN_MEMORY_BACKEND_ID }
}
