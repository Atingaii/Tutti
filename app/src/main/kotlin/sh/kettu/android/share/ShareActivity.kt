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
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import cn.sparkon.tutti.app.AppLockGate
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuApplication
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MainActivity
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.SharedFile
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
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
import cn.sparkon.tutti.ui.settings.createSecureScreenObserver
import sh.kettu.kit.model.AgentStatus
import java.io.File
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
        val sharedUris = extractSharedUris(intent)
        val payload = extractSharePayload(intent, sharedUris)
        copies.bindInitial(payload, sharedUris)

        setContent {
            val ui by app.state.collectAsState()
            val shared by copies.copies.collectAsState()
            val activePayload by copies.payload.collectAsState()
            val formState by copies.form.collectAsState()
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
                        payload = activePayload,
                        form = formState,
                        copies = shared,
                        onUpdateForm = copies::updateForm,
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val sharedUris = extractSharedUris(intent)
        val payload = extractSharePayload(intent, sharedUris)
        copies.replaceWithNewShare(payload, sharedUris)
    }

    private fun extractSharePayload(intent: Intent?, uris: List<Uri>): ShareIncomingPayload =
        ShareIncomingPayload(
            action = intent?.action.orEmpty(),
            subject = (intent?.getStringExtra(Intent.EXTRA_SUBJECT)
                ?: intent?.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString())
                ?.trim()
                .orEmpty(),
            text = (intent?.getStringExtra(Intent.EXTRA_TEXT)
                ?: intent?.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString())
                .orEmpty(),
            uriStrings = uris.map { it.toString() },
        )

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
 * Holds incoming shared file copies and share form state across configuration changes and
 * background process death.
 *
 * The grant to read a shared URI ends with the share screen, so copies are staged in cache while
 * the screen is open and discarded if no draft claims them. Form fields are saved via
 * [SavedStateHandle], with long notes spilled to a private disk file so Binder saved state stays
 * small.
 */
