package cn.sparkon.tutti.share
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppLockGate
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuApplication
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuTheme
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.SystemBarsFollowTheme
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.settings.createSecureScreenObserver
import sh.kettu.kit.model.AgentStatus
import java.net.URI

/**
 * System share target (Android counterpart of the iOS KettuShare extension).
 * Receives text, links, images, and files from other apps, lets the user pick a recent session
 * or start a new one (aligned with New Session v21), adds the shared content to the draft,
 * and hands off to [MainActivity].
 */
class ShareActivity : AppCompatActivity() {
    private val copies: SharedCopiesModel by viewModels()
    private val secureScreen by lazy { createSecureScreenObserver(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        secureScreen.sync()
        val app = (application as KettuApplication).appModel
        val sharedSubject = intent?.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
        val sharedText = intent?.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
        val sharedUris = extractSharedUris(intent)
        copies.start(sharedUris)

        setContent {
            val ui by app.state.collectAsState()
            val shared by copies.copies.collectAsState()
            KettuTheme(
                appearance = ui.appearance,
                textSizeStep = ui.textSizeStep,
                languageVersion = ui.languageVersion,
                appIcon = ui.appIcon,
                themeStore = app.themeStore,
            ) {
                SystemBarsFollowTheme(this@ShareActivity)
                AppLockGate(lock = app.lock, activity = this@ShareActivity) {
                    ShareSheetScreen(
                        app = app,
                        sharedSubject = sharedSubject,
                        initialText = sharedText,
                        sharesFiles = sharedUris.isNotEmpty(),
                        copies = shared,
                        onCancel = { finish() },
                        onAddToDraft = { route ->
                            copies.handedOff = true
                            app.navigateTo(route)
                            startActivity(
                                Intent(this@ShareActivity, MainActivity::class.java).apply {
                                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                                },
                            )
                            finish()
                        },
                    )
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        secureScreen.start()
    }

    override fun onResume() {
        super.onResume()
        secureScreen.sync()
    }

    override fun onStop() {
        secureScreen.stop()
        super.onStop()
    }

    @Suppress("DEPRECATION")
    private fun extractSharedUris(intent: Intent?): List<Uri> {
        if (intent == null) return emptyList()
        return when (intent.action) {
            Intent.ACTION_SEND -> {
                val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                listOfNotNull(uri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                list.orEmpty()
            }
            else -> emptyList()
        }
    }
}

/**
 * Copies what was shared once per share, kept while the screen is recreated. The grant to read a
 * shared address ends with the screen, so the copies are what a draft gets; those no draft took
 * are removed with the screen.
 */
class SharedCopiesModel(application: Application) : AndroidViewModel(application) {
    private val _copies = MutableStateFlow<SharedCopies?>(null)

    /** Null while what was shared is read. */
    val copies: StateFlow<SharedCopies?> = _copies.asStateFlow()

    /** Set once a draft took the copies, which then removes each as it is sent. */
    var handedOff = false

    private var started = false

    fun start(uris: List<Uri>) {
        if (started) return
        started = true
        if (uris.isEmpty()) {
            _copies.value = SharedCopies()
            return
        }
        viewModelScope.launch {
            _copies.value = withContext(Dispatchers.IO) { copySharedFiles(getApplication(), uris) }
        }
    }

    override fun onCleared() {
        if (handedOff) return
        val context = getApplication<Application>()
        _copies.value?.files?.forEach { it.discard(context) }
    }
}

/** Parsed link preview extracted from a shared URL payload. */
internal data class SharedLinkPreview(
    val url: String,
    val title: String,
    val subtitle: String,
)

/** Extracts a standalone HTTP(S) URL when another app shares a link. */
internal fun extractSharedLinkPreview(rawText: String, subject: String): SharedLinkPreview? {
    val trimmed = rawText.trim()
    if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
    val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
    val scheme = uri.scheme?.lowercase()
    if (scheme != "http" && scheme != "https") return null
    val host = uri.host?.takeIf { it.isNotBlank() } ?: return null
    val path = uri.rawPath?.trimEnd('/').orEmpty()
    val subtitle = (host + path).ifBlank { trimmed }
    val title = subject.trim().ifBlank { host }
    return SharedLinkPreview(url = trimmed, title = title, subtitle = subtitle)
}

/** Combines an optional user note with a shared link into the final session draft text. */
internal fun buildSharedDraftText(note: String, sharedLink: SharedLinkPreview?): String {
    val trimmedNote = note.trim()
    val url = sharedLink?.url ?: return trimmedNote
    return when {
        trimmedNote.isEmpty() -> url
        trimmedNote.contains(url) -> trimmedNote
        else -> "$trimmedNote\n$url"
    }
}

/** Formats the share footer describing offline computers and draft-only handoff. */
internal fun formatShareFooter(offlineHostNames: List<String>): String {
    val draftHint = KettuStrings.t("Kettu puts this in the session's draft; you send it from there.")
    val offlineLine = when (offlineHostNames.size) {
        0 -> null
        1 -> KettuStrings.tf("%@ is offline, so it isn't listed.", offlineHostNames.first())
        else -> {
            val separator = if (KettuStrings.isChinese()) "、" else ", "
            KettuStrings.tf("%@ are offline, so they aren't listed.", offlineHostNames.joinToString(separator))
        }
    }
    return listOfNotNull(offlineLine, draftHint).joinToString(" ")
}

/** Returns agents eligible for selection when creating a new session from Share. */
internal fun selectableShareAgents(agents: List<AgentStatus>): List<AgentStatus> {
    val primary = agents.filter {
        it.disabled != true &&
            it.uninstalled != true &&
            it.hidden != true &&
            it.state != "uninstalled"
    }
    if (primary.isNotEmpty()) return primary
    return agents.filter { it.disabled != true && it.uninstalled != true }
}

/** Localized summary lines shown under the note field while reading or after copying shared files. */
internal fun sharedFileSummaryLines(copies: SharedCopies?): List<String> = when (copies) {
    null -> listOf(KettuStrings.t("Reading what you shared…"))
    else -> buildList {
        if (copies.files.isNotEmpty()) {
            add(KettuStrings.tf("^[%lld attachment](inflect: true)", copies.files.size))
        }
        copies.tooLarge.forEach { name ->
            add(KettuStrings.tf("%@ is larger than 20 MB, so it stays out.", name))
        }
        copies.unreadable.forEach { name ->
            add(KettuStrings.tf("Kettu couldn't read %@, so it stays out.", name))
        }
    }
}

/** Whether the share form has finished copying files and has a valid destination selected. */
internal fun canSubmitShare(
    copies: SharedCopies?,
    targetMode: Int,
    selectedSession: SessionRef?,
    selectedHostId: String?,
): Boolean = copies != null && (if (targetMode == 0) selectedSession != null else selectedHostId != null)

@Composable
private fun ShareSheetScreen(
    app: AppModel,
    sharedSubject: String,
    initialText: String,
    sharesFiles: Boolean,
    copies: SharedCopies?,
    onCancel: () -> Unit,
    onAddToDraft: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val appContext = LocalContext.current.applicationContext
    val appState by app.state.collectAsState()
    val hostStates = appState.hosts.map { host ->
        key(host.id) { host to host.state.collectAsState().value }
    }
    val onlineHostStates = hostStates.filter { (host, _) -> host.isOnline }
    val offlineHostNames = hostStates.filter { (host, _) -> !host.isOnline }.map { (_, state) -> state.name }

    val linkPreview = remember(initialText, sharedSubject) {
        extractSharedLinkPreview(initialText, sharedSubject)
    }

    val recentSessions = remember(onlineHostStates) {
        onlineHostStates
            .flatMap { (host, hostState) ->
                hostState.visibleSessions.map { Triple(host, hostState, it) }
            }
            .sortedByDescending { (_, _, session) -> session.updatedAt }
            .take(6)
    }

    var targetMode by remember { mutableIntStateOf(0) } // 0: recent session, 1: new session
    var selectedSession by remember { mutableStateOf<SessionRef?>(null) }
    var selectedHostId by remember { mutableStateOf(onlineHostStates.firstOrNull()?.first?.id) }
    var selectedProjectPath by remember { mutableStateOf<String?>(null) }
    var selectedAgentId by remember { mutableStateOf<String?>(null) }
    var note by remember { mutableStateOf(if (linkPreview != null) "" else initialText) }

    // Keep defaults valid as hosts come online or sessions refresh.
    val firstRecentRef = recentSessions.firstOrNull()?.let { (host, _, session) -> SessionRef(host.id, session.id) }
    LaunchedEffect(firstRecentRef, recentSessions) {
        if (selectedSession == null || recentSessions.none { (h, _, s) -> SessionRef(h.id, s.id) == selectedSession }) {
            selectedSession = firstRecentRef
        }
    }
    val selectedOnlineHost = onlineHostStates.firstOrNull { (host, _) -> host.id == selectedHostId }
        ?: onlineHostStates.firstOrNull()
    LaunchedEffect(selectedOnlineHost?.first?.id) {
        val nextHostId = selectedOnlineHost?.first?.id
        if (selectedHostId != nextHostId) {
            selectedHostId = nextHostId
            selectedProjectPath = null
            selectedAgentId = null
        }
    }
    val activeProjects = remember(selectedOnlineHost) {
        selectedOnlineHost?.second?.projects
            ?.filter { it.archivedAt == null && !it.missing }
            ?.sortedByDescending { it.lastOpenedAt }
            .orEmpty()
    }
    val activeAgents = remember(selectedOnlineHost) {
        selectableShareAgents(selectedOnlineHost?.second?.agents.orEmpty())
    }
    LaunchedEffect(selectedHostId, activeProjects, activeAgents) {
        if (selectedProjectPath != null && activeProjects.none { it.path == selectedProjectPath }) {
            selectedProjectPath = activeProjects.firstOrNull()?.path
        } else if (selectedProjectPath == null && activeProjects.isNotEmpty() && selectedAgentId == null) {
            selectedProjectPath = activeProjects.first().path
        }
        if (selectedAgentId == null || activeAgents.none { it.id == selectedAgentId }) {
            selectedAgentId = activeAgents.firstOrNull { it.isDefault == true }?.id
                ?: activeAgents.firstOrNull()?.id
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .topSafeInsetPadding()
            .navigationBarsPadding()
            .imePadding(),
    ) {
        // Sheet grabber + clean left-aligned title matching Android hi-fi (g13-system/share.html)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(width = 36.dp, height = 4.dp)
                    .clip(CircleShape)
                    .background(colors.lineStrong),
            )
        }
        Text(
            text = KettuStrings.t("Share to Kettu"),
            style = KettuType.navTitle,
            color = colors.ink,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Shared link or file attachment preview card
            if (linkPreview != null) {
                KettuCard(padding = PaddingValues(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp)),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Link, size = 16.dp, tint = colors.ink)
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = linkPreview.title,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = linkPreview.subtitle,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            if (sharesFiles) {
                KettuCard(padding = PaddingValues(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp)),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (copies == null) {
                                DotMatrix(size = 15.dp, color = colors.fox, animated = true)
                            } else {
                                KettuIconView(icon = KettuIcon.Attach, size = 16.dp, tint = colors.ink)
                            }
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            sharedFileSummaryLines(copies).forEachIndexed { idx, line ->
                                Text(
                                    text = line,
                                    style = if (idx == 0) KettuType.rowTitle else KettuType.facts,
                                    color = if (idx == 0) colors.ink else colors.ink3,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            // Note input field
            KettuCard(padding = PaddingValues(horizontal = 14.dp, vertical = 12.dp)) {
                BasicTextField(
                    value = note,
                    onValueChange = { note = it },
                    textStyle = KettuType.body.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    modifier = Modifier.fillMaxWidth(),
                    decorationBox = { inner ->
                        if (note.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Add a note…"),
                                style = KettuType.body,
                                color = colors.faint,
                            )
                        }
                        inner()
                    },
                )
            }

            // Recent session / New session segmented control
            KettuSegmentedControl(
                options = listOf(0 to KettuStrings.t("Recent session"), 1 to KettuStrings.t("New session")),
                selected = targetMode,
                onSelect = { targetMode = it },
                modifier = Modifier.fillMaxWidth(),
            )

            if (onlineHostStates.isEmpty()) {
                KettuCard {
                    Text(
                        text = if (appState.hosts.isEmpty()) {
                            KettuStrings.t("Open Kettu and add a computer first, then share to one of its sessions.")
                        } else {
                            KettuStrings.t("No computers are online right now. Come back when one is connected.")
                        },
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            } else if (targetMode == 0) {
                if (recentSessions.isEmpty()) {
                    KettuCard {
                        Text(
                            text = KettuStrings.t("No sessions yet"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                } else {
                    KettuCard(padding = PaddingValues(0.dp)) {
                        recentSessions.forEachIndexed { idx, (host, hostState, session) ->
                            if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                            val ref = SessionRef(host.id, session.id)
                            val picked = selectedSession == ref
                            val projectName = if (session.scratch) {
                                null
                            } else {
                                hostState.projects.firstOrNull { it.path == session.projectPath }?.name
                                    ?: session.projectPath.substringAfterLast('/').takeIf { it.isNotBlank() }
                            }
                            val subtitle = listOfNotNull(projectName, hostState.name).joinToString(" · ")
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .background(if (picked) colors.controlTint else colors.card)
                                    .clickable { selectedSession = ref }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                ShareRadioDot(selected = picked)
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = session.title.orEmpty().ifBlank { KettuStrings.t("Untitled session") },
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                    ) {
                                        AgentMark(session.agentId, size = 13.dp)
                                        Text(
                                            text = subtitle,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                // New session v21 aligned Computer / Project / Agent picker card
                var hostMenuOpen by remember { mutableStateOf(false) }
                var projectMenuOpen by remember { mutableStateOf(false) }
                var agentMenuOpen by remember { mutableStateOf(false) }

                val currentHostState = selectedOnlineHost?.second
                val currentProject = activeProjects.firstOrNull { it.path == selectedProjectPath }
                val currentAgent = activeAgents.firstOrNull { it.id == selectedAgentId }

                KettuCard(padding = PaddingValues(0.dp)) {
                    // Computer row
                    Box {
                        SharePickerRow(
                            label = KettuStrings.t("Computer"),
                            value = currentHostState?.name.orEmpty(),
                            leading = {
                                HostSystemIcon(currentHostState?.platform, size = 15.dp, tint = colors.ink2)
                            },
                            enabled = onlineHostStates.size > 1,
                            onClick = { hostMenuOpen = true },
                        )
                        DropdownMenu(
                            expanded = hostMenuOpen,
                            onDismissRequest = { hostMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            onlineHostStates.forEach { (host, state) ->
                                DropdownMenuItem(
                                    text = {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            HostSystemIcon(state.platform, size = 15.dp, tint = colors.ink2)
                                            Text(
                                                text = state.name,
                                                style = KettuType.body,
                                                color = colors.ink,
                                                modifier = Modifier.weight(1f),
                                            )
                                            if (host.id == selectedHostId) {
                                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                            }
                                        }
                                    },
                                    onClick = {
                                        hostMenuOpen = false
                                        selectedHostId = host.id
                                        selectedProjectPath = null
                                        selectedAgentId = null
                                    },
                                )
                            }
                        }
                    }

                    HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

                    // Project row ("No project" matches New Session v21)
                    Box {
                        SharePickerRow(
                            label = KettuStrings.t("Project"),
                            value = currentProject?.name ?: KettuStrings.t("No project"),
                            leading = {
                                KettuIconView(icon = KettuIcon.Folder, size = 15.dp, tint = colors.ink2)
                            },
                            enabled = activeProjects.isNotEmpty(),
                            onClick = { projectMenuOpen = true },
                        )
                        DropdownMenu(
                            expanded = projectMenuOpen,
                            onDismissRequest = { projectMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            DropdownMenuItem(
                                text = {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = KettuStrings.t("No project"),
                                            style = KettuType.body,
                                            color = colors.ink,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (selectedProjectPath == null) {
                                            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                        }
                                    }
                                },
                                onClick = {
                                    projectMenuOpen = false
                                    selectedProjectPath = null
                                },
                            )
                            activeProjects.forEach { project ->
                                DropdownMenuItem(
                                    text = {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.Folder, size = 15.dp, tint = colors.ink2)
                                            Text(
                                                text = project.name,
                                                style = KettuType.body,
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            if (project.path == selectedProjectPath) {
                                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                            }
                                        }
                                    },
                                    onClick = {
                                        projectMenuOpen = false
                                        selectedProjectPath = project.path
                                    },
                                )
                            }
                        }
                    }

                    if (activeAgents.isNotEmpty()) {
                        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

                        // Agent row
                        Box {
                            SharePickerRow(
                                label = KettuStrings.t("Agent"),
                                value = currentAgent?.name ?: activeAgents.first().name,
                                leading = {
                                    AgentMark(currentAgent?.id ?: activeAgents.first().id, size = 15.dp)
                                },
                                enabled = activeAgents.size > 1,
                                onClick = { agentMenuOpen = true },
                            )
                            DropdownMenu(
                                expanded = agentMenuOpen,
                                onDismissRequest = { agentMenuOpen = false },
                                containerColor = colors.raised,
                            ) {
                                activeAgents.forEach { agent ->
                                    DropdownMenuItem(
                                        text = {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                AgentMark(agent.id, size = 15.dp)
                                                Text(
                                                    text = agent.name,
                                                    style = KettuType.body,
                                                    color = colors.ink,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                if (agent.id == selectedAgentId) {
                                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                                }
                                            }
                                        },
                                        onClick = {
                                            agentMenuOpen = false
                                            selectedAgentId = agent.id
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Footer note mentioning offline hosts and draft-only handoff
            Text(
                text = formatShareFooter(offlineHostNames),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
            Spacer(Modifier.height(4.dp))
        }

        // Bottom two-button bar: Cancel + Add to draft (matching Android g13-system/share.html)
        val canSubmit = canSubmitShare(copies, targetMode, selectedSession, selectedHostId)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuButton(
                text = KettuStrings.t("Cancel"),
                style = KettuButtonStyle.Subtle,
                onClick = onCancel,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("Add to draft"),
                style = KettuButtonStyle.Primary,
                enabled = canSubmit,
                onClick = {
                    val files = copies?.files.orEmpty()
                    val finalDraft = buildSharedDraftText(note, linkPreview)
                    if (targetMode == 0 && selectedSession != null) {
                        val ref = selectedSession!!
                        val host = app.hostById(ref.hostId)
                        val sm = host?.sessionModel(ref.sessionId)
                        if (finalDraft.isNotBlank()) sm?.appendToDraft(finalDraft)
                        sm?.attachShared(
                            files.map { file ->
                                suspend {
                                    withContext(Dispatchers.IO) {
                                        try {
                                            file.readPrepared(appContext)
                                        } finally {
                                            file.discard(appContext)
                                        }
                                    }
                                }
                            },
                        )
                        onAddToDraft(AppRoute.Session(ref))
                    } else {
                        onAddToDraft(
                            AppRoute.NewSession(
                                NewSessionTarget(
                                    hostId = selectedHostId,
                                    projectPath = selectedProjectPath,
                                    agentId = selectedAgentId,
                                    draft = finalDraft,
                                    sharedFiles = files,
                                    noProject = selectedProjectPath == null,
                                ),
                            ),
                        )
                    }
                },
                modifier = Modifier.weight(1f),
            )
        }
    }
}

@Composable
private fun ShareRadioDot(selected: Boolean) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(20.dp)
            .clip(CircleShape)
            .background(if (selected) colors.control else Color.Transparent)
            .border(
                width = if (selected) 0.dp else 1.5.dp,
                color = if (selected) Color.Transparent else colors.lineStrong,
                shape = CircleShape,
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
        }
    }
}

@Composable
private fun SharePickerRow(
    label: String,
    value: String,
    leading: @Composable () -> Unit,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = label,
            style = KettuType.rowTitle,
            color = colors.ink,
            modifier = Modifier.weight(1f),
        )
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            leading()
            Text(
                text = value,
                style = KettuType.body,
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (enabled) {
                KettuIconView(icon = KettuIcon.UpDown, size = 14.dp, tint = colors.faint)
            }
        }
    }
}
