package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import sh.kettu.kit.client.BotTemplate
import sh.kettu.kit.model.KettuRole

internal data class TemplateEdit(
    val source: BotTemplate? = null,
    val title: String = "",
    val description: String = "",
    val body: String = "",
)

/** Keep file names portable, including for titles with no ASCII words. */
internal fun templateSlug(title: String, roles: List<KettuRole>): String {
    val occupied = roles.mapTo(mutableSetOf()) { it.ref.substringAfterLast(':').lowercase() }
    val portable = title.lowercase().replace(Regex("[^a-z0-9]+"), "-").take(48).trim('-')
    val reserved = Regex("con|aux|prn|nul|com[1-9]|lpt[1-9]")
    val base = portable.takeUnless { it.isEmpty() || reserved.matches(it) } ?: "custom-role"
    var slug = base
    var suffix = 2
    while (slug in occupied) slug = base + "-" + suffix++
    return slug
}

@Composable
internal fun TemplateEditor(
    initial: TemplateEdit,
    currentName: String,
    currentBody: String,
    enabled: Boolean,
    saving: Boolean,
    onChange: (Boolean) -> Unit,
    onSave: (String, String, String) -> Unit,
) {
    val colors = Palette.colors
    var title by remember(initial) { mutableStateOf(initial.title) }
    var description by remember(initial) { mutableStateOf(initial.description) }
    var body by remember(initial) { mutableStateOf(initial.body) }
    val changed = title != initial.title || description != initial.description || body != initial.body
    LaunchedEffect(changed) { onChange(changed) }
    val long = remember(body) { body.encodeToByteArray().size > 32 * 1024 }
    val ready = enabled && !saving && title.isNotBlank() && title.length <= 100 && description.length <= 500 &&
        body.isNotBlank() && !long && (changed || initial.source == null)
    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(KettuStrings.t("Template name"), style = KettuType.rowTitle, color = colors.ink)
            BotInlineField(
                value = title,
                onValueChange = { if (!saving && it.length <= 100) title = it },
                placeholder = KettuStrings.t("Bot name"),
            )
            BotInlineField(
                value = description,
                onValueChange = { if (!saving && it.length <= 500) description = it },
                placeholder = KettuStrings.t("Short description (optional)"),
            )
            Text(KettuStrings.t("Template instructions"), style = KettuType.rowTitle, color = colors.ink)
            if (initial.source == null && currentBody.isNotBlank() && body.isEmpty()) {
                TextButton(
                    enabled = !saving,
                    onClick = {
                        if (title.isBlank()) title = currentName
                        body = currentBody
                    },
                ) { Text(KettuStrings.t("Fill from current Bot"), color = colors.control) }
            }
            BasicTextField(
                value = body,
                onValueChange = { body = it },
                enabled = !saving,
                textStyle = KettuType.body.copy(color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth().border(1.dp, colors.lineSubtle, RoundedCornerShape(12.dp)).padding(12.dp),
                decorationBox = { inner ->
                    Box(Modifier.heightIn(min = 160.dp)) {
                        if (body.isEmpty()) {
                            Text(
                                KettuStrings.t("Describe what to do, what to avoid and how to deliver the result."),
                                style = KettuType.body,
                                color = colors.ink2,
                            )
                        }
                        inner()
                    }
                },
            )
            if (long) {
                Text(KettuStrings.t("Template instructions can be up to 32 KiB."), style = KettuType.facts, color = colors.dangerStrong)
            } else if (body.length > BOT_ROLE_MAX_CHARS) {
                Text(KettuStrings.t("Shorten the template to 20,000 characters to use it in a Bot."), style = KettuType.facts, color = colors.ink2)
            }
            Text(KettuStrings.t("Changes to a template won’t affect existing Bots."), style = KettuType.facts, color = colors.ink2)
        }
        KettuButton(
            text = KettuStrings.t("Save template"),
            enabled = ready,
            loading = saving,
            modifier = Modifier.fillMaxWidth(),
            onClick = { onSave(title.trim(), description.trim(), body.trim()) },
        )
    }
}
