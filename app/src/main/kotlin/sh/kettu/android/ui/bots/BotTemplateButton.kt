package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.Dialog
import cn.sparkon.tutti.ui.common.KettuButton
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import sh.kettu.kit.client.BotTemplate
import sh.kettu.kit.client.botTemplate
import sh.kettu.kit.client.commandsAndRoles
import sh.kettu.kit.client.createBotTemplate
import sh.kettu.kit.client.deleteBotTemplate
import sh.kettu.kit.client.kettuRoles
import sh.kettu.kit.client.updateBotTemplate
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.BotExampleSpec
import sh.kettu.kit.model.KettuRole

/** Keep navigation and pending work bound to the computer that opened the gallery. */
@Composable
internal fun BotTemplateButton(
    host: HostModel,
    name: String,
    current: String,
    enabled: Boolean,
    initiallyOpen: Boolean = false,
    onApply: (BotTemplate, BotExampleSpec?) -> Unit,
) {
    val colors = Palette.colors
    var open by remember(host) { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (initiallyOpen) open = true
    }
    TextButton(onClick = { open = true }, enabled = enabled) {
        Text(KettuStrings.t("Choose a template"), color = if (enabled) colors.control else colors.disabled)
    }
    if (open) key(host) {
        BotTemplateDialog(host, name, current, enabled, onClose = { open = false }) { draft, starter ->
            if (enabled) {
                onApply(draft, starter)
                open = false
            }
        }
    }
}

private data class Preview(val draft: BotTemplate, val starter: BotExampleSpec? = null)

@Composable
private fun BotTemplateDialog(
    host: HostModel,
    name: String,
    current: String,
    enabled: Boolean,
    onClose: () -> Unit,
    onApply: (BotTemplate, BotExampleSpec?) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val online = host.isOnline
    var library by remember { mutableStateOf<List<KettuRole>?>(null) }
    var editable by remember { mutableStateOf(false) }
    var loadError by remember { mutableStateOf(false) }
    var refresh by remember { mutableStateOf(0) }
    var filter by remember { mutableStateOf(TemplateFilter()) }
    var reading by remember { mutableStateOf<KettuRole?>(null) }
    var preview by remember { mutableStateOf<Preview?>(null) }
    var editing by remember { mutableStateOf<TemplateEdit?>(null) }
    var saving by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var discarding by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var changed by remember { mutableStateOf(false) }

    LaunchedEffect(online, refresh) {
        editable = false
        loadError = false
        library = null
        if (!online) return@LaunchedEffect
        try {
            library = host.client.kettuRoles()
            editable = host.client.commandsAndRoles().roleEditing
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            loadError = true
        }
    }
    LaunchedEffect(online, reading) {
        val role = reading ?: return@LaunchedEffect
        try {
            if (online) preview = Preview(host.client.botTemplate(role))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            failure = if (error is HostRpcException && error.code == "template_changed") {
                KettuStrings.t("This template changed. Choose it again.")
            } else {
                KettuStrings.t("Couldn’t load templates")
            }
            refresh++
        } finally {
            if (reading == role) reading = null
        }
    }

    fun back() {
        if (saving) return
        failure = null
        when {
            editing != null && changed -> discarding = true
            editing != null -> editing = null
            reading != null -> reading = null
            preview != null -> preview = null
            else -> onClose()
        }
    }

    fun edit(initial: TemplateEdit) {
        failure = null
        changed = false
        editing = initial
    }

    fun write(remove: Boolean = false, action: suspend () -> Unit) {
        if (saving || !editable || !online) return
        saving = true
        failure = null
        scope.launch {
            try {
                action()
                editing = null
                preview = null
                filter = TemplateFilter(personal = true)
                refresh++
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                failure = if (remove) KettuStrings.t("Delete failed") else KettuStrings.t("Save failed")
            } finally {
                saving = false
            }
        }
    }

    val editor = editing
    val selection = preview
    val browse = editor == null && selection == null && reading == null
    val title = when {
        editor?.source != null -> KettuStrings.t("Edit template")
        editor != null -> KettuStrings.t("New template")
        browse -> KettuStrings.t("Bot templates")
        else -> KettuStrings.t("Template preview")
    }
    Dialog(onDismissRequest = ::back, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            color = colors.card,
            shape = RoundedCornerShape(22.dp),
            modifier = Modifier.imePadding().padding(12.dp).widthIn(max = 640.dp).heightIn(max = 760.dp).fillMaxSize(),
        ) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (!browse) {
                        TextButton(onClick = ::back, enabled = !saving) {
                            Text(if (editor != null) KettuStrings.t("Cancel") else KettuStrings.t("Back"), color = colors.control)
                        }
                    }
                    Column(Modifier.weight(1f)) {
                        Text(title, style = KettuType.navTitle, color = colors.ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(hostState.name, style = KettuType.facts, color = colors.ink2, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (browse) {
                        TextButton(onClick = onClose) { Text(KettuStrings.t("Close"), color = colors.ink2) }
                    } else if (editor?.source != null) {
                        TextButton(enabled = !saving && online && editable, onClick = { deleting = true }) {
                            Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                        }
                    }
                }
                HorizontalDivider(color = colors.lineSubtle)
                failure?.let { Text(it, color = colors.dangerStrong, style = KettuType.facts, modifier = Modifier.padding(top = 8.dp)) }
                when {
                    editor != null -> TemplateEditor(
                        initial = editor,
                        currentName = name,
                        currentBody = current,
                        enabled = online && editable,
                        saving = saving,
                        onChange = { changed = it },
                        onSave = { titleText, description, body ->
                            val source = editor.source
                            val slug = templateSlug(titleText, library.orEmpty())
                            write {
                                if (source == null) {
                                    host.client.createBotTemplate(slug, titleText, description, body)
                                } else {
                                    host.client.updateBotTemplate(source, titleText, description, body)
                                }
                            }
                        },
                    )
                    selection != null -> TemplatePreview(
                        preview = selection,
                        current = current,
                        editable = editable && online,
                        enabled = enabled,
                        onEdit = ::edit,
                        onApply = { onApply(selection.draft, selection.starter) },
                    )
                    reading != null -> Text(KettuStrings.t("Loading…"), color = colors.ink2, modifier = Modifier.padding(16.dp))
                    else -> TemplateLibrary(
                        filter = filter,
                        update = { filter = it },
                        roles = library.orEmpty(),
                        loading = online && !loadError && library == null,
                        failed = loadError,
                        editable = editable && online,
                        online = online,
                        reload = {
                            failure = null
                            refresh++
                        },
                        onNew = { edit(TemplateEdit()) },
                        onSelect = { role ->
                            failure = null
                            reading = role
                        },
                        onStarter = { item ->
                            failure = null
                            preview = Preview(
                                BotTemplate(
                                    slug = item.id,
                                    title = BotV2Labels.exampleTitle(item),
                                    description = BotV2Labels.exampleSubtitle(item),
                                    body = BotV2Labels.exampleRoleMarkdown(item),
                                ),
                                item,
                            )
                        },
                    )
                }
            }
        }
    }
    if (deleting || discarding) {
        val remove = deleting
        fun cancel() {
            deleting = false
            discarding = false
        }
        AlertDialog(
            onDismissRequest = ::cancel,
            title = { Text(if (remove) KettuStrings.t("Delete template") else KettuStrings.t("Discard changes?")) },
            text = { Text(if (remove) KettuStrings.t("Existing Bots will keep their instructions.") else KettuStrings.t("Your changes won’t be saved.")) },
            dismissButton = { TextButton(onClick = ::cancel) { Text(KettuStrings.t("Cancel")) } },
            confirmButton = {
                TextButton(onClick = {
                    cancel()
                    val source = editor?.source
                    if (remove && source != null) {
                        write(remove = true) { host.client.deleteBotTemplate(source) }
                    } else {
                        editing = null
                    }
                }) { Text(if (remove) KettuStrings.t("Delete") else KettuStrings.t("Discard"), color = colors.dangerStrong) }
            },
        )
    }
}

