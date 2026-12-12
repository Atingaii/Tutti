package cn.sparkon.tutti.share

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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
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
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.settings.createSecureScreenObserver

/**
 * System share target (Android counterpart of the iOS KettuShare extension).
 * Receives text, links, images, and files from other apps, lets the user pick a recent session
 * or start a new one, adds the shared content to the draft, and hands off to [MainActivity].
 */
class ShareActivity : AppCompatActivity() {
    private val copies: SharedCopiesModel by viewModels()
    private val secureScreen by lazy { createSecureScreenObserver(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        secureScreen.sync()
        val app = (application as KettuApplication).appModel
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
            ) {
                SystemBarsFollowTheme(this@ShareActivity)
                AppLockGate(lock = app.lock, activity = this@ShareActivity) {
                    ShareSheetScreen(
                        app = app,
                        initialText = sharedText,
                        sharesFiles = sharedUris.isNotEmpty(),
                        copies = shared,
                        onCancel = { finish() },
                        onAddToDraft = { route ->
                            copies.handedOff = true
                            app.navigateTo(route)
                            startActivity(
                                Intent(this, MainActivity::class.java).apply {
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
    initialText: String,
    sharesFiles: Boolean,
    copies: SharedCopies?,
    onCancel: () -> Unit,
    onAddToDraft: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val appContext = LocalContext.current.applicationContext
    val appState by app.state.collectAsState()
    val onlineHosts = appState.hosts.filter { it.isOnline }
    val onlineHostStates = onlineHosts.map { host ->
        key(host.id) { host to host.state.collectAsState().value }
    }
    var targetMode by remember { mutableIntStateOf(0) } // 0: recent session, 1: new session
    var selectedSession by remember { mutableStateOf<SessionRef?>(null) }
    var selectedHostId by remember { mutableStateOf(onlineHosts.firstOrNull()?.id) }
    var note by remember { mutableStateOf(initialText) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .statusBarsPadding()
            .navigationBarsPadding()
            .imePadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Cancel"),
                style = KettuType.button,
                color = colors.ink2,
                modifier = Modifier.clickable(onClick = onCancel),
            )
            Text(
                text = KettuStrings.t("Share to Kettu"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 12.dp),
            )
        }

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            KettuSegmentedControl(
                options = listOf(0 to KettuStrings.t("Recent session"), 1 to KettuStrings.t("New session")),
                selected = targetMode,
                onSelect = { targetMode = it },
                modifier = Modifier.fillMaxWidth(),
            )

            // Note input card
            KettuCard(padding = PaddingValues(12.dp)) {
                BasicTextField(
                    value = note,
                    onValueChange = { note = it },
                    textStyle = KettuType.body.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    modifier = Modifier.fillMaxWidth(),
                    decorationBox = { inner ->
                        if (note.isEmpty()) {
                            Text(KettuStrings.t("Add a note…"), style = KettuType.body, color = colors.faint)
                        }
                        inner()
                    },
                )
                if (sharesFiles) {
                    Spacer(Modifier.height(8.dp))
                    sharedFileSummaryLines(copies).forEach { line ->
                        Text(text = line, style = KettuType.facts, color = colors.ink3)
                    }
                }
            }

            if (onlineHosts.isEmpty()) {
                KettuCard {
                    Text(
                        text = KettuStrings.t("No computers are online right now. Come back when one is connected."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            } else if (targetMode == 0) {
                KettuCard(padding = PaddingValues(0.dp)) {
                    val recent = onlineHostStates.flatMap { (host, hostState) ->
                        hostState.visibleSessions.sortedByDescending { it.updatedAt }.take(6).map { Triple(host, hostState, it) }
                    }
                    recent.forEachIndexed { idx, (host, hostState, session) ->
                        if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                        val ref = SessionRef(host.id, session.id)
                        val picked = selectedSession == ref
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(if (picked) colors.controlTint else colors.card)
                                .clickable { selectedSession = ref }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            AgentMark(session.agentId, size = 22.dp)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = session.title.orEmpty().ifBlank { KettuStrings.t("Untitled session") },
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = hostState.name,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                )
                            }
                            if (picked) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                            }
                        }
                    }
                }
            } else {
                KettuCard(padding = PaddingValues(0.dp)) {
                    onlineHostStates.forEachIndexed { idx, (host, hostState) ->
                        if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                        val picked = selectedHostId == host.id
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(if (picked) colors.controlTint else colors.card)
                                .clickable { selectedHostId = host.id }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            HostSystemIcon(hostState.platform, size = 20.dp, tint = colors.ink)
                            Text(
                                text = hostState.name,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            if (picked) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                            }
                        }
                    }
                }
            }
        }

        val canSubmit = canSubmitShare(copies, targetMode, selectedSession, selectedHostId)
        KettuButton(
            text = KettuStrings.t("Add to draft"),
            style = KettuButtonStyle.Primary,
            enabled = canSubmit,
            onClick = {
                val files = copies?.files.orEmpty()
                if (targetMode == 0 && selectedSession != null) {
                    val ref = selectedSession!!
                    val host = app.hostById(ref.hostId)
                    val sm = host?.sessionModel(ref.sessionId)
                    if (note.isNotBlank()) sm?.appendToDraft(note)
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
                                draft = note,
                                sharedFiles = files,
                            ),
                        ),
                    )
                }
            },
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
        )
    }
}
