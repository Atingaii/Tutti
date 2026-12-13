package cn.sparkon.tutti.ui.plugins

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.PluginPanelEntry
import sh.kettu.kit.model.PluginPanelId
import sh.kettu.kit.model.collectPluginPanels
import java.util.Locale

// ============================================================================
// "Add a panel" Bottom Sheet (hi-fi `g6-live/plugin-add.html` & iOS AddPanelSheet)
// ============================================================================

/**
 * Modal sheet content listing installed enabled plugins that declare Workbench pane views,
 * marking opened vs. `Needs setup` plugins, plus a `Find plugins in Marketplace` link.
 */
@Composable
fun AddPanelSheetContent(
    plugins: List<InstalledKettuPlugin>,
    openedPanelIds: Set<PluginPanelId>,
    onSelectPanel: (PluginPanelEntry) -> Unit,
    onOpenMarketplace: () -> Unit,
) {
    val colors = Palette.colors
    val locale = remember { Locale.getDefault().toLanguageTag() }
    val entries = remember(plugins) { collectPluginPanels(plugins) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = KettuStrings.t("Add a panel"),
            style = KettuType.navTitle,
            color = colors.ink,
            modifier = Modifier.padding(horizontal = 4.dp),
        )

        if (entries.isEmpty()) {
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(16.dp)) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Puzzle, size = 26.dp, tint = colors.faint)
                    Text(
                        text = KettuStrings.t("No plugin panels installed"),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.t("Install plugins that provide panels (such as Linear, Sentry, or Vercel) from Marketplace."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }
        } else {
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                entries.forEachIndexed { idx, entry ->
                    if (idx > 0) {
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.lineSubtle,
                            modifier = Modifier.padding(start = 56.dp),
                        )
                    }
                    val opened = entry.panelId in openedPanelIds
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelectPanel(entry) }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        PluginPanelMark(plugin = entry.plugin, locale = locale, size = 32.dp, cornerRadius = 9.dp)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = entry.displayTitle(locale),
                                style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val desc = entry.view.shownDescription(locale)
                                ?: entry.plugin.contents.shownDescription(locale).takeIf { it.isNotBlank() }
                            if (desc != null) {
                                Text(
                                    text = desc,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        when {
                            entry.needsSetup -> KettuTag(
                                text = KettuStrings.t("Needs setup"),
                                color = colors.warning,
                                background = colors.warningTint,
                            )
                            opened -> KettuTag(
                                text = KettuStrings.t("Opened"),
                                color = colors.primaryInk,
                                background = colors.primaryBg,
                            )
                            else -> KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.control)
                        }
                    }
                }
            }
        }

        // Find plugins in Marketplace row
        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onOpenMarketplace)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                KettuIconView(icon = KettuIcon.Marketplace, size = 20.dp, tint = colors.control)
                Text(
                    text = KettuStrings.t("Find plugins in Marketplace"),
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
            }
        }

        Text(
            text = KettuStrings.t("Panels stay pinned in your Workbench on this computer. Remove one anytime from its menu."),
            style = KettuType.tag,
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 6.dp),
        )
        Spacer(Modifier.height(10.dp))
    }
}
