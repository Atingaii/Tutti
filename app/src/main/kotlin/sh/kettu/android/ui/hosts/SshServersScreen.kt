package cn.sparkon.tutti.ui.hosts

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.BoundedFileRead
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.readPickedUriBounded
import sh.kettu.kit.client.deleteSshCredential
import sh.kettu.kit.client.deleteSshServers
import sh.kettu.kit.client.exportSshAudit
import sh.kettu.kit.client.listSshForwards
import sh.kettu.kit.client.listSshLeases
import sh.kettu.kit.client.probeSshServers
import sh.kettu.kit.client.querySshAudit
import sh.kettu.kit.client.revokeSshLease
import sh.kettu.kit.client.setSshVaultEnabled
import sh.kettu.kit.client.sshVaultDetails
import sh.kettu.kit.client.stopSshForward
import sh.kettu.kit.client.trustSshHostKeys
import sh.kettu.kit.client.upsertSshCredential
import sh.kettu.kit.client.upsertSshServer
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.SshAccessLease
import sh.kettu.kit.model.SshAccessLevel
import sh.kettu.kit.model.SshAgentProvider
import sh.kettu.kit.model.SshAuditAction
import sh.kettu.kit.model.SshAuditQuery
import sh.kettu.kit.model.SshAuditRecord
import sh.kettu.kit.model.SshAuthType
import sh.kettu.kit.model.SshCredentialMeta
import sh.kettu.kit.model.SshCredentialUpsertInput
import sh.kettu.kit.model.SshPortForward
import sh.kettu.kit.model.SshProbeResult
import sh.kettu.kit.model.SshProbeStatus
import sh.kettu.kit.model.SshServerTier
import sh.kettu.kit.model.SshServerUpsertInput
import sh.kettu.kit.model.SshTrustHostKeyEntry
import sh.kettu.kit.model.SshVaultFullSnapshot
import sh.kettu.kit.model.SshVaultServer
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Maximum size accepted when loading a local SSH private key file (matches desktop 64 KiB cap). */
internal const val SSH_KEY_FILE_MAX_BYTES: Int = 64 * 1024

private sealed class SshSubView {
    data object Root : SshSubView()
    data class ServerDetail(val serverId: String) : SshSubView()
    data object Credentials : SshSubView()
    data object AuditLog : SshSubView()
}