class SharedCopiesModel(
    application: Application,
    private val savedStateHandle: SavedStateHandle,
) : AndroidViewModel(application) {
    private val spillStore = ShareNoteSpillStore.forContext(application)
    private val persistence = ShareDraftPersistence(
        store = SavedStateHandleShareStore(savedStateHandle),
        spillStore = spillStore,
    )

    private val _copies = MutableStateFlow<SharedCopies?>(null)

    /** Null while what was shared is read. */
    val copies: StateFlow<SharedCopies?> = _copies.asStateFlow()

    private val _payload = MutableStateFlow(ShareIncomingPayload("", "", "", emptyList()))
    internal val payload: StateFlow<ShareIncomingPayload> = _payload.asStateFlow()

    private val _form = MutableStateFlow(ShareFormState())
    internal val form: StateFlow<ShareFormState> = _form.asStateFlow()

    /** Set once a draft took the copies, which then removes each as it is sent. */
    var handedOff = false

    private var bound = false
    private var draftId: String? = null
    private var payloadSignature: String = ""
    private var copyJob: Job? = null
    private var spillWriteJob: Job? = null
    private val spillSyncLock = Any()
    private var latestSpillVersion: Long = 0L
    private var persistedSpillVersion: Long = 0L
    private var pendingSpillText: String? = null

    init {
        savedStateHandle.setSavedStateProvider(KEY_SPILL_FLUSH_PROVIDER) {
            flushPendingSpillSync()
            Bundle.EMPTY
        }
    }

    internal fun bindInitial(incoming: ShareIncomingPayload, uris: List<Uri>) {
        if (bound) return
        bound = true
        val sig = incoming.signature()
        payloadSignature = sig
        _payload.value = incoming

        val restored = persistence.restoreOrInitialize(incoming)
        draftId = restored.draftId
        _form.value = restored.form
        viewModelScope.launch(Dispatchers.IO) { spillStore.pruneStale() }

        val restoredCopies = if (restored.restoredFromSavedState) restoreSavedCopies(sig) else null
        if (restoredCopies != null) {
            _copies.value = restoredCopies
        } else {
            startCopying(uris, sig)
        }
    }

    internal fun replaceWithNewShare(incoming: ShareIncomingPayload, uris: List<Uri>) {
        bound = true
        copyJob?.cancel()
        spillWriteJob?.cancel()
        synchronized(spillSyncLock) {
            pendingSpillText = null
            persistedSpillVersion = latestSpillVersion
        }
        val oldCopies = _copies.value
        if (!handedOff && oldCopies != null && oldCopies.files.isNotEmpty()) {
            val ctx = getApplication<Application>()
            CoroutineScope(Dispatchers.IO).launch {
                oldCopies.files.forEach { runCatching { it.discard(ctx) } }
            }
        }
        handedOff = false
        clearSavedCopies()

        val sig = incoming.signature()
        payloadSignature = sig
        _payload.value = incoming
        val fresh = persistence.resetForNewShare(draftId, incoming)
        draftId = fresh.draftId
        _form.value = fresh.form
        startCopying(uris, sig)
    }

    internal fun updateForm(transform: (ShareFormState) -> ShareFormState) {
        val current = _form.value
        val next = transform(current)
        if (next == current) return
        _form.value = next
        val activeDraftId = draftId ?: return
        val needsSpill = persistence.saveMetadataAndInlineState(
            draftId = activeDraftId,
            payloadSignature = payloadSignature,
            form = next,
        )
        if (needsSpill) {
            val version = synchronized(spillSyncLock) {
                latestSpillVersion += 1L
                pendingSpillText = next.note
                latestSpillVersion
            }
            spillWriteJob?.cancel()
            spillWriteJob = viewModelScope.launch(Dispatchers.IO) {
                writePendingSpill(activeDraftId, version)
            }
        } else {
            synchronized(spillSyncLock) {
                latestSpillVersion += 1L
                persistedSpillVersion = latestSpillVersion
                pendingSpillText = null
            }
            spillWriteJob?.cancel()
            viewModelScope.launch(Dispatchers.IO) { spillStore.delete(activeDraftId) }
        }
    }

    private fun writePendingSpill(targetDraftId: String, targetVersion: Long) {
        val textToWrite = synchronized(spillSyncLock) {
            if (draftId != targetDraftId || persistedSpillVersion >= targetVersion) return
            pendingSpillText ?: return
        }
        if (spillStore.write(targetDraftId, textToWrite)) {
            synchronized(spillSyncLock) {
                if (draftId == targetDraftId && targetVersion > persistedSpillVersion) {
                    persistedSpillVersion = targetVersion
                }
            }
        }
    }

    private fun flushPendingSpillSync() {
        val snapshot = synchronized(spillSyncLock) {
            val id = draftId ?: return
            if (persistedSpillVersion >= latestSpillVersion) return
            val text = pendingSpillText ?: return
            Triple(id, latestSpillVersion, text)
        }
        if (spillStore.write(snapshot.first, snapshot.third)) {
            synchronized(spillSyncLock) {
                if (draftId == snapshot.first && snapshot.second > persistedSpillVersion) {
                    persistedSpillVersion = snapshot.second
                }
            }
        }
    }

    private fun startCopying(uris: List<Uri>, sig: String) {
        if (uris.isEmpty()) {
            val empty = SharedCopies()
            _copies.value = empty
            saveCopies(sig, empty)
            return
        }
        _copies.value = null
        copyJob = viewModelScope.launch {
            val result = withContext(Dispatchers.IO) { copySharedFiles(getApplication(), uris) }
            if (payloadSignature == sig) {
                _copies.value = result
                saveCopies(sig, result)
            } else {
                val ctx = getApplication<Application>()
                withContext(Dispatchers.IO) {
                    result.files.forEach { runCatching { it.discard(ctx) } }
                }
            }
        }
    }

    private fun saveCopies(sig: String, copies: SharedCopies) {
        savedStateHandle[KEY_COPIES_SIG] = sig
        savedStateHandle[KEY_COPIES_FILES] = copiesJson.encodeToString(copies.files)
        savedStateHandle[KEY_COPIES_TOO_LARGE] = ArrayList(copies.tooLarge)
        savedStateHandle[KEY_COPIES_UNREADABLE] = ArrayList(copies.unreadable)
        savedStateHandle[KEY_COPIES_SKIPPED] = copies.skippedOverLimit
    }

    private fun clearSavedCopies() {
        savedStateHandle.remove<String>(KEY_COPIES_SIG)
        savedStateHandle.remove<String>(KEY_COPIES_FILES)
        savedStateHandle.remove<ArrayList<String>>(KEY_COPIES_TOO_LARGE)
        savedStateHandle.remove<ArrayList<String>>(KEY_COPIES_UNREADABLE)
        savedStateHandle.remove<Int>(KEY_COPIES_SKIPPED)
    }

    private fun restoreSavedCopies(expectedSig: String): SharedCopies? {
        if (savedStateHandle.get<String>(KEY_COPIES_SIG) != expectedSig) return null
        val filesJson = savedStateHandle.get<String>(KEY_COPIES_FILES) ?: return null
        val files = runCatching { copiesJson.decodeFromString<List<SharedFile>>(filesJson) }.getOrNull()
            ?: return null
        val root = runCatching {
            File(getApplication<Application>().cacheDir, "shared-in").canonicalPath + File.separator
        }.getOrNull() ?: return null
        if (files.any { sf ->
                val f = File(sf.path)
                !f.isFile || !runCatching { f.canonicalPath.startsWith(root) }.getOrDefault(false)
            }
        ) {
            return null
        }
        val tooLarge = savedStateHandle.get<ArrayList<String>>(KEY_COPIES_TOO_LARGE).orEmpty()
        val unreadable = savedStateHandle.get<ArrayList<String>>(KEY_COPIES_UNREADABLE).orEmpty()
        val skipped = savedStateHandle.get<Int>(KEY_COPIES_SKIPPED) ?: 0
        return SharedCopies(
            files = files,
            tooLarge = tooLarge,
            unreadable = unreadable,
            skippedOverLimit = skipped,
        )
    }

    override fun onCleared() {
        persistence.clearSpill(draftId)
        if (handedOff) return
        val context = getApplication<Application>()
        _copies.value?.files?.forEach { it.discard(context) }
    }

    private companion object {
        const val KEY_SPILL_FLUSH_PROVIDER = "kettu_share_note_spill_flush"
        const val KEY_COPIES_SIG = "kettu_share_copies_sig"
        const val KEY_COPIES_FILES = "kettu_share_copies_files"
        const val KEY_COPIES_TOO_LARGE = "kettu_share_copies_too_large"
        const val KEY_COPIES_UNREADABLE = "kettu_share_copies_unreadable"
        const val KEY_COPIES_SKIPPED = "kettu_share_copies_skipped"
        val copiesJson = Json { ignoreUnknownKeys = true }
    }
}

