package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.WorktreeQuestion
import cn.sparkon.tutti.app.isSettled
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuProtectedSurface
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.client.gitChanges
import sh.kettu.kit.model.ChangedFile
import sh.kettu.kit.model.WorktreeInspection
import sh.kettu.kit.model.WorktreeRemoval
import sh.kettu.kit.model.WorktreeRemoved
import sh.kettu.kit.model.WorktreeSavedCommits

/** How many files or commits the question lists before it only counts the rest. */
private const val LISTED = 8

/** Shows the open question about removing a worktree above every page. */
@Composable
fun WorktreeRemovalSheetHost(app: AppModel) {
    val question = app.worktreeQuestions.open.collectAsState().value ?: return
    key(question.id) {
        KettuProtectedSurface {
            WorktreeRemovalSheet(app = app, question = question)
        }
    }
}

/**
 * The question about removing a worktree: what that would lose, read on its computer first, and
 * the one way to remove it the desktop would offer, with Keep. When the worktree changed since, it
 * shows the new state and asks again. Commits left without a branch are named afterwards, with how
 * to get them back.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorktreeRemovalSheet(app: AppModel, question: WorktreeQuestion) {
    val colors = Palette.colors
    val removal = question.removal
    val state by removal.state.collectAsState()
    val inspected = state.inspected
    val removed = state.removed
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val listHeight = (LocalConfiguration.current.screenHeightDp * 0.5f).dp
    var files by remember { mutableStateOf<List<ChangedFile>?>(null) }
    var stopOthers by remember { mutableStateOf(false) }

    fun close() = app.worktreeQuestions.close(question)

    LaunchedEffect(question.id) {
        if (removal.state.value.inspected == null && removal.state.value.removed == null) removal.read()
    }
    LaunchedEffect(inspected) {
        stopOthers = false
        files = null
        if (inspected != null) files = changedFiles(question, inspected)
    }
    // Goes away when the delivery was settled elsewhere, or its session went back to work. Why the
    // computer refused stays to be read.
    question.delivery?.let { work ->
        val host by work.host.state.collectAsState()
        val delivery = host.botRequests.firstOrNull { it.id == work.requestId }?.delivery
        val settled = delivery?.isSettled == true
        val passed = delivery?.isPassed == true
        LaunchedEffect(settled, passed) {
            val now = removal.state.value
            val over = settled || (passed && now.failure == null)
            if (over && !now.removing && now.removed == null) close()
        }
    }

    ModalBottomSheet(
        onDismissRequest = { close() },
        sheetState = sheetState,
        containerColor = colors.raised,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                text = removed?.text ?: question.title,
                style = KettuType.navTitle,
                color = colors.ink,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
            if (removed == null) WorktreePlace(question)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = listHeight)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (removed != null) {
                    Outcome(removed)
                } else {
                    Facts(
                        question = question,
                        state = state,
                        files = files,
                        stopOthers = stopOthers,
                        onStopOthers = { stopOthers = it },
                    )
                }
            }
            // Nothing goes while the drive is away.
            val note = if (inspected?.isUnreachable == true) {
                KettuStrings.t("The worktree is kept.").takeIf { question.dropsBranch }
            } else {
                question.note
            }
            if (removed == null && note != null) {
                Text(text = note, style = KettuType.facts, color = colors.ink3)
            }
            Answers(
                app = app,
                question = question,
                state = state,
                ready = inspected != null && (inspected.others.isEmpty() || stopOthers),
                onClose = { close() },
            )
        }
    }
}

/** The folder and its branch. */
@Composable
private fun WorktreePlace(question: WorktreeQuestion) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        listOf(KettuIcon.Folder to question.path, KettuIcon.Branch to question.branch).forEach { (icon, text) ->
            if (text.isNullOrBlank()) return@forEach
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                KettuIconView(icon = icon, size = 14.dp, tint = colors.ink3)
                Text(
                    text = text,
                    style = KettuType.code.copy(fontSize = 12.sp),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// What it holds
// ---------------------------------------------------------------------------

@Composable
private fun Facts(
    question: WorktreeQuestion,
    state: WorktreeRemoval.State,
    files: List<ChangedFile>?,
    stopOthers: Boolean,
    onStopOthers: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    val inspected = state.inspected
    val unread = state.unread
    if (unread != null) {
        Fact(KettuIcon.Alert, colors.dangerStrong, KettuStrings.tf("Couldn't check the worktree: %@", unread.message.orEmpty()))
        return
    }
    if (inspected == null) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            DotMatrix(size = 12.dp, color = colors.fox, animated = true)
            Text(KettuStrings.t("Checking the worktree…"), style = KettuType.body, color = colors.ink3)
        }
        return
    }
    // A delivery's computer says itself why it refused: the session may be back at work.
    val refusal = state.failure?.message?.takeIf { it.isNotBlank() && (question.delivery != null || !state.changed) }
    if (state.changed && refusal == null) {
        Fact(KettuIcon.Alert, colors.att, KettuStrings.t("The worktree changed since you looked."))
    }
    if (inspected.others.isNotEmpty()) Others(inspected.others.size, stopOthers, onStopOthers, question.removable)
    when {
        // Nothing is removed while the drive is away, so nothing is lost either.
        inspected.isUnreachable ->
            Fact(KettuIcon.Alert, colors.att, KettuStrings.t("Could not be checked. Its drive may not be connected."))
        inspected.isAtStake -> AtStake(question, inspected, files)
        question.dropsBranch ->
            Fact(KettuIcon.CheckCircle, colors.ok, KettuStrings.t("Holds nothing that is saved nowhere else"))
        inspected.choice == WorktreeInspection.Choice.BRANCH ->
            Fact(KettuIcon.CheckCircle, colors.ok, KettuStrings.tf("Its changes are already in %@.", question.base.orEmpty()))
        inspected.branchExists -> Fact(
            KettuIcon.Branch,
            colors.ink3,
            KettuStrings.tf("Its changes aren't in %@ yet, so the branch is kept.", question.base.orEmpty()),
        )
    }
    if (state.failure != null && (refusal != null || !state.changed)) {
        Fact(KettuIcon.Alert, colors.dangerStrong, refusal ?: KettuStrings.t("Failed to remove worktree"))
    }
}