/**
 * Managed SSH Servers & host-key fingerprint verification screen (`g11-computers`).
 * Supports vault toggle, server CRUD, active leases & revocation, port forwards, shared credentials,
 * audit log & JSONL export, and explicit host-key fingerprint verification with replace confirmation.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SshServersScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var subView by remember(host.id) { mutableStateOf<SshSubView>(SshSubView.Root) }
    var snapshot by remember(host.id) { mutableStateOf<SshVaultFullSnapshot?>(null) }
    var leases by remember(host.id) { mutableStateOf<List<SshAccessLease>>(emptyList()) }
    var forwards by remember(host.id) { mutableStateOf<List<SshPortForward>>(emptyList()) }
    var probes by remember(host.id) { mutableStateOf<Map<String, SshProbeResult>>(emptyMap()) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var probing by remember(host.id) { mutableStateOf(false) }
    var busy by remember(host.id) { mutableStateOf(false) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var tierFilter by remember(host.id) { mutableStateOf("all") }

    var editingServer by remember { mutableStateOf<SshVaultServer?>(null) }
    var showAddServer by remember { mutableStateOf(false) }
    var verifyTarget by remember { mutableStateOf<SshProbeResult?>(null) }
    var confirmRevokeAll by remember { mutableStateOf(false) }

    suspend fun reload() {
        loading = snapshot == null
        error = null
        runCatchingActive {
            snapshot = host.client.sshVaultDetails()
            leases = runCatchingActive { host.client.listSshLeases() }.getOrDefault(emptyList())
            forwards = runCatchingActive { host.client.listSshForwards() }.getOrDefault(emptyList())
        }.onFailure { err ->
            error = err.message ?: KettuStrings.t("SSH Servers are not supported by this computer.")
        }
        loading = false
    }

    fun probeServers(ids: List<String>, openVerifyIfSingle: Boolean = false) {
        if (ids.isEmpty() || probing) return
        probing = true
        error = null
        scope.launch {
            runCatching { host.client.probeSshServers(ids) }
                .onSuccess { results ->
                    val next = probes.toMutableMap()
                    results.forEach { next[it.serverId] = it }
                    probes = next
                    if (openVerifyIfSingle && results.size == 1) {
                        verifyTarget = results.first()
                    }
                }
                .onFailure { error = it.message }
            probing = false
        }
    }

    LaunchedEffect(host.id, hostUi.linkVisual) {
        if (host.isOnline) reload() else loading = false
    }

    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val ev = HostAdminEvent.fromJson(obj)
            if (ev is HostAdminEvent.SshVaultChanged) {
                snapshot = ev.snapshot
            }
        }
    }

    // Handle sub-views with system Back
    when (val current = subView) {
        is SshSubView.ServerDetail -> {
            BackHandler { subView = SshSubView.Root }
            val srv = snapshot?.activeServers?.firstOrNull { it.id == current.serverId }
            SshServerDetailScreen(
                app = app,
                host = host,
                server = srv,
                allServers = snapshot?.activeServers.orEmpty(),
                credentials = snapshot?.activeCredentials.orEmpty(),
                probe = probes[current.serverId],
                leases = leases.filter { current.serverId in it.serverIds },
                probing = probing,
                onProbe = { probeServers(listOf(current.serverId), openVerifyIfSingle = true) },
                onVerifyProbe = { verifyTarget = it },
                onEdit = { if (srv != null) editingServer = srv },
                onDeleted = {
                    subView = SshSubView.Root
                    scope.launch { reload() }
                },
                onRevokeLease = { leaseId ->
                    scope.launch {
                        runCatching {
                            host.client.revokeSshLease(leaseId)
                            reload()
                        }.onFailure { error = it.message }
                    }
                },
                onBack = { subView = SshSubView.Root },
            )
        }

        SshSubView.Credentials -> {
            BackHandler { subView = SshSubView.Root }
            SshCredentialsSubPage(
                app = app,
                host = host,
                credentials = snapshot?.activeCredentials.orEmpty(),
                onChanged = { scope.launch { reload() } },
                onBack = { subView = SshSubView.Root },
            )
        }

        SshSubView.AuditLog -> {
            BackHandler { subView = SshSubView.Root }
            SshAuditLogSubPage(
                app = app,
                host = host,
                onBack = { subView = SshSubView.Root },
            )
        }

        SshSubView.Root -> {
            val snap = snapshot
            val activeServers = snap?.activeServers.orEmpty()
            val filteredServers = remember(activeServers, tierFilter) {
                when (tierFilter) {
                    "standard" -> activeServers.filter { it.tier == SshServerTier.STANDARD }
                    "production" -> activeServers.filter { it.tier == SshServerTier.PRODUCTION }
                    else -> activeServers
                }
            }
            val mismatchedProbes = remember(probes) {
                probes.values.filter { it.status == SshProbeStatus.MISMATCH }
            }
            val leasedServerIds = remember(leases) {
                leases.flatMap { it.serverIds }.toSet()
            }

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .background(colors.desk)
                    .navigationBarsPadding(),
            ) {
                HostPageTopBar(
                    title = KettuStrings.t("SSH servers"),
                    subtitle = hostUi.name,
                    subtitlePlatform = hostUi.platform,
                    onBack = onBack,
                    trailing = {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (probing) {
                                Box(modifier = Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                                    DotMatrix(size = 14.dp, color = colors.control)
                                }
                            } else if (activeServers.isNotEmpty()) {
                                HostTopBarIconButton(
                                    icon = KettuIcon.ShieldCheck,
                                    enabled = host.isOnline,
                                    onClick = { probeServers(activeServers.map { it.id }) },
                                    contentDescription = KettuStrings.t("Verify host keys"),
                                )
                            }
                            HostTopBarIconButton(
                                icon = KettuIcon.Plus,
                                enabled = host.isOnline,
                                onClick = { showAddServer = true },
                                contentDescription = KettuStrings.t("Add server"),
                            )
                        }
                    },
                )

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(16.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (!error.isNullOrBlank()) {
                        item { HostBanner(text = error!!, tone = "danger") }
                    }

                    // Prominent host-key mismatch alert
                    if (mismatchedProbes.isNotEmpty()) {
                        item(key = "ssh_mismatch_alert") {
                            val firstMismatch = mismatchedProbes.first()
                            HostBanner(
                                title = KettuStrings.t("Host key mismatch detected"),
                                text = KettuStrings.tf(
                                    "%@ returned a different SSH host key than pinned. Verify the fingerprint before trusting.",
                                    firstMismatch.alias.ifBlank { firstMismatch.host },
                                ),
                                icon = KettuIcon.Alert,
                                tone = "danger",
                                actionLabel = KettuStrings.t("Verify"),
                                onAction = { verifyTarget = firstMismatch },
                            )
                        }
                    }

                    if (loading && snap == null) {
                        item { HostLoadingCard(KettuStrings.t("Loading SSH servers…")) }
                    } else if (snap != null) {
                        // Vault master toggle
                        item(key = "ssh_vault_toggle") {
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Managed SSH"),
                                    subtitle = KettuStrings.t("Let agents request time-limited SSH leases with explicit approval"),
                                    checked = snap.enabled,
                                    enabled = !busy,
                                    onCheckedChange = { on ->
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                snapshot = host.client.setSshVaultEnabled(on)
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                                if (snap.plainTextSecrets) {
                                    Spacer(Modifier.height(8.dp))
                                    HostBanner(
                                        text = KettuStrings.t("System keychain unavailable on this host; SSH secrets are stored locally without OS encryption."),
                                        tone = "warn",
                                    )
                                }
                            }
                        }

                        // Active Leases
                        if (leases.isNotEmpty()) {
                            item(key = "ssh_leases") {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    KettuSectionHeader(
                                        title = KettuStrings.t("Active leases"),
                                        count = leases.size,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Revoke all"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        onClick = { confirmRevokeAll = true },
                                    )
                                }
                                Spacer(Modifier.height(4.dp))
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    leases.forEachIndexed { idx, lease ->
                                        if (idx > 0) HostCardDivider()
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text(
                                                    text = lease.serverAliases.joinToString(", ").ifBlank { lease.groupLabel ?: lease.id },
                                                    style = KettuType.rowTitle,
                                                    color = colors.ink,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                val meta = buildList {
                                                    if (lease.agentName.isNotBlank()) add(lease.agentName)
                                                    add(if (lease.level == SshAccessLevel.EXEC) KettuStrings.t("Read & exec") else KettuStrings.t("Read-only"))
                                                }.joinToString(" · ")
                                                Text(text = meta, style = KettuType.facts, color = colors.ink3)
                                            }
                                            KettuButton(
                                                text = KettuStrings.t("Revoke"),
                                                style = KettuButtonStyle.Danger,
                                                compact = true,
                                                onClick = {
                                                    scope.launch {
                                                        runCatching {
                                                            host.client.revokeSshLease(lease.id)
                                                            reload()
                                                        }.onFailure { error = it.message }
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // Active Port Forwards
                        if (forwards.isNotEmpty()) {
                            item(key = "ssh_forwards") {
                                KettuSectionHeader(title = KettuStrings.t("Active port forwards"), count = forwards.size)
                                Spacer(Modifier.height(4.dp))
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    forwards.forEachIndexed { idx, fwd ->
                                        if (idx > 0) HostCardDivider()
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text(text = fwd.serverAlias.ifBlank { fwd.serverId }, style = KettuType.rowTitle, color = colors.ink)
                                                Text(
                                                    text = "${fwd.remoteHost}:${fwd.remotePort} → ${fwd.localHost}:${fwd.localPort}",
                                                    style = KettuType.code,
                                                    color = colors.ink3,
                                                )
                                            }
                                            KettuButton(
                                                text = KettuStrings.t("Stop"),
                                                style = KettuButtonStyle.Danger,
                                                compact = true,
                                                onClick = {
                                                    scope.launch {
                                                        runCatching {
                                                            host.client.stopSshForward(id = fwd.id)
                                                            reload()
                                                        }.onFailure { error = it.message }
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // Servers list + Tier filter
                        item(key = "ssh_servers_list") {
                            KettuSectionHeader(title = KettuStrings.t("Servers"), count = activeServers.size)
                            Spacer(Modifier.height(6.dp))
                            if (activeServers.isNotEmpty()) {
                                KettuSegmentedControl(
                                    options = listOf(
                                        "all" to KettuStrings.t("All"),
                                        "standard" to KettuStrings.t("Standard"),
                                        "production" to KettuStrings.t("Production"),
                                    ),
                                    selected = tierFilter,
                                    onSelect = { tierFilter = it },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Spacer(Modifier.height(8.dp))
                            }
                            if (filteredServers.isEmpty()) {
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = KettuStrings.t("No SSH servers configured."),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                        KettuButton(
                                            text = KettuStrings.t("Add a server"),
                                            icon = KettuIcon.Plus,
                                            onClick = { showAddServer = true },
                                        )
                                    }
                                }
                            } else {
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    filteredServers.forEachIndexed { idx, srv ->
                                        if (idx > 0) HostCardDivider()
                                        val probe = probes[srv.id]
                                        val isLeased = srv.id in leasedServerIds
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { subView = SshSubView.ServerDetail(srv.id) }
                                                .padding(horizontal = 14.dp, vertical = 12.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .size(34.dp)
                                                    .clip(RoundedCornerShape(10.dp))
                                                    .background(colors.subtle),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                KettuIconView(icon = KettuIcon.Server, size = 18.dp, tint = colors.ink2)
                                            }
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Row(
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    Text(
                                                        text = srv.alias.ifBlank { srv.host },
                                                        style = KettuType.rowTitle,
                                                        color = colors.ink,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                        modifier = Modifier.weight(1f, fill = false),
                                                    )
                                                    if (srv.tier == SshServerTier.PRODUCTION) {
                                                        KettuTag(
                                                            text = KettuStrings.t("Prod"),
                                                            color = colors.dangerStrong,
                                                            background = colors.dangerTint,
                                                        )
                                                    }
                                                    if (isLeased) {
                                                        KettuTag(
                                                            text = KettuStrings.t("Leased"),
                                                            color = colors.att,
                                                            background = colors.attTint,
                                                        )
                                                    }
                                                }
                                                Text(
                                                    text = srv.endpoint,
                                                    style = KettuType.code.copy(fontSize = 12.5.sp),
                                                    color = colors.ink3,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                            HostKeyBadge(server = srv, probe = probe)
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                        }
                                    }
                                }
                            }
                        }

                        // Credentials & Audit log links
                        item(key = "ssh_vault_links") {
                            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                HostNavRow(
                                    title = KettuStrings.t("Credentials"),
                                    icon = KettuIcon.Key,
                                    value = snap.activeCredentials.size.toString(),
                                    onClick = { subView = SshSubView.Credentials },
                                )
                                HostCardDivider()
                                HostNavRow(
                                    title = KettuStrings.t("Audit log"),
                                    icon = KettuIcon.History,
                                    onClick = { subView = SshSubView.AuditLog },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // Add / Edit server bottom sheet
    if (showAddServer || editingServer != null) {
        SshServerEditorSheet(
            existing = editingServer,
            allServers = snapshot?.activeServers.orEmpty(),
            credentials = snapshot?.activeCredentials.orEmpty(),
            onSave = { input ->
                scope.launch {
                    runCatching {
                        host.client.upsertSshServer(input)
                        showAddServer = false
                        editingServer = null
                        app.showToast(KettuStrings.t("Server saved"))
                        reload()
                    }.onFailure { error = it.message }
                }
            },
            onDismiss = {
                showAddServer = false
                editingServer = null
            },
        )
    }

    // Host-key fingerprint verification sheet
    verifyTarget?.let { probe ->
        SshHostKeyVerifySheet(
            probe = probe,
            onTrust = { entry ->
                scope.launch {
                    runCatching {
                        snapshot = host.client.trustSshHostKeys(listOf(entry))
                        probes = probes + (entry.serverId to probe.copy(
                            status = SshProbeStatus.VERIFIED,
                            expectedAlgorithm = entry.algorithm,
                            expectedFingerprint = entry.fingerprint,
                        ))
                        verifyTarget = null
                        app.showToast(KettuStrings.t("Host key pinned"))
                    }.onFailure { error = it.message }
                }
            },
            onDismiss = { verifyTarget = null },
        )
    }

    if (confirmRevokeAll) {
        AlertDialog(
            onDismissRequest = { confirmRevokeAll = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Revoke all SSH leases?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("All active SSH sessions granted to agents on this computer will be terminated immediately."), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRevokeAll = false
                        scope.launch {
                            runCatching {
                                host.client.revokeSshLease(all = true)
                                app.showToast(KettuStrings.t("All leases revoked"))
                                reload()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Revoke all"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRevokeAll = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

@Composable
private fun HostKeyBadge(server: SshVaultServer, probe: SshProbeResult?) {
    val colors = Palette.colors
    when {
        probe?.status == SshProbeStatus.MISMATCH -> KettuTag(
            text = KettuStrings.t("Mismatch"),
            color = colors.dangerStrong,
            background = colors.dangerTint,
        )
        probe?.status == SshProbeStatus.NEW_FINGERPRINT -> KettuTag(
            text = KettuStrings.t("Verify"),
            color = colors.warning,
            background = colors.warningTint,
        )
        server.hostKey != null || probe?.status == SshProbeStatus.VERIFIED -> KettuTag(
            text = probe?.latencyMs?.let { "$it ms" } ?: KettuStrings.t("Verified"),
            color = colors.success,
            background = colors.successTint,
        )
        else -> KettuTag(
            text = KettuStrings.t("Unpinned"),
            color = colors.ink3,
            background = colors.subtle,
        )
    }
}

/** Detail page for a single managed SSH server including pinned host key & verification trigger. */
@Composable
fun SshServerDetailScreen(
    app: AppModel,
    host: HostModel,
    server: SshVaultServer?,
    allServers: List<SshVaultServer>,
    credentials: List<SshCredentialMeta>,
    probe: SshProbeResult?,
    leases: List<SshAccessLease>,
    probing: Boolean,
    onProbe: () -> Unit,
    onVerifyProbe: (SshProbeResult) -> Unit,
    onEdit: () -> Unit,
    onDeleted: () -> Unit,
    onRevokeLease: (String) -> Unit,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var confirmDelete by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = server?.alias?.ifBlank { server.host } ?: KettuStrings.t("Server"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = if (server != null) {
                {
                    HostTopBarIconButton(
                        icon = KettuIcon.Edit,
                        onClick = onEdit,
                        contentDescription = KettuStrings.t("Edit"),
                    )
                }
            } else null,
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }
            if (server == null) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(text = KettuStrings.t("This server was removed."), style = KettuType.body, color = colors.ink3)
                    }
                }
            } else {
                // Connection metadata
                item(key = "srv_meta") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val credName = credentials.firstOrNull { it.id == server.credentialId }?.name
                        val jumpName = allServers.firstOrNull { it.id == server.jumpServerId }?.alias
                        HostFactLine(KettuStrings.t("Endpoint"), server.endpoint, mono = true)
                        HostFactLine(
                            KettuStrings.t("Tier"),
                            if (server.tier == SshServerTier.PRODUCTION) KettuStrings.t("Production") else KettuStrings.t("Standard"),
                        )
                        HostFactLine(KettuStrings.t("Credential"), credName ?: KettuStrings.t("None (value)"))
                        if (!jumpName.isNullOrBlank()) {
                            HostFactLine(KettuStrings.t("Jump host"), jumpName)
                        }
                        if (server.groups.isNotEmpty()) {
                            HostFactLine(KettuStrings.t("Groups"), server.groups.joinToString(", "))
                        }
                        if (server.note.isNotBlank()) {
                            HostFactLine(KettuStrings.t("Note"), server.note)
                        }
                    }
                }

                // Pinned host key fingerprint card
                item(key = "srv_host_key") {
                    KettuSectionHeader(title = KettuStrings.t("Host key fingerprint"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        if (server.hostKey != null) {
                            val hk = server.hostKey!!
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(text = hk.algorithm, style = KettuType.rowTitle, color = colors.ink)
                                KettuTag(text = KettuStrings.t("Pinned"), color = colors.success, background = colors.successTint)
                            }
                            Spacer(Modifier.height(6.dp))
                            SelectionContainer {
                                Text(
                                    text = hk.fingerprint,
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.ink2,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(colors.codeBlock)
                                        .padding(10.dp),
                                )
                            }
                        } else {
                            Text(
                                text = KettuStrings.t("No host key pinned yet. Probe this server to inspect and pin its SHA256 fingerprint."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            KettuButton(
                                text = if (probing) KettuStrings.t("Probing…") else KettuStrings.t("Verify host key"),
                                icon = if (probing) null else KettuIcon.ShieldCheck,
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                enabled = !probing,
                                onClick = onProbe,
                            )
                            if (probing) DotMatrix(size = 14.dp, color = colors.control)
                            if (probe != null && (probe.status == SshProbeStatus.NEW_FINGERPRINT || probe.status == SshProbeStatus.MISMATCH)) {
                                KettuButton(
                                    text = KettuStrings.t("Review fingerprint"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = { onVerifyProbe(probe) },
                                )
                            }
                        }
                    }
                }

                // Active leases for this server
                if (leases.isNotEmpty()) {
                    item(key = "srv_leases") {
                        KettuSectionHeader(title = KettuStrings.t("Active leases"), count = leases.size)
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            leases.forEachIndexed { idx, lease ->
                                if (idx > 0) HostCardDivider()
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = lease.agentName.ifBlank { lease.sessionId }, style = KettuType.rowTitle, color = colors.ink)
                                        Text(
                                            text = if (lease.level == SshAccessLevel.EXEC) KettuStrings.t("Read & exec") else KettuStrings.t("Read-only"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    KettuButton(
                                        text = KettuStrings.t("Revoke"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        onClick = { onRevokeLease(lease.id) },
                                    )
                                }
                            }
                        }
                    }
                }

                // Delete server
                item(key = "srv_delete") {
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                        KettuButton(
                            text = KettuStrings.t("Delete server"),
                            icon = KettuIcon.Trash,
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = { confirmDelete = true },
                        )
                    }
                }
            }
        }
    }

    if (confirmDelete && server != null) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Delete %@?", server.alias.ifBlank { server.host }), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("This removes the server and its pinned host key from this computer."), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDelete = false
                        scope.launch {
                            runCatching {
                                host.client.deleteSshServers(listOf(server.id))
                                app.showToast(KettuStrings.t("Server deleted"))
                                onDeleted()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Delete"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

/**
 * Host-key fingerprint verification sheet comparing expected (pinned) vs received server fingerprint.
 * Requires explicit confirmation toggle before replacing a mismatched pinned host key.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SshHostKeyVerifySheet(
    probe: SshProbeResult,
    onTrust: (SshTrustHostKeyEntry) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var acknowledgeReplace by remember(probe.serverId, probe.fingerprint) { mutableStateOf(false) }
    val isMismatch = probe.status == SshProbeStatus.MISMATCH
    val canTrust = !probe.algorithm.isNullOrBlank() &&
        !probe.fingerprint.isNullOrBlank() &&
        (!isMismatch || acknowledgeReplace)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = when (probe.status) {
                    SshProbeStatus.VERIFIED -> KettuStrings.t("Host key verified")
                    SshProbeStatus.NEW_FINGERPRINT -> KettuStrings.t("Verify new host key")
                    SshProbeStatus.MISMATCH -> KettuStrings.t("Host key mismatch")
                    SshProbeStatus.ERROR -> KettuStrings.t("Probe failed")
                },
                style = KettuType.navTitle,
                color = if (isMismatch) colors.dangerStrong else colors.ink,
            )

            Text(
                text = "${probe.alias.ifBlank { probe.host }} (${probe.username}@${probe.host}:${probe.port})",
                style = KettuType.code.copy(fontSize = 12.5.sp),
                color = colors.ink2,
            )

            if (isMismatch) {
                HostBanner(
                    title = KettuStrings.t("Possible man-in-the-middle or rebuilt server"),
                    text = KettuStrings.t("The remote server presented a different host key than previously pinned. Only replace the pinned key if you intentionally reinstalled or re-keyed this server."),
                    icon = KettuIcon.Alert,
                    tone = "danger",
                )
            }

            if (probe.status == SshProbeStatus.ERROR) {
                HostBanner(
                    text = probe.error ?: KettuStrings.t("Could not connect to server to inspect host key."),
                    tone = "danger",
                )
            }

            if (!probe.expectedFingerprint.isNullOrBlank()) {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Text(text = KettuStrings.t("Expected (pinned)"), style = KettuType.section, color = colors.ink3)
                    Spacer(Modifier.height(4.dp))
                    Text(text = probe.expectedAlgorithm.orEmpty(), style = KettuType.facts, color = colors.ink2)
                    SelectionContainer {
                        Text(
                            text = probe.expectedFingerprint!!,
                            style = KettuType.code.copy(fontSize = 12.sp),
                            color = colors.ink,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 4.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.codeBlock)
                                .padding(10.dp),
                        )
                    }
                }
            }

            if (!probe.fingerprint.isNullOrBlank()) {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(text = KettuStrings.t("Received from server"), style = KettuType.section, color = colors.ink3)
                        probe.latencyMs?.let { ms ->
                            KettuTag(text = "$ms ms", color = colors.ink2, background = colors.subtle)
                        }
                    }
                    Spacer(Modifier.height(4.dp))
                    Text(text = probe.algorithm.orEmpty(), style = KettuType.facts, color = colors.ink2)
                    SelectionContainer {
                        Text(
                            text = probe.fingerprint!!,
                            style = KettuType.code.copy(fontSize = 12.sp),
                            color = if (isMismatch) colors.dangerStrong else colors.ink,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 4.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.codeBlock)
                                .padding(10.dp),
                        )
                    }
                }
            }

            if (isMismatch) {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    HostSwitchRow(
                        title = KettuStrings.t("Replace pinned host key"),
                        subtitle = KettuStrings.t("I verified this fingerprint out-of-band and want to overwrite the saved key"),
                        checked = acknowledgeReplace,
                        onCheckedChange = { acknowledgeReplace = it },
                    )
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                KettuButton(
                    text = KettuStrings.t("Close"),
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    onClick = onDismiss,
                )
                if (probe.status == SshProbeStatus.NEW_FINGERPRINT || probe.status == SshProbeStatus.MISMATCH) {
                    KettuButton(
                        text = if (isMismatch) KettuStrings.t("Replace & trust") else KettuStrings.t("Trust & pin"),
                        style = if (isMismatch) KettuButtonStyle.Danger else KettuButtonStyle.Primary,
                        enabled = canTrust,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            onTrust(
                                SshTrustHostKeyEntry(
                                    serverId = probe.serverId,
                                    algorithm = probe.algorithm!!,
                                    fingerprint = probe.fingerprint!!,
                                ),
                            )
                        },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SshServerEditorSheet(
    existing: SshVaultServer?,
    allServers: List<SshVaultServer>,
    credentials: List<SshCredentialMeta>,
    onSave: (SshServerUpsertInput) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var alias by remember(existing) { mutableStateOf(existing?.alias.orEmpty()) }
    var hostAddr by remember(existing) { mutableStateOf(existing?.host.orEmpty()) }
    var port by remember(existing) { mutableStateOf((existing?.port ?: 22).toString()) }
    var username by remember(existing) { mutableStateOf(existing?.username.orEmpty()) }
    var groups by remember(existing) { mutableStateOf(existing?.groups?.joinToString(", ").orEmpty()) }
    var note by remember(existing) { mutableStateOf(existing?.note.orEmpty()) }
    var tier by remember(existing) { mutableStateOf(existing?.tier ?: SshServerTier.STANDARD) }
    var credentialId by remember(existing) { mutableStateOf(existing?.credentialId) }
    var jumpServerId by remember(existing) { mutableStateOf(existing?.jumpServerId) }

    val valid = alias.trim().isNotEmpty() && hostAddr.trim().isNotEmpty() && username.trim().isNotEmpty() &&
        (port.toIntOrNull() in 1..65535)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = if (existing == null) KettuStrings.t("Add SSH server") else KettuStrings.t("Edit SSH server"),
                style = KettuType.navTitle,
                color = colors.ink,
            )
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    HostTextField(value = alias, onValueChange = { alias = it }, placeholder = KettuStrings.t("Alias (e.g. prod-api-1)"))
                    HostTextField(value = hostAddr, onValueChange = { hostAddr = it }, placeholder = KettuStrings.t("Host or IP"), mono = true)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        HostTextField(
                            value = username,
                            onValueChange = { username = it },
                            placeholder = KettuStrings.t("Username"),
                            mono = true,
                            modifier = Modifier.weight(1.4f),
                        )
                        HostTextField(
                            value = port,
                            onValueChange = { port = it.filter(Char::isDigit).take(5) },
                            placeholder = "22",
                            mono = true,
                            modifier = Modifier.weight(0.6f),
                        )
                    }
                    KettuSegmentedControl(
                        options = listOf(
                            SshServerTier.STANDARD to KettuStrings.t("Standard"),
                            SshServerTier.PRODUCTION to KettuStrings.t("Production"),
                        ),
                        selected = tier,
                        onSelect = { tier = it },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    HostTextField(value = groups, onValueChange = { groups = it }, placeholder = KettuStrings.t("Groups (comma separated)"))
                    HostTextField(value = note, onValueChange = { note = it }, placeholder = KettuStrings.t("Note (optional)"))
                }
            }

            if (credentials.isNotEmpty()) {
                Text(text = KettuStrings.t("Credential"), style = KettuType.section, color = colors.ink3)
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val options: List<Pair<String?, String>> = listOf(null to KettuStrings.t("None (value)")) +
                        credentials.map { it.id to it.name }
                    options.forEach { (id, label) ->
                        val picked = credentialId == id
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (picked) colors.primaryBg else colors.card)
                                .border(0.5.dp, if (picked) colors.control else colors.line, RoundedCornerShape(9.dp))
                                .clickable { credentialId = id }
                                .padding(horizontal = 11.dp, vertical = 7.dp),
                        ) {
                            Text(text = label, style = KettuType.buttonSmall, color = if (picked) colors.primaryInk else colors.ink2)
                        }
                    }
                }
            }

            val jumpCandidates = allServers.filter { it.id != existing?.id }
            if (jumpCandidates.isNotEmpty()) {
                Text(text = KettuStrings.t("Jump host (optional)"), style = KettuType.section, color = colors.ink3)
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val options: List<Pair<String?, String>> = listOf(null to KettuStrings.t("Direct")) +
                        jumpCandidates.map { it.id to it.alias.ifBlank { it.host } }
                    options.forEach { (id, label) ->
                        val picked = jumpServerId == id
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (picked) colors.primaryBg else colors.card)
                                .border(0.5.dp, if (picked) colors.control else colors.line, RoundedCornerShape(9.dp))
                                .clickable { jumpServerId = id }
                                .padding(horizontal = 11.dp, vertical = 7.dp),
                        ) {
                            Text(text = label, style = KettuType.buttonSmall, color = if (picked) colors.primaryInk else colors.ink2)
                        }
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    onClick = onDismiss,
                )
                KettuButton(
                    text = KettuStrings.t("Save"),
                    enabled = valid,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        onSave(
                            SshServerUpsertInput(
                                id = existing?.id,
                                alias = alias.trim(),
                                host = hostAddr.trim(),
                                port = port.toIntOrNull() ?: 22,
                                username = username.trim(),
                                groups = groups.split(',').map { it.trim() }.filter { it.isNotEmpty() },
                                tier = tier,
                                note = note.trim(),
                                jumpServerId = jumpServerId,
                                credentialId = credentialId,
                            ),
                        )
                    },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SshCredentialsSubPage(
    app: AppModel,
    host: HostModel,
    credentials: List<SshCredentialMeta>,
    onChanged: () -> Unit,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    var showEditor by remember { mutableStateOf(false) }
    var editingCred by remember { mutableStateOf<SshCredentialMeta?>(null) }
    var confirmDelete by remember { mutableStateOf<SshCredentialMeta?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("SSH credentials"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Plus,
                    onClick = {
                        editingCred = null
                        showEditor = true
                    },
                    contentDescription = KettuStrings.t("Add credential"),
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }
            if (credentials.isEmpty()) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = KettuStrings.t("No shared SSH credentials yet."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        credentials.forEachIndexed { idx, cred ->
                            if (idx > 0) HostCardDivider()
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        editingCred = cred
                                        showEditor = true
                                    }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Key, size = 18.dp, tint = colors.ink2)
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(text = cred.name.ifBlank { cred.id }, style = KettuType.rowTitle, color = colors.ink)
                                    val detail = buildList {
                                        add(authTypeLabel(cred.authType))
                                        cred.keyAlgorithm?.let { add(it) }
                                        cred.keyFilePath?.let { add(it) }
                                        cred.keyFingerprint?.let { add(it.take(22)) }
                                    }.joinToString(" · ")
                                    Text(
                                        text = detail,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                KettuButton(
                                    text = KettuStrings.t("Delete"),
                                    style = KettuButtonStyle.Ghost,
                                    compact = true,
                                    onClick = { confirmDelete = cred },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showEditor) {
        var name by remember(editingCred) { mutableStateOf(editingCred?.name.orEmpty()) }
        var authType by remember(editingCred) { mutableStateOf(editingCred?.authType ?: SshAuthType.MANAGED_KEY) }
        var privateKey by remember(editingCred) { mutableStateOf("") }
        var passphrase by remember(editingCred) { mutableStateOf("") }
        var password by remember(editingCred) { mutableStateOf("") }
        var keyFilePath by remember(editingCred) { mutableStateOf(editingCred?.keyFilePath.orEmpty()) }
        var agentProvider by remember(editingCred) { mutableStateOf(editingCred?.agentProvider ?: SshAgentProvider.SYSTEM) }
        var socketPath by remember(editingCred) { mutableStateOf(editingCred?.agentSocketPath.orEmpty()) }

        val keyFilePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri != null) {
                scope.launch {
                    val readResult = withContext(Dispatchers.IO) {
                        readPickedUriBounded(
                            context = context,
                            uri = uri,
                            maxBytes = SSH_KEY_FILE_MAX_BYTES,
                            fallbackName = "id_key",
                        )
                    }
                    when (readResult) {
                        is BoundedFileRead.Ok -> {
                            val text = readResult.bytes.toString(Charsets.UTF_8)
                            if (text.isNotBlank()) privateKey = text
                        }
                        is BoundedFileRead.TooLarge -> {
                            app.showToast(KettuStrings.t("File is too large"))
                        }
                        is BoundedFileRead.Unreadable -> {
                            app.showToast(KettuStrings.t("Failed to read selected file"))
                        }
                    }
                }
            }
        }

        ModalBottomSheet(
            onDismissRequest = { showEditor = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.desk,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 22.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = if (editingCred == null) KettuStrings.t("Add credential") else KettuStrings.t("Update credential"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        HostTextField(value = name, onValueChange = { name = it }, placeholder = KettuStrings.t("Credential name"))
                        Row(
                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            SshAuthType.entries.forEach { t ->
                                val picked = authType == t
                                Box(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(if (picked) colors.primaryBg else colors.subtle)
                                        .border(0.5.dp, if (picked) colors.control else colors.line, RoundedCornerShape(8.dp))
                                        .clickable { authType = t }
                                        .padding(horizontal = 10.dp, vertical = 6.dp),
                                ) {
                                    Text(text = authTypeLabel(t), style = KettuType.buttonSmall, color = if (picked) colors.primaryInk else colors.ink2)
                                }
                            }
                        }

                        when (authType) {
                            SshAuthType.MANAGED_KEY -> {
                                HostTextField(
                                    value = privateKey,
                                    onValueChange = { privateKey = it },
                                    placeholder = KettuStrings.t("Paste private key (PEM / OpenSSH)"),
                                    mono = true,
                                    secret = true,
                                )
                                KettuButton(
                                    text = KettuStrings.t("Load key file…"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = { keyFilePicker.launch(arrayOf("*/*")) },
                                )
                                HostTextField(
                                    value = passphrase,
                                    onValueChange = { passphrase = it },
                                    placeholder = KettuStrings.t("Passphrase (optional)"),
                                    secret = true,
                                )
                            }
                            SshAuthType.MANAGED_PASSWORD -> {
                                HostTextField(
                                    value = password,
                                    onValueChange = { password = it },
                                    placeholder = KettuStrings.t("SSH password"),
                                    secret = true,
                                )
                            }
                            SshAuthType.KEY_FILE -> {
                                HostTextField(
                                    value = keyFilePath,
                                    onValueChange = { keyFilePath = it },
                                    placeholder = "~/.ssh/id_ed25519",
                                    mono = true,
                                )
                                HostTextField(
                                    value = passphrase,
                                    onValueChange = { passphrase = it },
                                    placeholder = KettuStrings.t("Passphrase (optional)"),
                                    secret = true,
                                )
                            }
                            SshAuthType.SSH_AGENT -> {
                                KettuSegmentedControl(
                                    options = listOf(
                                        SshAgentProvider.SYSTEM to KettuStrings.t("System"),
                                        SshAgentProvider.ONE_PASSWORD to "1Password",
                                        SshAgentProvider.CUSTOM to KettuStrings.t("Custom"),
                                    ),
                                    selected = agentProvider,
                                    onSelect = { agentProvider = it },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                if (agentProvider == SshAgentProvider.CUSTOM) {
                                    HostTextField(
                                        value = socketPath,
                                        onValueChange = { socketPath = it },
                                        placeholder = KettuStrings.t("Agent socket path"),
                                        mono = true,
                                    )
                                }
                            }
                        }
                    }
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    KettuButton(text = KettuStrings.t("Cancel"), style = KettuButtonStyle.Subtle, modifier = Modifier.weight(1f), onClick = { showEditor = false })
                    KettuButton(
                        text = KettuStrings.t("Save"),
                        enabled = name.trim().isNotEmpty(),
                        modifier = Modifier.weight(1f),
                        onClick = {
                            scope.launch {
                                runCatching {
                                    host.client.upsertSshCredential(
                                        SshCredentialUpsertInput(
                                            id = editingCred?.id,
                                            name = name.trim(),
                                            authType = authType,
                                            privateKey = privateKey.trim().ifEmpty { null },
                                            passphrase = passphrase.trim().ifEmpty { null },
                                            password = password.ifEmpty { null },
                                            keyFilePath = keyFilePath.trim().ifEmpty { null },
                                            agentProvider = if (authType == SshAuthType.SSH_AGENT) agentProvider else null,
                                            agentSocketPath = socketPath.trim().ifEmpty { null },
                                        ),
                                    )
                                    showEditor = false
                                    app.showToast(KettuStrings.t("Credential saved"))
                                    onChanged()
                                }.onFailure { error = it.message }
                            }
                        },
                    )
                }
            }
        }
    }

    confirmDelete?.let { cred ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Delete %@?", cred.name), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("Servers referencing this credential will need another credential assigned."), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDelete = null
                        scope.launch {
                            runCatching {
                                host.client.deleteSshCredential(cred.id)
                                app.showToast(KettuStrings.t("Credential deleted"))
                                onChanged()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Delete"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = null }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

@Composable
private fun SshAuditLogSubPage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    var records by remember(host.id) { mutableStateOf<List<SshAuditRecord>>(emptyList()) }
    var search by remember { mutableStateOf("") }
    var actionFilter by remember { mutableStateOf<SshAuditAction?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            records = host.client.querySshAudit(
                SshAuditQuery(
                    action = actionFilter,
                    query = search.trim().ifEmpty { null },
                    limit = 200,
                ),
            )
        }.onFailure { error = it.message }
        loading = false
    }

    LaunchedEffect(host.id, actionFilter) { reload() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("SSH audit log"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Share,
                    onClick = {
                        scope.launch {
                            runCatching {
                                val jsonl = host.client.exportSshAudit()
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_SUBJECT, "Kettu SSH Audit (${hostUi.name})")
                                    putExtra(Intent.EXTRA_TEXT, jsonl)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                context.startActivity(Intent.createChooser(intent, KettuStrings.t("Export audit log")))
                            }.onFailure { error = it.message }
                        }
                    },
                    contentDescription = KettuStrings.t("Export"),
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(key = "audit_controls") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        HostTextField(
                            value = search,
                            onValueChange = { search = it },
                            placeholder = KettuStrings.t("Search command, server, or path…"),
                            modifier = Modifier.weight(1f),
                        )
                        KettuButton(
                            text = KettuStrings.t("Filter"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            onClick = { scope.launch { reload() } },
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        val chips: List<Pair<SshAuditAction?, String>> = listOf(null to KettuStrings.t("All")) +
                            SshAuditAction.entries.map { it to auditActionLabel(it) }
                        chips.forEach { (act, label) ->
                            val picked = actionFilter == act
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(if (picked) colors.primaryBg else colors.card)
                                    .border(0.5.dp, if (picked) colors.control else colors.line, RoundedCornerShape(999.dp))
                                    .clickable { actionFilter = act }
                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                            ) {
                                Text(text = label, style = KettuType.tag, color = if (picked) colors.primaryInk else colors.ink2)
                            }
                        }
                    }
                }
            }

            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading) {
                item { HostLoadingCard(KettuStrings.t("Loading audit log…")) }
            } else if (records.isEmpty()) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(text = KettuStrings.t("No SSH activity recorded."), style = KettuType.facts, color = colors.ink3)
                    }
                }
            } else {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        val fmt = remember { SimpleDateFormat("MMM d HH:mm", Locale.getDefault()) }
                        records.forEachIndexed { idx, rec ->
                            if (idx > 0) HostCardDivider()
                            Column(
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                        KettuTag(
                                            text = auditActionLabel(rec.action),
                                            color = if (rec.ok) colors.primaryInk else colors.dangerStrong,
                                            background = if (rec.ok) colors.primaryBg else colors.dangerTint,
                                        )
                                        Text(
                                            text = rec.servers.joinToString(", "),
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Text(
                                        text = fmt.format(Date(rec.timestamp.toLong())),
                                        style = KettuType.tag.tabular,
                                        color = colors.ink3,
                                    )
                                }
                                val detail = rec.command ?: rec.path ?: rec.summary
                                if (detail.isNotBlank()) {
                                    Text(
                                        text = detail,
                                        style = KettuType.code.copy(fontSize = 12.sp),
                                        color = colors.ink2,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HostFactLine(label: String, value: String, mono: Boolean = false) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text = label, style = KettuType.facts, color = colors.ink3)
        Text(
            text = value,
            style = if (mono) KettuType.code.copy(fontSize = 13.sp) else KettuType.facts,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private fun authTypeLabel(type: SshAuthType): String = when (type) {
    SshAuthType.MANAGED_KEY -> KettuStrings.t("Private key")
    SshAuthType.MANAGED_PASSWORD -> KettuStrings.t("Password")
    SshAuthType.KEY_FILE -> KettuStrings.t("Key file")
    SshAuthType.SSH_AGENT -> KettuStrings.t("SSH agent")
}

private fun auditActionLabel(action: SshAuditAction): String = when (action) {
    SshAuditAction.GRANT -> KettuStrings.t("Grant")
    SshAuditAction.REVOKE -> KettuStrings.t("Revoke")
    SshAuditAction.READ_FILE -> KettuStrings.t("Read file")
    SshAuditAction.EXEC -> KettuStrings.t("Exec")
    SshAuditAction.LIST_PORTS -> KettuStrings.t("Ports")
    SshAuditAction.PORT_FORWARD -> KettuStrings.t("Forward")
    SshAuditAction.BLOCKED -> KettuStrings.t("Blocked")
}