@Composable
private fun TemplatePreview(
    preview: Preview,
    current: String,
    editable: Boolean,
    enabled: Boolean,
    onEdit: (TemplateEdit) -> Unit,
    onApply: () -> Unit,
) {
    val colors = Palette.colors
    val draft = preview.draft
    val long = draft.body.length > BOT_ROLE_MAX_CHARS
    val replace = current.isNotBlank() && current != draft.body
    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(top = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                preview.starter?.let { BotAvatarView(avatar = it.avatar, name = draft.title, size = 44.dp) }
                Column {
                    Text(draft.title, style = KettuType.navTitle, color = colors.ink)
                    if (draft.description.isNotBlank()) Text(draft.description, style = KettuType.facts, color = colors.ink2)
                }
            }
            if (editable) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (draft.version != null) {
                        TextButton(onClick = { onEdit(TemplateEdit(draft, draft.title, draft.description, draft.body)) }) {
                            Text(KettuStrings.t("Edit template"), color = colors.control)
                        }
                    }
                    TextButton(onClick = { onEdit(TemplateEdit(null, draft.title, draft.description, draft.body)) }) {
                        KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.control)
                        Text(
                            if (preview.starter != null) KettuStrings.t("Customize") else KettuStrings.t("Duplicate"),
                            modifier = Modifier.padding(start = 6.dp),
                            color = colors.control,
                        )
                    }
                }
            }
            HorizontalDivider(color = colors.lineSubtle)
            Text(draft.body, style = KettuType.body, color = colors.ink)
        }
        Text(
            if (long) KettuStrings.t("Shorten the template to 20,000 characters to use it in a Bot.")
            else KettuStrings.t("Only the instructions are copied. The model, tools and access stay the same."),
            style = KettuType.facts,
            color = if (long) colors.dangerStrong else colors.ink2,
        )
        KettuButton(
            text = if (replace) KettuStrings.t("Replace instructions") else KettuStrings.t("Use template"),
            enabled = enabled && !long,
            onClick = onApply,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
