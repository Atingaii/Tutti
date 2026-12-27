package cn.sparkon.tutti.ui.files

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.topSafeInsetPadding
import sh.kettu.kit.client.isFileConflict
import sh.kettu.kit.client.readFile
import sh.kettu.kit.client.writeFile
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.CodeChanges
import sh.kettu.kit.model.EditorFindEngine
import sh.kettu.kit.model.EditorFindMatch
import sh.kettu.kit.model.EditorFindOptions
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.FileWriteLimits

/** Result of settling a completed file write against the editor's live text. */
internal data class FileEditorSaveOutcome(
    val baseText: String,
    val fileVersion: String,
    val stillDirty: Boolean,
) {
    val shouldClose: Boolean
        get() = !stillDirty
}

/**
 * Reconciles a successful `files.write` response with the current editor text.
 * Only the snapshot actually written ([savedText]) becomes the new clean baseline; if the user
 * edited the buffer while the write was in flight, the editor stays dirty and remains open.
 */
internal fun resolveFileEditorSaveOutcome(
    savedText: String,
    currentText: String,
    writtenVersion: String,
): FileEditorSaveOutcome = FileEditorSaveOutcome(
    baseText = savedText,
    fileVersion = writtenVersion,
    stillDirty = currentText != savedText,
)

/**
 * Indents or outdents every line covered by [value]'s selection and shifts the selection
 * to match the edited text without crossing line boundaries.
 *
 * When the selection starts at offset `0`, `lineStart` must short-circuit to `0` rather than
 * clamping `selStart - 1` to `0` and inspecting `text[0]` with `lastIndexOf('\n', 0)` (which
 * produces `lineStart = 1` on texts beginning with `'\n'`). A non-empty selection ending right
 * after a `'\n'` only affects the lines before that newline.
 */
internal fun adjustFileEditorIndent(
    value: TextFieldValue,
    outdent: Boolean,
): TextFieldValue {
    val text = value.text
    val selStart = value.selection.min.coerceIn(0, text.length)
    val selEnd = value.selection.max.coerceIn(selStart, text.length)
    val lineStart = if (selStart == 0) {
        0
    } else {
        text.lastIndexOf('\n', selStart - 1).let { if (it < 0) 0 else it + 1 }
    }
    val effectiveEnd = if (selEnd > selStart && text[selEnd - 1] == '\n') {
        selEnd - 1
    } else {
        selEnd
    }
    val lineEnd = text.indexOf('\n', effectiveEnd).let { if (it < 0) text.length else it }
    val block = text.substring(lineStart, lineEnd)
    val lines = block.split('\n')
    var deltaStart = 0
    var deltaTotal = 0
    var lastLineLength = 0
    val transformed = lines.mapIndexed { idx, line ->
        val nextLine = if (!outdent) {
            if (idx == 0) deltaStart = 2
            deltaTotal += 2
            "  $line"
        } else {
            val removed = when {
                line.startsWith("\t") -> 1
                line.startsWith("  ") -> 2
                line.startsWith(" ") -> 1
                else -> 0
            }
            if (idx == 0) deltaStart = -removed
            deltaTotal -= removed
            line.drop(removed)
        }
        lastLineLength = nextLine.length
        nextLine
    }.joinToString("\n")
    val updated = text.substring(0, lineStart) + transformed + text.substring(lineEnd)
    val lastLineUpdatedStart = lineStart + transformed.length - lastLineLength
    val nextStart = (selStart + deltaStart).coerceIn(lineStart, updated.length)
    val minNextEnd = if (effectiveEnd < selEnd) nextStart else maxOf(nextStart, lastLineUpdatedStart)
    val nextEnd = (selEnd + deltaTotal).coerceIn(minNextEnd, updated.length)
    val nextSelection = if (value.selection.reversed) {
        TextRange(nextEnd, nextStart)
    } else {
        TextRange(nextStart, nextEnd)
    }
    return TextFieldValue(updated, nextSelection)
}

private data class DraftPersistSnapshot(
    val text: String,
    val baseVersion: String?,
    val selectionStart: Int,
    val selectionEnd: Int,
)

