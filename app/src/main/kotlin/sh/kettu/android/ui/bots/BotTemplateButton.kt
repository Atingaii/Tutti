package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import kotlinx.coroutines.CancellationException
import sh.kettu.kit.client.botInstructions
import sh.kettu.kit.client.kettuRoles
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.CommandOrigin
import sh.kettu.kit.model.KettuRole

/** A selection is local to the computer and editor that opened it. */
@Composable
internal fun BotTemplateButton(
    host: HostModel,
    current: String,
    enabled: Boolean,
    onApply: (String, String) -> Unit,
) {
    val colors = Palette.colors
    var open by remember(host) { mutableStateOf(false) }
    TextButton(onClick = { open = true }, enabled = enabled) {
        Text(KettuStrings.t("Use role template"), color = if (enabled) colors.control else colors.disabled)
    }
    if (!open) return
    key(host) {
        var roles by remember { mutableStateOf<List<KettuRole>?>(null) }
        var selected by remember { mutableStateOf<KettuRole?>(null) }
        var body by remember { mutableStateOf<String?>(null) }
        var failure by remember { mutableStateOf<String?>(null) }
        var attempt by remember { mutableStateOf(0) }
        LaunchedEffect(selected, attempt) {
            val source = selected
            failure = null
            body = null
            try {
                if (source == null) {
                    roles = host.client.kettuRoles()
                } else {
                    val text = host.client.botInstructions(source)
                    if (text.length > BOT_ROLE_MAX_CHARS) {
                        failure = KettuStrings.t("Shorten the template to 20,000 characters to use it in a Bot.")
                    } else {
                        body = text
                    }
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                failure = if (error is HostRpcException && error.code == "template_changed") {
                    KettuStrings.t("This template changed. Choose it again.")
                } else {
                    KettuStrings.t("Couldn’t load templates")
                }
            }
        }
        fun reload() {
            roles = null
            selected = null
            body = null
            failure = null
            attempt++
        }
        val item = selected
        val instructions = body
        val message = failure
        val choices = roles
        AlertDialog(
            onDismissRequest = { open = false },
            title = {
                Text(item?.title ?: KettuStrings.t("Role templates"), style = KettuType.navTitle, color = colors.ink)
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    when {
                        message != null -> Text(message, style = KettuType.body, color = colors.dangerStrong)
                        item != null && instructions != null -> {
                            Text(
                                KettuStrings.t("Only the instructions are copied. The model, tools and access stay the same."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            Text(
                                instructions,
                                style = KettuType.body,
                                color = colors.ink,
                                modifier = Modifier.verticalScroll(rememberScrollState()),
                            )
                        }
                        item != null || choices == null -> Text(KettuStrings.t("Loading…"), color = colors.ink2)
                        choices.isEmpty() -> Text(
                            KettuStrings.t("No templates on this computer. Save one in Bot settings on desktop or web."),
                            style = KettuType.body,
                            color = colors.ink2,
                        )
                        else -> Column(
                            modifier = Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState()),
                        ) {
                            choices.forEach { choice ->
                                Column(
                                    Modifier.fillMaxWidth()
                                        .clickable { selected = choice }
                                        .padding(vertical = 10.dp),
                                ) {
                                    Text(choice.title, style = KettuType.rowTitle, color = colors.ink)
                                    val source = (choice.origin as? CommandOrigin.Plugin)?.title
                                    val detail = listOfNotNull(source, choice.description.takeIf { it.isNotBlank() })
                                        .joinToString(" · ")
                                    if (detail.isNotBlank()) Text(detail, style = KettuType.facts, color = colors.ink2)
                                }
                            }
                        }
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { open = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
            confirmButton = {
                if (message != null) {
                    TextButton(onClick = ::reload) {
                        Text(KettuStrings.t("Reload templates"), color = colors.control)
                    }
                } else if (item != null && instructions != null) {
                    TextButton(
                        enabled = enabled,
                        onClick = {
                            onApply(item.title, instructions)
                            open = false
                        },
                    ) {
                        val label = if (current.isNotBlank() && current != instructions) {
                            KettuStrings.t("Replace instructions")
                        } else {
                            KettuStrings.t("Use template")
                        }
                        Text(label, color = if (enabled) colors.control else colors.disabled)
                    }
                }
            },
        )
    }
}