@Composable
private fun Others(count: Int, stop: Boolean, onStop: (Boolean) -> Unit, removable: Boolean) {
    val colors = Palette.colors
    Fact(
        KettuIcon.Users,
        colors.ink3,
        if (count == 1) {
            KettuStrings.t("Another session still works in it.")
        } else {
            KettuStrings.tf("%lld other sessions still work in it.", count)
        },
    )
    if (!removable) return
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .kettuSwitchRow(checked = stop, onCheckedChange = onStop)
            .padding(start = 28.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = KettuStrings.t(
                if (count == 1) "Stop it and remove the worktree anyway" else "Stop them and remove the worktree anyway",
            ),
            style = KettuType.facts,
            color = colors.ink,
            modifier = Modifier.weight(1f),
        )
        KettuSwitch(checked = stop, onCheckedChange = onStop, decorative = true)
    }
}

@Composable
private fun AtStake(question: WorktreeQuestion, inspected: WorktreeInspection, files: List<ChangedFile>?) {
    val colors = Palette.colors
    val commits = remember(inspected) { inspected.commitsAfterRemoval(droppingBranch = question.dropsBranch) }
    if (inspected.uncommitted > 0) {
        val lost = KettuStrings.tf("%lld uncommitted files", inspected.uncommitted)
        Fact(KettuIcon.Alert, colors.dangerStrong, strong("%@ will be lost.", lost))
        if (!files.isNullOrEmpty()) {
            Column(modifier = Modifier.padding(start = 28.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                files.take(LISTED).forEach { file ->
                    Text(
                        text = file.path,
                        style = KettuType.code.copy(fontSize = 12.sp),
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.StartEllipsis,
                    )
                }
                More(files.size - LISTED)
            }
        }
    }
    if (commits.lost > 0) {
        Fact(KettuIcon.Alert, colors.dangerStrong, strong("%@ will be on no branch any more:", counted(commits.lost)))
        Column(modifier = Modifier.padding(start = 28.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val newest = commits.lostNewest.take(LISTED)
            newest.forEach { commit ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = commit.oid.take(7),
                        style = KettuType.code.copy(fontSize = 12.sp),
                        color = colors.ink3,
                        modifier = Modifier.alignByBaseline(),
                    )
                    Text(
                        text = commit.subject,
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.alignByBaseline(),
                    )
                }
            }
            More(commits.lost - newest.size)
            Text(
                text = KettuStrings.tf(
                    "They stay in the repository under %@ for %lld days, so you can get them back.",
                    WorktreeSavedCommits.REFS,
                    WorktreeSavedCommits.DAYS,
                ),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
    }
    if (commits.onBranch > 0) {
        Fact(
            KettuIcon.Upload,
            colors.control,
            strong(
                if (commits.onBranch == 1) {
                    "%@ isn't pushed. It stays on the branch, which is kept."
                } else {
                    "%@ aren't pushed. They stay on the branch, which is kept."
                },
                counted(commits.onBranch),
            ),
        )
    }
    commits.elsewhere.forEach { kept ->
        Fact(
            KettuIcon.Upload,
            colors.control,
            strong(
                if (kept.count == 1) {
                    "%@ isn't pushed. It stays on the branch %@."
                } else {
                    "%@ aren't pushed. They stay on the branch %@."
                },
                counted(kept.count),
                kept.branch,
            ),
        )
    }
    if (commits.unknown) {
        Fact(
            KettuIcon.Alert,
            colors.dangerStrong,
            KettuStrings.t("Part of it could not be read, so there may be more in it than this."),
        )
    }
}

private fun counted(commits: Int): String =
    KettuStrings.tf("%lld commits", commits)

/** [template] filled in, with [subject] set in bold. */
@Composable
private fun strong(template: String, subject: String, vararg rest: Any?): AnnotatedString {
    val text = KettuStrings.tf(template, subject, *rest)
    val at = text.indexOf(subject)
    return buildAnnotatedString {
        append(text)
        if (at >= 0) addStyle(SpanStyle(fontWeight = FontWeight.SemiBold, color = Palette.colors.ink), at, at + subject.length)
    }
}

@Composable
private fun More(count: Int) {
    if (count > 0) Text(KettuStrings.tf("and %lld more", count), style = KettuType.tag, color = Palette.colors.ink3)
}

@Composable
private fun Fact(icon: KettuIcon, tint: Color, text: String) = Fact(icon, tint, AnnotatedString(text))

@Composable
private fun Fact(icon: KettuIcon, tint: Color, text: AnnotatedString) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        KettuIconView(icon = icon, size = 18.dp, tint = tint, modifier = Modifier.padding(top = 1.dp))
        Text(text = text, style = KettuType.body, color = Palette.colors.ink2, modifier = Modifier.weight(1f))
    }
}