/** Parsed link preview extracted from a shared URL payload. */
internal data class SharedLinkPreview(
    val url: String,
    val title: String,
    val subtitle: String,
    val subject: String = "",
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
    val cleanSubject = subject.trim()
    val title = cleanSubject.ifBlank { host }
    return SharedLinkPreview(
        url = trimmed,
        title = title,
        subtitle = subtitle,
        subject = cleanSubject,
    )
}

/**
 * Prepends [subject] on the first line before [text] when [subject] is non-blank and not already
 * contained in [text]. Returns [subject] alone when [text] is blank.
 */
internal fun combineSharedSubjectAndText(subject: String, text: String): String {
    val trimmedSubject = subject.trim()
    if (trimmedSubject.isEmpty()) return text
    if (text.isBlank()) return trimmedSubject
    if (containsSharedSubject(haystack = text, subject = trimmedSubject)) return text
    val body = text.trimStart('\r', '\n')
    return if (body.isBlank()) trimmedSubject else "$trimmedSubject\n$body"
}

private fun containsSharedSubject(haystack: String, subject: String): Boolean {
    if (subject.isEmpty()) return true
    val normalizedHaystack = haystack.replace("\r\n", "\n").replace('\r', '\n')
    val normalizedSubject = subject.replace("\r\n", "\n").replace('\r', '\n')
    return normalizedHaystack.contains(normalizedSubject) ||
        normalizedHaystack.trim().equals(normalizedSubject, ignoreCase = true)
}