private class DraftPersistenceGuard(initialSaved: DraftPersistSnapshot? = null) {
    @Volatile
    var closed: Boolean = false

    @Volatile
    var lastSaved: DraftPersistSnapshot? = initialSaved

    var debounceJob: Job? = null
}

/**
 * Full-screen monospace text editor for project files (D3 / `g6-workbench`).
 *
 * Features synchronized line numbers, active-line tint, Git diff gutter indicators,
 * undo/redo/indent/outdent keyboard accessory bar, floating Find & Replace bar,
 * unsaved-changes discard confirmation, private disk-backed draft recovery across
 * Activity recreation / process death, and SHA-256 save conflict resolution (`Reload` / `Keep mine`).
 */
@Composable
fun FileEditorScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    filePath: String,
    initialText: String,
    initialVersion: String?,
    codeChanges: CodeChanges = CodeChanges(),
    draftId: String? = null,
    hostLoaded: Boolean = true,
    onSaved: (text: String, version: String, closeEditor: Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val keyboard = LocalSoftwareKeyboardController.current

    val draftStore = app.fileEditorDrafts
    val ownDraftId = rememberSaveable(host.id, projectPath, filePath) { FileEditorDraftStore.newDraftId() }
    val activeDraftId = draftId ?: ownDraftId
    val draftSession = remember(draftStore, activeDraftId, host.id) {
        draftStore.beginSession(activeDraftId, host.id)
    }

    val restoredDraft = remember(activeDraftId, host.id, projectPath, filePath) {
        draftStore.readMatching(
            draftId = activeDraftId,
            hostId = host.id,
            projectPath = projectPath,
            filePath = filePath,
        )
    }
    val initialEditorState = remember(activeDraftId, host.id, projectPath, filePath) {
        resolveFileEditorInitialState(
            initialText = initialText,
            initialVersion = initialVersion,
            restoredDraft = restoredDraft,
            hostLoaded = hostLoaded,
        )
    }

    var baseText by remember(activeDraftId, filePath) { mutableStateOf(initialEditorState.baseText) }
    var fileVersion by remember(activeDraftId, filePath) { mutableStateOf(initialEditorState.fileVersion) }
    var restoredNeedsResolution by remember(activeDraftId, filePath) {
        mutableStateOf(initialEditorState.restoredNeedsResolution)
    }
    var editorValue by remember(activeDraftId, filePath) {
        mutableStateOf(
            TextFieldValue(
                text = initialEditorState.editorText,
                selection = TextRange(initialEditorState.selectionStart, initialEditorState.selectionEnd),
            ),
        )
    }

    val draftGuard = remember(activeDraftId) {
        val initialSaved = restoredDraft?.let {
            DraftPersistSnapshot(
                text = it.text,
                baseVersion = it.baseVersion,
                selectionStart = initialEditorState.selectionStart,
                selectionEnd = initialEditorState.selectionEnd,
            )
        }
        DraftPersistenceGuard(initialSaved)
    }

    val history = remember(activeDraftId, filePath) { FileEditorHistory() }

    var saving by remember { mutableStateOf(false) }
    var showDiscardConfirm by remember { mutableStateOf(false) }
    var showConflictDialog by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }

    var showFindBar by remember { mutableStateOf(false) }
    var findQuery by remember { mutableStateOf("") }
    var replaceText by remember { mutableStateOf("") }
    var showReplaceRow by remember { mutableStateOf(false) }
    var findOptions by remember { mutableStateOf(EditorFindOptions()) }
    var activeMatchIdx by remember { mutableIntStateOf(0) }

    val dirty = editorValue.text != baseText || restoredNeedsResolution
    val byteLimit = remember(filePath) { FileWriteLimits.limitForPath(filePath) }
    val currentBytes = remember(editorValue.text) { utf8ByteLength(editorValue.text) }
    val overLimit = currentBytes > byteLimit

    fun currentDraftSnapshot(): DraftPersistSnapshot = DraftPersistSnapshot(
        text = editorValue.text,
        baseVersion = fileVersion,
        selectionStart = editorValue.selection.start,
        selectionEnd = editorValue.selection.end,
    )

    fun persistDraftSnapshot(snap: DraftPersistSnapshot) {
        if (draftGuard.closed || snap == draftGuard.lastSaved) return
        val saved = draftStore.save(
            draftSession,
            FileEditorDraft(
                hostId = host.id,
                projectPath = projectPath,
                filePath = filePath,
                text = snap.text,
                baseVersion = snap.baseVersion,
                selectionStart = snap.selectionStart,
                selectionEnd = snap.selectionEnd,
                updatedAtMs = System.currentTimeMillis(),
            ),
        )
        if (saved) {
            draftGuard.lastSaved = snap
        }
    }

    fun flushDraftNow() {
        draftGuard.debounceJob?.cancel()
        draftGuard.debounceJob = null
        if (draftGuard.closed) return
        val isDirtyNow = editorValue.text != baseText || restoredNeedsResolution
        if (!isDirtyNow) {
            if (draftGuard.lastSaved != null) {
                draftStore.delete(activeDraftId)
                draftGuard.lastSaved = null
            }
            return
        }
        persistDraftSnapshot(currentDraftSnapshot())
    }

    fun deleteDraftAndClose() {
        draftGuard.closed = true
        draftGuard.debounceJob?.cancel()
        draftGuard.debounceJob = null
        draftGuard.lastSaved = null
        draftStore.closeAndDelete(activeDraftId)
    }

    LaunchedEffect(draftStore) {
        withContext(Dispatchers.IO) {
            draftStore.pruneExpired()
        }
    }

    LaunchedEffect(activeDraftId, editorValue.text, editorValue.selection, fileVersion, dirty) {
        if (draftGuard.closed) return@LaunchedEffect
        draftGuard.debounceJob?.cancel()
        if (!dirty) {
            if (draftGuard.lastSaved != null) {
                draftGuard.lastSaved = null
                withContext(Dispatchers.IO) {
                    draftStore.delete(activeDraftId)
                }
            }
            return@LaunchedEffect
        }
        val snap = currentDraftSnapshot()
        if (snap == draftGuard.lastSaved) return@LaunchedEffect
        draftGuard.debounceJob = scope.launch {
            delay(250L)
            withContext(Dispatchers.IO) {
                persistDraftSnapshot(snap)
            }
        }
    }

    DisposableEffect(lifecycleOwner, activeDraftId) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE || event == Lifecycle.Event.ON_STOP) {
                flushDraftNow()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            flushDraftNow()
        }
    }

    val findResult = remember(editorValue.text, findQuery, findOptions, showFindBar) {
        if (!showFindBar || findQuery.isEmpty()) {
            Result.success(emptyList())
        } else {
            EditorFindEngine.findAll(editorValue.text, findQuery, findOptions)
        }
    }
    val matches: List<EditorFindMatch> = findResult.getOrDefault(emptyList())
    val regexError: String? = findResult.exceptionOrNull()?.message

    LaunchedEffect(matches.size) {
        if (matches.isEmpty()) {
            activeMatchIdx = 0
        } else if (activeMatchIdx >= matches.size) {
            activeMatchIdx = 0
        }
    }

    fun pushUndoSnapshot(prev: TextFieldValue) {
        history.push(prev)
    }

    fun updateText(next: TextFieldValue, recordUndo: Boolean = true) {
        if (recordUndo && next.text != editorValue.text) {
            pushUndoSnapshot(editorValue)
        }
        editorValue = next
    }

    fun performUndo() {
        val prev = history.undo(editorValue) ?: return
        editorValue = prev
    }

    fun performRedo() {
        val next = history.redo(editorValue) ?: return
        editorValue = next
    }

    fun adjustIndent(outdent: Boolean) {
        updateText(adjustFileEditorIndent(editorValue, outdent = outdent))
    }

    fun jumpToMatch(index: Int) {
        if (matches.isEmpty()) return
        val wrapped = ((index % matches.size) + matches.size) % matches.size
        activeMatchIdx = wrapped
        val target = matches[wrapped]
        editorValue = editorValue.copy(selection = TextRange(target.start, target.end))
    }

    fun performSave(forceOverwrite: Boolean = false) {
        if (saving || overLimit) return
        val savedText = editorValue.text
        val expectedVersion = if (forceOverwrite) null else fileVersion
        saving = true
        saveError = null
        scope.launch {
            try {
                val written = host.client.writeFile(
                    projectPath = projectPath,
                    path = filePath,
                    text = savedText,
                    version = expectedVersion,
                )
                val outcome = resolveFileEditorSaveOutcome(
                    savedText = savedText,
                    currentText = editorValue.text,
                    writtenVersion = written.version,
                )
                baseText = outcome.baseText
                fileVersion = outcome.fileVersion
                restoredNeedsResolution = false
                if (outcome.shouldClose) {
                    draftGuard.closed = true
                    draftGuard.debounceJob?.cancel()
                    draftGuard.debounceJob = null
                    draftGuard.lastSaved = null
                    draftStore.markClosed(activeDraftId)
                    withContext(NonCancellable + Dispatchers.IO) {
                        draftStore.closeAndDelete(activeDraftId)
                    }
                    app.showToast(KettuStrings.t("Saved"))
                } else {
                    val snap = currentDraftSnapshot()
                    withContext(NonCancellable + Dispatchers.IO) {
                        persistDraftSnapshot(snap)
                    }
                }
                onSaved(outcome.baseText, outcome.fileVersion, outcome.shouldClose)
            } catch (e: CancellationException) {
                throw e
            } catch (e: HostRpcException) {
                if (e.isFileConflict && !forceOverwrite) {
                    showConflictDialog = true
                } else {
                    saveError = e.message ?: KettuStrings.t("Couldn't save the file")
                }
            } catch (e: Throwable) {
                saveError = e.message ?: KettuStrings.t("Couldn't save the file")
            } finally {
                saving = false
            }
        }
    }

    fun reloadFromHost() {
        saving = true
        scope.launch {
            try {
                when (val content = host.client.readFile(projectPath, filePath)) {
                    is FileContent.Text -> {
                        baseText = content.text
                        fileVersion = content.version
                        restoredNeedsResolution = false
                        history.clear()
                        editorValue = TextFieldValue(content.text, TextRange(0))
                        draftGuard.debounceJob?.cancel()
                        draftGuard.debounceJob = null
                        draftGuard.lastSaved = null
                        withContext(NonCancellable + Dispatchers.IO) {
                            draftStore.delete(activeDraftId)
                        }
                        app.showToast(KettuStrings.t("Reloaded from computer"))
                    }
                    else -> {
                        saveError = KettuStrings.t("This file is no longer editable text.")
                    }
                }
            } catch (e: Throwable) {
                saveError = e.message ?: KettuStrings.t("Couldn't reload the file")
            } finally {
                saving = false
            }
        }
    }

    fun requestCancel() {
        if (dirty) {
            showDiscardConfirm = true
        } else {
            deleteDraftAndClose()
            keyboard?.hide()
            onDismiss()
        }
    }

    BackHandler(enabled = true) { requestCancel() }

    val lines = remember(editorValue.text) { editorValue.text.split('\n') }
    val activeLineNumber = remember(editorValue.text, editorValue.selection.start) {
        val caret = editorValue.selection.start.coerceIn(0, editorValue.text.length)
        var line = 1
        for (i in 0 until caret) {
            if (editorValue.text[i] == '\n') line++
        }
        line
    }
    val gutterDigits = remember(lines.size) { lines.size.coerceAtLeast(1).toString().length.coerceAtLeast(2) }
    val vScroll = rememberScrollState()
    val hScroll = rememberScrollState()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        // Editor top navigation bar: Cancel | File name & Unsaved subtitle | Save
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.card)
                .topSafeInsetPadding()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Cancel"),
                style = KettuType.button,
                color = colors.ink2,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(enabled = !saving) { requestCancel() }
                    .padding(horizontal = 8.dp, vertical = 6.dp),
            )
            Column(
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = FilePath.name(filePath),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val subtitle = when {
                    overLimit -> KettuStrings.t("File is over the save size limit")
                    dirty -> KettuStrings.t("Unsaved changes")
                    else -> FilePath.folder(filePath).ifEmpty { projectPath.substringAfterLast('/') }
                }
                val subtitleColor = when {
                    overLimit -> colors.dangerStrong
                    dirty -> colors.warning
                    else -> colors.ink3
                }
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = subtitleColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (dirty && !overLimit && !saving) colors.control else colors.subtle)
                    .clickable(enabled = dirty && !overLimit && !saving) { performSave(forceOverwrite = false) }
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (saving) {
                    DotMatrix(size = 14.dp, color = colors.control, animated = true)
                } else {
                    Text(
                        text = KettuStrings.t("Save"),
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = if (dirty && !overLimit) Color.White else colors.ink3,
                    )
                }
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)

        // Floating Find & Replace card
        AnimatedVisibility(visible = showFindBar) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp)
                    .kettuGlass(shape = RoundedCornerShape(16.dp), style = KettuGlassStyle.Tray)
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle)
                            .clickable { showReplaceRow = !showReplaceRow },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = if (showReplaceRow) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                            size = 15.dp,
                            tint = colors.ink2,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(9.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                    ) {
                        if (findQuery.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Find"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = findQuery,
                            onValueChange = {
                                findQuery = it
                                activeMatchIdx = 0
                            },
                            singleLine = true,
                            textStyle = KettuType.code.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(onSearch = { jumpToMatch(activeMatchIdx) }),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    val countText = when {
                        findQuery.isEmpty() -> ""
                        regexError != null -> KettuStrings.t("Invalid")
                        matches.isEmpty() -> "0"
                        else -> "${activeMatchIdx + 1}/${matches.size}"
                    }
                    if (countText.isNotEmpty()) {
                        Text(
                            text = countText,
                            style = KettuType.tag,
                            color = if (regexError != null) colors.dangerStrong else colors.ink3,
                        )
                    }
                    EditorFindIconButton(
                        icon = KettuIcon.ChevronUp,
                        enabled = matches.isNotEmpty(),
                        onClick = { jumpToMatch(activeMatchIdx - 1) },
                    )
                    EditorFindIconButton(
                        icon = KettuIcon.ChevronDown,
                        enabled = matches.isNotEmpty(),
                        onClick = { jumpToMatch(activeMatchIdx + 1) },
                    )
                    EditorFindIconButton(
                        icon = KettuIcon.Close,
                        enabled = true,
                        onClick = { showFindBar = false },
                    )
                }

                // Match case / Whole word / Regex chips
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    EditorOptionChip(
                        label = "Aa",
                        active = findOptions.matchCase,
                        onClick = { findOptions = findOptions.copy(matchCase = !findOptions.matchCase) },
                    )
                    EditorOptionChip(
                        label = "ab",
                        active = findOptions.wholeWord,
                        onClick = { findOptions = findOptions.copy(wholeWord = !findOptions.wholeWord) },
                    )
                    EditorOptionChip(
                        label = ".*",
                        active = findOptions.regex,
                        onClick = { findOptions = findOptions.copy(regex = !findOptions.regex) },
                    )
                    if (regexError != null) {
                        Text(
                            text = regexError,
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                if (showReplaceRow) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(9.dp))
                                .background(colors.subtle)
                                .padding(horizontal = 10.dp, vertical = 7.dp),
                        ) {
                            if (replaceText.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("Replace"),
                                    style = KettuType.facts,
                                    color = colors.faint,
                                )
                            }
                            BasicTextField(
                                value = replaceText,
                                onValueChange = { replaceText = it },
                                singleLine = true,
                                textStyle = KettuType.code.copy(color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        EditorTextChip(
                            label = KettuStrings.t("Replace"),
                            enabled = matches.isNotEmpty(),
                            onClick = {
                                val target = matches.getOrNull(activeMatchIdx) ?: return@EditorTextChip
                                val updated = EditorFindEngine.replaceOne(editorValue.text, target, replaceText)
                                val nextCaret = (target.start + replaceText.length).coerceIn(0, updated.length)
                                updateText(TextFieldValue(updated, TextRange(nextCaret)))
                            },
                        )
                        EditorTextChip(
                            label = KettuStrings.t("All"),
                            enabled = matches.isNotEmpty(),
                            onClick = {
                                val res = EditorFindEngine.replaceAll(
                                    editorValue.text,
                                    findQuery,
                                    replaceText,
                                    findOptions,
                                ).getOrNull() ?: return@EditorTextChip
                                if (res.second > 0) {
                                    updateText(TextFieldValue(res.first, TextRange(0)))
                                    app.showToast(KettuStrings.tf("Replaced %lld", res.second))
                                }
                            },
                        )
                    }
                }
            }
        }

        // Main monospace editing canvas with synchronized line-number + Git diff gutter
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(colors.codeBlock)
                .verticalScroll(vScroll),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 10.dp),
                verticalAlignment = Alignment.Top,
            ) {
                // Line numbers + Git diff gutter column (fixed width so inner fillMaxWidth never starves editor)
                Column(
                    modifier = Modifier
                        .width((gutterDigits * 9 + 30).dp)
                        .padding(start = 6.dp, end = 8.dp),
                ) {
                    lines.indices.forEach { idx ->
                        val lineNo = idx + 1
                        val isActive = lineNo == activeLineNumber
                        val isChanged = lineNo in codeChanges.changed
                        val hasRemovedAbove = lineNo in codeChanges.removedBefore
                        Box(
                            modifier = Modifier
                                .height(20.dp)
                                .fillMaxWidth()
                                .background(if (isActive) colors.controlTint else Color.Transparent),
                            contentAlignment = Alignment.CenterEnd,
                        ) {
                            if (isChanged) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.CenterStart)
                                        .width(3.dp)
                                        .height(18.dp)
                                        .clip(RoundedCornerShape(1.5.dp))
                                        .background(colors.added),
                                )
                            } else if (hasRemovedAbove) {
                                androidx.compose.foundation.Canvas(
                                    modifier = Modifier
                                        .align(Alignment.TopStart)
                                        .size(7.dp),
                                ) {
                                    val triangle = Path().apply {
                                        moveTo(0f, 0f)
                                        lineTo(size.width, size.height / 2f)
                                        lineTo(0f, size.height)
                                        close()
                                    }
                                    drawPath(triangle, color = colors.removed)
                                }
                            }
                            Text(
                                text = lineNo.toString(),
                                fontFamily = KettuMonoFont,
                                fontSize = 11.5.sp,
                                lineHeight = 20.sp,
                                color = if (isActive) colors.control else colors.faint,
                                textAlign = TextAlign.End,
                                modifier = Modifier.padding(start = 8.dp),
                            )
                        }
                    }
                }

                Box(
                    modifier = Modifier
                        .width(0.5.dp)
                        .height((lines.size.coerceAtLeast(1) * 20).dp)
                        .background(colors.lineSubtle),
                )

                // Monospace BasicTextField with horizontal scroll
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .horizontalScroll(hScroll)
                        .padding(horizontal = 10.dp),
                ) {
                    BasicTextField(
                        value = editorValue,
                        onValueChange = { next -> updateText(next) },
                        textStyle = KettuType.code.copy(
                            fontSize = 13.sp,
                            lineHeight = 20.sp,
                            color = colors.ink,
                        ),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier
                            .widthIn(min = 320.dp),
                    )
                }
            }
        }

        // Keyboard accessory bar: Undo, Redo, Indent, Outdent, Find & Replace, Dismiss keyboard
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.card)
                .padding(horizontal = 10.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            EditorAccessoryButton(
                icon = KettuIcon.Undo,
                enabled = history.canUndo,
                contentDescription = KettuStrings.t("Undo"),
                onClick = { performUndo() },
            )
            EditorAccessoryButton(
                icon = KettuIcon.Redo,
                enabled = history.canRedo,
                contentDescription = KettuStrings.t("Redo"),
                onClick = { performRedo() },
            )
            EditorAccessoryLabelButton(
                label = "⇥",
                contentDescription = KettuStrings.t("Indent"),
                onClick = { adjustIndent(outdent = false) },
            )
            EditorAccessoryLabelButton(
                label = "⇤",
                contentDescription = KettuStrings.t("Outdent"),
                onClick = { adjustIndent(outdent = true) },
            )
            EditorAccessoryButton(
                icon = KettuIcon.Search,
                active = showFindBar,
                enabled = true,
                contentDescription = KettuStrings.t("Find and replace"),
                onClick = { showFindBar = !showFindBar },
            )
            Spacer(Modifier.weight(1f))
            Text(
                text = KettuStrings.tf("Ln %lld", activeLineNumber),
                style = KettuType.tag,
                color = colors.ink3,
                modifier = Modifier.padding(end = 6.dp),
            )
            EditorAccessoryButton(
                icon = KettuIcon.Keyboard,
                enabled = true,
                contentDescription = KettuStrings.t("Hide keyboard"),
                onClick = { keyboard?.hide() },
            )
        }
    }

    // Unsaved changes discard alert
    if (showDiscardConfirm) {
        AlertDialog(
            onDismissRequest = { showDiscardConfirm = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Discard unsaved changes?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("Your edits to %@ haven’t been saved yet.", FilePath.name(filePath)),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDiscardConfirm = false
                        deleteDraftAndClose()
                        keyboard?.hide()
                        onDismiss()
                    },
                ) {
                    Text(KettuStrings.t("Discard"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDiscardConfirm = false }) {
                    Text(KettuStrings.t("Keep editing"), color = colors.control)
                }
            },
        )
    }

    // Save conflict resolution alert (`files.write` returned `conflict`)
    if (showConflictDialog) {
        AlertDialog(
            onDismissRequest = { showConflictDialog = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("The file changed on the computer"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.t("Someone or an agent edited this file since you opened it. Reload to see their changes, or keep yours and overwrite."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    TextButton(
                        onClick = {
                            showConflictDialog = false
                            reloadFromHost()
                        },
                    ) {
                        Text(KettuStrings.t("Reload"), color = colors.control)
                    }
                    TextButton(
                        onClick = {
                            showConflictDialog = false
                            performSave(forceOverwrite = true)
                        },
                    ) {
                        Text(KettuStrings.t("Keep mine"), color = colors.dangerStrong)
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { showConflictDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    if (saveError != null) {
        AlertDialog(
            onDismissRequest = { saveError = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Couldn't save the file"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(saveError.orEmpty(), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { saveError = null }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
        )
    }
}

@Composable
private fun EditorAccessoryButton(
    icon: KettuIcon,
    enabled: Boolean,
    active: Boolean = false,
    contentDescription: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(if (active) colors.primaryBg else colors.subtle)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 17.dp,
            tint = when {
                !enabled -> colors.disabled
                active -> colors.primaryInk
                else -> colors.ink
            },
            contentDescription = contentDescription,
        )
    }
}

@Composable
private fun EditorAccessoryLabelButton(
    label: String,
    contentDescription: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(colors.subtle)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontFamily = KettuMonoFont,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            color = colors.ink,
        )
    }
}

@Composable
private fun EditorFindIconButton(
    icon: KettuIcon,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(28.dp)
            .clip(CircleShape)
            .background(colors.subtle)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 15.dp,
            tint = if (enabled) colors.ink else colors.disabled,
        )
    }
}

@Composable
private fun EditorOptionChip(
    label: String,
    active: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(7.dp))
            .background(if (active) colors.primaryBg else colors.subtle)
            .border(
                width = 0.5.dp,
                color = if (active) colors.control.copy(alpha = 0.45f) else colors.line,
                shape = RoundedCornerShape(7.dp),
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.dp),
    ) {
        Text(
            text = label,
            fontFamily = KettuMonoFont,
            fontSize = 11.5.sp,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
            color = if (active) colors.primaryInk else colors.ink2,
        )
    }
}

@Composable
private fun EditorTextChip(
    label: String,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (enabled) colors.primaryBg else colors.subtle)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = if (enabled) colors.primaryInk else colors.disabled,
        )
    }
}