private suspend fun changedFiles(question: WorktreeQuestion, inspected: WorktreeInspection): List<ChangedFile>? {
    if (inspected.uncommitted == 0 || !inspected.exists) return null
    val client = question.host.client
    val repositories = inspected.repositories
    if (!repositories.isNullOrEmpty()) {
        return repositories.filter { it.uncommitted > 0 }
            .flatMap { runCatching { client.gitChanges(it.path) }.getOrDefault(emptyList()) }
    }
    val path = question.path ?: return null
    return runCatching { client.gitChanges(path) }.getOrNull()
}

// ---------------------------------------------------------------------------
// What it left, and the answer
// ---------------------------------------------------------------------------

@Composable
private fun Outcome(removed: WorktreeRemoved) {
    val colors = Palette.colors
    removed.kept.forEach { Fact(KettuIcon.Folder, colors.ink3, it) }
    if (removed.saved.isEmpty()) return
    Fact(
        KettuIcon.Clock,
        colors.ink3,
        strong("%@ can be restored for %lld days", counted(removed.saved.sumOf { it.count }), WorktreeSavedCommits.DAYS),
    )
    removed.saved.forEach { saved ->
        val (copied, copy) = rememberCopy(saved.ref)
        val label = KettuStrings.tf("Copy %@", saved.ref)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.dp))
                .background(colors.subtle)
                .clickable(onClick = copy)
                .semantics { contentDescription = label }
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = saved.ref,
                style = KettuType.code.copy(fontSize = 12.5.sp),
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuIconView(
                icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                size = 16.dp,
                tint = if (copied) colors.ok else colors.ink3,
            )
        }
    }
}