/** Combines an optional user note with a shared link and its subject into the final session draft text. */
internal fun buildSharedDraftText(note: String, sharedLink: SharedLinkPreview?): String {
    val trimmedNote = note.trim()
    val link = sharedLink ?: return trimmedNote
    val url = link.url
    val trimmedSubject = link.subject.trim()
    val includeSubject = trimmedSubject.isNotEmpty() &&
        !containsSharedSubject(haystack = url, subject = trimmedSubject) &&
        !containsSharedSubject(haystack = trimmedNote, subject = trimmedSubject)
    return when {
        trimmedNote.isEmpty() -> if (includeSubject) "$trimmedSubject\n$url" else url
        trimmedNote.contains(url) -> if (includeSubject) "$trimmedSubject\n$trimmedNote" else trimmedNote
        else -> if (includeSubject) "$trimmedNote\n$trimmedSubject\n$url" else "$trimmedNote\n$url"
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
        if (copies.skippedOverLimit > 0) {
            add(KettuStrings.tf("Up to %lld attachments per message.", MAX_ATTACHMENTS_PER_MESSAGE))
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
    payload: ShareIncomingPayload,
    form: ShareFormState,
    copies: SharedCopies?,
    onUpdateForm: ((ShareFormState) -> ShareFormState) -> Unit,
    onCancel: () -> Unit,
    onAddToDraft: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val appContext = LocalContext.current.applicationContext
    val appState by app.state.collectAsState()
    val hostStates = appState.hosts.map { host ->
        key(host.id) { host to host.state.collectAsState().value }
    }
    val onlineHostStates = hostStates.filter { (_, state) -> state.linkVisual == HostLinkVisual.Online }
    val connectingHostIds = hostStates
        .filter { (_, state) ->
            val visual = state.effectiveLinkVisual()
            visual == HostLinkVisual.Connecting || visual == HostLinkVisual.Reconnecting
        }
        .mapTo(HashSet()) { (host, _) -> host.id }
    val loadedHostIds = onlineHostStates
        .filter { (_, state) -> state.loaded }
        .mapTo(HashSet()) { (host, _) -> host.id }
    val offlineHostNames = hostStates
        .filter { (_, state) -> state.linkVisual != HostLinkVisual.Online }
        .map { (_, state) -> state.name }

    val linkPreview = remember(payload) { payload.linkPreview }
    val sharesFiles = payload.sharesFiles

    val recentSessions = remember(onlineHostStates) {
        onlineHostStates
            .flatMap { (host, hostState) ->
                hostState.visibleSessions.map { Triple(host, hostState, it) }
            }
            .sortedByDescending { (_, _, session) -> session.updatedAt }
            .take(6)
    }

    val destinationSnapshot = remember(onlineHostStates, connectingHostIds, loadedHostIds, recentSessions) {
        ShareDestinationSnapshot(
            onlineHostIds = onlineHostStates.map { (host, _) -> host.id },
            connectingHostIds = connectingHostIds,
            loadedHostIds = loadedHostIds,
            recentSessions = recentSessions.map { (host, _, session) -> SessionRef(host.id, session.id) },
            projectsByHost = onlineHostStates.associate { (host, hostState) ->
                host.id to hostState.projects
                    .filter { it.archivedAt == null && !it.missing }
                    .sortedByDescending { it.lastOpenedAt }
                    .map { it.path }
            },
            agentsByHost = onlineHostStates.associate { (host, hostState) ->
                host.id to selectableShareAgents(hostState.agents)
            },
            defaultAgentByHost = onlineHostStates.associate { (host, hostState) ->
                host.id to hostState.defaultAgentId
            },
            disabledAgentsByHost = onlineHostStates.associate { (host, hostState) ->
                host.id to hostState.disabledAgentIds
            },
        )
    }
    val reconciled = remember(form, destinationSnapshot) {
        reconcileShareFormState(form, destinationSnapshot)
    }
    LaunchedEffect(reconciled.state, destinationSnapshot) {
        if (reconciled.state != form) {
            onUpdateForm { current ->
                reconcileShareFormState(current, destinationSnapshot).state
            }
        }
    }

    val targetMode = reconciled.state.targetMode
    val selectedSession = reconciled.effectiveSession
    val selectedHostId = reconciled.effectiveHostId
    val selectedProjectPath = reconciled.state.selectedProjectPath
    val selectedAgentId = reconciled.state.selectedAgentId
    val agentUserSelected = reconciled.state.agentUserSelected
    val note = form.note

    val selectedOnlineHost = onlineHostStates.firstOrNull { (host, _) -> host.id == selectedHostId }
    LaunchedEffect(selectedOnlineHost?.first?.id, selectedOnlineHost?.second?.hostSettingsLoaded) {
        val (host, hostState) = selectedOnlineHost ?: return@LaunchedEffect
        if (host.isOnline && !hostState.hostSettingsLoaded) {
            host.refreshHostSettings()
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
    val effectiveProjectPath = selectedProjectPath?.takeIf { path -> activeProjects.any { it.path == path } }
    val effectiveAgentId = selectedAgentId?.takeIf { id -> activeAgents.any { it.id == id } }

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
                    onValueChange = { updated -> onUpdateForm { it.copy(note = updated) } },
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
                onSelect = { mode -> onUpdateForm { it.copy(targetMode = mode) } },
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
                                    .clickable { onUpdateForm { it.copy(selectedSession = ref) } }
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
                    ?: hostStates.firstOrNull { (host, _) -> host.id == reconciled.state.selectedHostId }?.second
                val currentProject = activeProjects.firstOrNull { it.path == effectiveProjectPath }
                val currentAgent = activeAgents.firstOrNull { it.id == effectiveAgentId }

                KettuCard(padding = PaddingValues(0.dp)) {
                    // Computer row
                    Box {
                        SharePickerRow(
                            label = KettuStrings.t("Computer"),
                            value = currentHostState?.name.orEmpty(),
                            leading = {
                                HostSystemIcon(currentHostState?.platform, size = 15.dp, tint = colors.ink2)
                            },
                            enabled = onlineHostStates.size > 1 || (selectedHostId == null && onlineHostStates.isNotEmpty()),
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
                                        onUpdateForm {
                                            it.copy(
                                                selectedHostId = host.id,
                                                selectedProjectPath = null,
                                                projectUserSelected = false,
                                                selectedAgentId = null,
                                                agentUserSelected = false,
                                            )
                                        }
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
                                        if (effectiveProjectPath == null) {
                                            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                        }
                                    }
                                },
                                onClick = {
                                    projectMenuOpen = false
                                    onUpdateForm {
                                        it.copy(
                                            selectedProjectPath = null,
                                            projectUserSelected = true,
                                        )
                                    }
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
                                            if (project.path == effectiveProjectPath) {
                                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                            }
                                        }
                                    },
                                    onClick = {
                                        projectMenuOpen = false
                                        onUpdateForm {
                                            it.copy(
                                                selectedProjectPath = project.path,
                                                projectUserSelected = true,
                                            )
                                        }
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
                                                if (agent.id == effectiveAgentId) {
                                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                                }
                                            }
                                        },
                                        onClick = {
                                            agentMenuOpen = false
                                            onUpdateForm {
                                                it.copy(
                                                    selectedAgentId = agent.id,
                                                    agentUserSelected = true,
                                                )
                                            }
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
                        if (sm != null) {
                            sm.attachShared(files.map { file -> file.toAttachmentUpload(appContext) })
                        } else if (files.isNotEmpty()) {
                            CoroutineScope(Dispatchers.IO).launch {
                                files.forEach { runCatching { it.discard(appContext) } }
                            }
                        }
                        onAddToDraft(AppRoute.Session(ref))
                    } else {
                        onAddToDraft(
                            AppRoute.NewSession(
                                NewSessionTarget(
                                    hostId = selectedHostId,
                                    projectPath = effectiveProjectPath,
                                    agentId = if (agentUserSelected) effectiveAgentId else null,
                                    draft = finalDraft,
                                    draftIsTyped = true,
                                    sharedFiles = files,
                                    noProject = effectiveProjectPath == null,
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
