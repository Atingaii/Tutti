package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.BotExampleSpec
import sh.kettu.kit.model.CommandOrigin
import sh.kettu.kit.model.KettuRole

internal data class TemplateFilter(
    val query: String = "",
    val personal: Boolean = false,
    val group: BotExampleSpec.Group? = null,
) {
    fun matches(vararg fields: String): Boolean {
        val term = query.trim()
        return term.isEmpty() || fields.any { it.contains(term, ignoreCase = true) }
    }
}

@Composable
internal fun TemplateLibrary(
    filter: TemplateFilter,
    update: (TemplateFilter) -> Unit,
    roles: List<KettuRole>,
    loading: Boolean,
    failed: Boolean,
    online: Boolean,
    editable: Boolean,
    reload: () -> Unit,
    onNew: () -> Unit,
    onSelect: (KettuRole) -> Unit,
    onStarter: (BotExampleSpec) -> Unit,
) {
    val colors = Palette.colors
    val found = roles.filter { filter.group == null && filter.matches(it.title, it.description, it.ref) }
    val mine = found.filter { it.origin == CommandOrigin.User }
    val plugins = if (filter.personal) emptyList() else found.filter { it.origin is CommandOrigin.Plugin }
    val starters = BotExampleSpec.ALL.filter {
        !filter.personal && (filter.group == null || filter.group == it.group) &&
            filter.matches(BotV2Labels.exampleTitle(it), BotV2Labels.exampleSubtitle(it), it.defaultHandle, BotV2Labels.exampleGroup(it.group))
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            BotInlineField(
                value = filter.query,
                onValueChange = { update(filter.copy(query = it)) },
                placeholder = KettuStrings.t("Search templates"),
                modifier = Modifier.weight(1f),
            )
            if (editable) {
                TextButton(onClick = onNew) {
                    KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.control)
                    Text(KettuStrings.t("New template"), color = colors.control, modifier = Modifier.padding(start = 4.dp))
                }
            }
        }
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            item {
                FilterLabel(KettuStrings.t("All templates"), filter.group == null && !filter.personal) {
                    update(TemplateFilter(query = filter.query))
                }
            }
            if (editable || mine.isNotEmpty() || filter.personal) item {
                FilterLabel(KettuStrings.t("My templates"), filter.personal) {
                    update(TemplateFilter(query = filter.query, personal = true))
                }
            }
            for (group in BotExampleSpec.Group.entries) item {
                FilterLabel(BotV2Labels.exampleGroup(group), group == filter.group) {
                    update(TemplateFilter(query = filter.query, group = group))
                }
            }
        }
        key(filter) {
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 140.dp),
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (loading || failed || !online) item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            when {
                                loading -> KettuStrings.t("Loading…")
                                !online -> KettuStrings.t("You can still use the built-in templates.")
                                else -> KettuStrings.t("Couldn’t load templates")
                            },
                            color = colors.ink2,
                            style = KettuType.facts,
                            modifier = Modifier.weight(1f),
                        )
                        if (failed && online) TextButton(onClick = reload) {
                            Text(KettuStrings.t("Reload templates"), color = colors.control)
                        }
                    }
                }
                if (mine.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(KettuStrings.t("My templates"), style = KettuType.rowTitle, color = colors.ink)
                    }
                    items(mine, key = { "own:" + it.ref }) { role -> RoleCard(role) { onSelect(role) } }
                }
                if (starters.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(KettuStrings.t("Starter templates"), style = KettuType.rowTitle, color = colors.ink)
                    }
                    items(starters, key = { "built-in:" + it.id }) { spec ->
                        val title = BotV2Labels.exampleTitle(spec)
                        TemplateCard(title, BotV2Labels.exampleSubtitle(spec), onClick = { onStarter(spec) }) {
                            BotAvatarView(avatar = spec.avatar, name = title, size = 34.dp)
                        }
                    }
                }
                if (plugins.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(KettuStrings.t("Plugin templates"), style = KettuType.rowTitle, color = colors.ink)
                    }
                    items(plugins, key = { "plugin:" + it.ref }) { role -> RoleCard(role) { onSelect(role) } }
                }
                if (!loading && mine.isEmpty() && starters.isEmpty() && plugins.isEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Column(Modifier.padding(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            val empty = filter.personal && filter.query.isBlank() && !failed && online
                            Text(
                                if (empty) KettuStrings.t("No personal templates yet") else KettuStrings.t("No matching templates"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            if (empty) Text(KettuStrings.t("Your templates are saved on this computer."), color = colors.ink2, style = KettuType.facts)
                            else TextButton(onClick = { update(TemplateFilter()) }) {
                                Text(KettuStrings.t("All templates"), color = colors.control)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FilterLabel(text: String, active: Boolean, select: () -> Unit) {
    val colors = Palette.colors
    TextButton(onClick = select, modifier = Modifier.semantics { selected = active }) {
        Text(
            text,
            style = KettuType.facts,
            fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
            color = if (active) colors.control else colors.ink2,
        )
    }
}

@Composable
private fun RoleCard(role: KettuRole, onClick: () -> Unit) {
    val plugin = (role.origin as? CommandOrigin.Plugin)?.title
    val note = role.description
    TemplateCard(role.title, note, onClick) {
        Text(plugin ?: KettuStrings.t("My templates"), style = KettuType.tag, color = Palette.colors.control, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun TemplateCard(title: String, note: String, onClick: () -> Unit, header: @Composable () -> Unit) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier.fillMaxWidth().border(1.dp, colors.lineSubtle, shape).clip(shape).clickable(onClick = onClick).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        header()
        Text(title, style = KettuType.rowTitle, color = colors.ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (note.isNotBlank()) Text(note, style = KettuType.facts, color = colors.ink2, maxLines = 3, overflow = TextOverflow.Ellipsis)
    }
}