/** Whether [text] was just copied, and what copies it. */
@Composable
private fun rememberCopy(text: String): Pair<Boolean, () -> Unit> {
    val clipboard = LocalClipboardManager.current
    var copies by remember(text) { mutableStateOf(0) }
    var copied by remember(text) { mutableStateOf(false) }
    LaunchedEffect(copies) {
        if (copies > 0) {
            delay(1800)
            copied = false
        }
    }
    return copied to {
        clipboard.setText(AnnotatedString(text))
        copied = true
        copies++
    }
}

@Composable
private fun Answers(
    app: AppModel,
    question: WorktreeQuestion,
    state: WorktreeRemoval.State,
    ready: Boolean,
    onClose: () -> Unit,
) {
    val removal = question.removal
    val inspected = state.inspected
    val removed = state.removed
    val fill = Modifier.fillMaxWidth()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (removed != null) {
            if (removed.saved.isNotEmpty()) {
                val (copied, copy) = rememberCopy(ProjectRpcActions.restoreCommand(removed.saved))
                KettuButton(
                    text = KettuStrings.t(if (copied) "Copied" else "Copy restore command"),
                    onClick = copy,
                    style = KettuButtonStyle.Subtle,
                    modifier = fill,
                )
            }
            KettuButton(text = KettuStrings.t("Done"), onClick = onClose, modifier = fill)
            return@Column
        }
        if (state.unread != null || inspected?.isUnreachable == true) {
            KettuButton(
                text = KettuStrings.t("Check again"),
                onClick = { app.launchPersistentAction { removal.read() } },
                enabled = !state.removing,
                modifier = fill,
            )
        }
        // A discard ends the work also while its worktree has to stay.
        if (question.removable && inspected != null && (!inspected.isUnreachable || question.dropsBranch)) {
            KettuButton(
                text = question.confirm ?: KettuStrings.t(
                    when (inspected.choice) {
                        WorktreeInspection.Choice.BRANCH -> "Delete worktree and branch"
                        WorktreeInspection.Choice.WORKTREE -> "Delete worktree only"
                        WorktreeInspection.Choice.AT_STAKE -> "Delete worktree"
                    },
                ),
                onClick = {
                    // Goes on when the sheet closes, so the page always hears what it did.
                    app.launchPersistentAction {
                        removal.answer(inspected)
                        val done = removal.state.value.removed ?: return@launchPersistentAction
                        // What it left to say stays in the sheet; the rest the page says.
                        val more = done.kept.isNotEmpty() || done.saved.isNotEmpty()
                        if (!more) app.worktreeQuestions.close(question)
                        question.done(done.text.takeIf { !more })
                    }
                },
                style = KettuButtonStyle.Danger,
                enabled = ready && !state.removing,
                loading = state.removing,
                modifier = fill,
            )
        }
        KettuButton(
            text = KettuStrings.t(if (question.removable) "Keep" else "Done"),
            onClick = onClose,
            style = KettuButtonStyle.Subtle,
            enabled = !state.removing,
            modifier = fill,
        )
    }
}
