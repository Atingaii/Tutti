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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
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

/**
 * Full-screen monospace text editor for project files (D3 / `g6-workbench`).
 *
 * Features synchronized line numbers, active-line tint, Git diff gutter indicators,
 * undo/redo/indent/outdent keyboard accessory bar, floating Find & Replace bar,
 * unsaved-changes discard confirmation, and SHA-256 save conflict resolution (`Reload` / `Keep mine`).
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
    onSaved: (text: String, version: String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val keyboard = LocalSoftwareKeyboardController.current

    var baseText by remember(filePath) { mutableStateOf(initialText) }
    var fileVersion by remember(filePath) { mutableStateOf(initialVersion) }
    var editorValue by remember(filePath) {
        mutableStateOf(TextFieldValue(text = initialText, selection = TextRange(0)))
    }

    val undoStack = remember(filePath) { mutableStateListOf<TextFieldValue>() }
    val redoStack = remember(filePath) { mutableStateListOf<TextFieldValue>() }
    var lastUndoPushMs by remember(filePath) { mutableLongStateOf(0L) }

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

    val dirty = editorValue.text != baseText
    val byteLimit = remember(filePath) { FileWriteLimits.limitForPath(filePath) }
    val currentBytes = remember(editorValue.text) { utf8ByteLength(editorValue.text) }
    val overLimit = currentBytes > byteLimit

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

    fun trimHistoryStack(stack: MutableList<TextFieldValue>) {
        while (stack.size > MAX_EDITOR_UNDO_ENTRIES) {
            stack.removeAt(0)
        }
        var totalChars = stack.sumOf { it.text.length }
        while (stack.size > MIN_EDITOR_UNDO_ENTRIES && totalChars > MAX_EDITOR_HISTORY_CHARS) {
            val dropped = stack.removeAt(0)
            totalChars -= dropped.text.length
        }
    }

    fun pushUndoSnapshot(prev: TextFieldValue, next: TextFieldValue) {
        val now = System.currentTimeMillis()
        val delta = kotlin.math.abs(next.text.length - prev.text.length)
        val shouldCoalesce = undoStack.isNotEmpty() &&
            delta == 1 &&
            (now - lastUndoPushMs) < UNDO_COALESCE_WINDOW_MS &&
            !prev.text.endsWith("\n") &&
            !next.text.endsWith("\n")
        if (!shouldCoalesce && undoStack.lastOrNull()?.text != prev.text) {
            undoStack.add(prev)
            trimHistoryStack(undoStack)
            lastUndoPushMs = now
        }
        redoStack.clear()
    }

    fun updateText(next: TextFieldValue, recordUndo: Boolean = true) {
        if (recordUndo && next.text != editorValue.text) {
            pushUndoSnapshot(editorValue, next)
        }
        editorValue = next
    }

    fun performUndo() {
        val prev = undoStack.removeLastOrNull() ?: return
        redoStack.add(editorValue)
        trimHistoryStack(redoStack)
        lastUndoPushMs = 0L
        editorValue = prev
    }

    fun performRedo() {
        val next = redoStack.removeLastOrNull() ?: return
        undoStack.add(editorValue)
        trimHistoryStack(undoStack)
        lastUndoPushMs = 0L
        editorValue = next
    }

    fun adjustIndent(outdent: Boolean) {
        val text = editorValue.text
        val selStart = editorValue.selection.min.coerceIn(0, text.length)
        val selEnd = editorValue.selection.max.coerceIn(selStart, text.length)
        val lineStart = text.lastIndexOf('\n', (selStart - 1).coerceAtLeast(0)).let { if (it < 0) 0 else it + 1 }
        val lineEnd = text.indexOf('\n', selEnd).let { if (it < 0) text.length else it }
        val block = text.substring(lineStart, lineEnd)
        val lines = block.split('\n')
        var deltaStart = 0
        var deltaTotal = 0
        val transformed = lines.mapIndexed { idx, line ->
            if (!outdent) {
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
        }.joinToString("\n")
        val updated = text.substring(0, lineStart) + transformed + text.substring(lineEnd)
        val nextStart = (selStart + deltaStart).coerceIn(lineStart, updated.length)
        val nextEnd = (selEnd + deltaTotal).coerceIn(nextStart, updated.length)
        updateText(TextFieldValue(updated, TextRange(nextStart, nextEnd)))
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
        saving = true
        saveError = null
        scope.launch {
            try {
                val written = host.client.writeFile(
                    projectPath = projectPath,
                    path = filePath,
                    text = editorValue.text,
                    version = if (forceOverwrite) null else fileVersion,
                )
                baseText = editorValue.text
                fileVersion = written.version
                app.showToast(KettuStrings.t("Saved"))
                onSaved(editorValue.text, written.version)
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
                        undoStack.clear()
                        redoStack.clear()
                        editorValue = TextFieldValue(content.text, TextRange(0))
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
            keyboard?.hide()
            onDismiss()
        }
    }

    BackHandler(enabled = true) { requestCancel() }

    val lineCount = remember(editorValue.text) { countTextLines(editorValue.text) }
    val lineNumbersText = remember(lineCount) { buildLineNumbersText(lineCount) }
    val activeLineNumber = remember(editorValue.text, editorValue.selection.start) {
        val caret = editorValue.selection.start.coerceIn(0, editorValue.text.length)
        var line = 1
        for (i in 0 until caret) {
            if (editorValue.text[i] == '\n') line++
        }
        line
    }
    val gutterDigits = remember(lineCount) { lineCount.coerceAtLeast(1).toString().length.coerceAtLeast(2) }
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
                // Line numbers + Git diff gutter drawn in a single lightweight pass instead of O(N) composables.
                Box(
                    modifier = Modifier
                        .width((gutterDigits * 9 + 30).dp)
                        .padding(start = 6.dp, end = 8.dp)
                        .drawBehind {
                            val rowH = 20.sp.toPx()
                            val activeTop = (activeLineNumber - 1).coerceAtLeast(0) * rowH
                            drawRect(
                                color = colors.controlTint,
                                topLeft = Offset(0f, activeTop),
                                size = Size(size.width, rowH),
                            )
                            val barW = 3.dp.toPx()
                            val barH = (rowH - 2.dp.toPx()).coerceAtLeast(2f)
                            val barRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx())
                            for (changedLine in codeChanges.changed) {
                                if (changedLine in 1..lineCount) {
                                    val top = (changedLine - 1) * rowH + (rowH - barH) / 2f
                                    drawRoundRect(
                                        color = colors.added,
                                        topLeft = Offset(0f, top),
                                        size = Size(barW, barH),
                                        cornerRadius = barRadius,
                                    )
                                }
                            }
                            val tri = 7.dp.toPx()
                            val triPath = Path()
                            for (removedLine in codeChanges.removedBefore) {
                                if (removedLine in 1..lineCount && removedLine !in codeChanges.changed) {
                                    val top = (removedLine - 1) * rowH
                                    triPath.reset()
                                    triPath.moveTo(0f, top)
                                    triPath.lineTo(tri, top + tri / 2f)
                                    triPath.lineTo(0f, top + tri)
                                    triPath.close()
                                    drawPath(triPath, color = colors.removed)
                                }
                            }
                        },
                    contentAlignment = Alignment.TopEnd,
                ) {
                    Text(
                        text = lineNumbersText,
                        fontFamily = KettuMonoFont,
                        fontSize = 11.5.sp,
                        lineHeight = 20.sp,
                        color = colors.faint,
                        textAlign = TextAlign.End,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 8.dp),
                    )
                }

                val dividerHeightDp = with(LocalDensity.current) {
                    (20.sp.toPx() * lineCount.coerceAtLeast(1)).toDp()
                }
                Box(
                    modifier = Modifier
                        .width(0.5.dp)
                        .height(dividerHeightDp)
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
                enabled = undoStack.isNotEmpty(),
                contentDescription = KettuStrings.t("Undo"),
                onClick = { performUndo() },
            )
            EditorAccessoryButton(
                icon = KettuIcon.Redo,
                enabled = redoStack.isNotEmpty(),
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

private const val MAX_EDITOR_UNDO_ENTRIES = 60
private const val MIN_EDITOR_UNDO_ENTRIES = 4
private const val MAX_EDITOR_HISTORY_CHARS = 1_500_000
private const val UNDO_COALESCE_WINDOW_MS = 600L

/** Computes UTF-8 byte length of [text] in O(n) without allocating a byte array. */
private fun utf8ByteLength(text: CharSequence): Int {
    var bytes = 0
    var i = 0
    val len = text.length
    while (i < len) {
        val c = text[i].code
        when {
            c <= 0x7F -> bytes += 1
            c <= 0x7FF -> bytes += 2
            c in 0xD800..0xDBFF && i + 1 < len && text[i + 1].code in 0xDC00..0xDFFF -> {
                bytes += 4
                i++
            }
            else -> bytes += 3
        }
        i++
    }
    return bytes
}

/** Counts lines in [text] without allocating a split list. */
private fun countTextLines(text: CharSequence): Int {
    var count = 1
    for (i in 0 until text.length) {
        if (text[i] == '\n') count++
    }
    return count
}

/** Builds a newline-delimited 1..[lineCount] gutter label string in one allocation. */
private fun buildLineNumbersText(lineCount: Int): String {
    val safe = lineCount.coerceAtLeast(1)
    val sb = StringBuilder(safe * 5)
    for (n in 1..safe) {
        if (n > 1) sb.append('\n')
        sb.append(n)
    }
    return sb.toString()
}
