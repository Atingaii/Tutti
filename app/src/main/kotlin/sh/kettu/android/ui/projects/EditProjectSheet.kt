package cn.sparkon.tutti.ui.projects

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import java.util.concurrent.atomic.AtomicBoolean
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuRaise
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.ProjectIconPickerSheet
import cn.sparkon.tutti.ui.common.kettuRaised
import sh.kettu.kit.core.str
import sh.kettu.kit.model.FieldPatch
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectRepository

/** Normalized `projects.update` payload produced by [EditProjectSheet]. */
internal data class EditProjectPatch(
    val name: FieldPatch<String?>,
    val folders: List<String>,
    val icon: FieldPatch<ProjectIcon?>,
    val ignoreRepositories: List<String>?,
)

/**
 * Pure diff/patch helpers for [EditProjectSheet] (unit-tested directly on JVM).
 * Sends `FieldPatch.Unchanged` for `icon` whenever the draft matches the project's current icon
 * (via [ProjectIcon.equalsNormalized]) so editing name, folders, or ignored repositories never
 * overwrites a desktop `kind: "image"` icon or re-uploads inline base64 `dataUrl` payloads.
 */
internal object EditProjectPatchLogic {
    fun hasChanges(
        initialName: String,
        draftName: String,
        initialIcon: ProjectIcon?,
        draftIcon: ProjectIcon?,
        iconEdited: Boolean,
        initialFolders: List<String>,
        draftFolders: List<String>,
        initialIgnored: List<String>,
        draftIgnored: List<String>,
    ): Boolean {
        val iconChanged = iconEdited && !ProjectIcon.equalsNormalized(initialIcon, draftIcon)
        return draftName.trim() != initialName ||
            iconChanged ||
            draftFolders != initialFolders ||
            draftIgnored != initialIgnored
    }

    fun buildPatch(
        initialIcon: ProjectIcon?,
        draftIcon: ProjectIcon?,
        iconEdited: Boolean,
        draftName: String,
        draftFolders: List<String>,
        initialIgnored: List<String>,
        draftIgnored: List<String>,
    ): EditProjectPatch {
        val trimmed = draftName.trim()
        val ignoredChanged = draftIgnored != initialIgnored
        val iconPatch: FieldPatch<ProjectIcon?> =
            if (!iconEdited || ProjectIcon.equalsNormalized(initialIcon, draftIcon)) {
                FieldPatch.Unchanged
            } else {
                FieldPatch.Set(draftIcon)
            }
        return EditProjectPatch(
            name = FieldPatch.Set(trimmed.ifEmpty { null }),
            folders = draftFolders,
            icon = iconPatch,
            ignoreRepositories = if (ignoredChanged || draftIgnored.isNotEmpty()) draftIgnored else null,
        )
    }
}

/**
 * Desktop & iOS parity Edit project sheet (`g1-shell-edit-project` / `EditProjectSheet.swift`):
 * - Tappable project icon picker + Display name input (blank uses folder basename).
 * - Repositories & folders card: Primary root badge, discovered child repos with Ignore,
 *   manually added folders with Remove (`×`), Rescan action, and Add folder via
 *   [ProjectFolderBrowserSheet] (supporting New folder creation).
 * - Ignored repositories section with Restore action.
 * - Remove project confirmation at the bottom.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditProjectSheet(
    host: HostModel,
    project: Project,
    onDismiss: () -> Unit,
    isParentPageStillShowing: (() -> Boolean)? = null,
    onRemoved: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetActive = remember { AtomicBoolean(true) }
    DisposableEffect(Unit) {
        onDispose { sheetActive.set(false) }
    }
    val hostState by host.state.collectAsState()
    val liveProject = remember(hostState.projects, project) {
        hostState.projects.firstOrNull { it.path == project.path } ?: project
    }
    val online = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val folderName = remember(project.path) { ProjectRpcActions.folderName(project.path) }

    val initialName = remember(project.path) {
        if (project.customName == true) project.name else ""
    }
    val initialFolders = remember(project.path) {
        project.folders?.takeIf { it.isNotEmpty() } ?: listOf(project.path)
    }

    var displayName by remember(project.path) { mutableStateOf(initialName) }
    var iconEdited by remember(project.path) { mutableStateOf(false) }
    var draftIcon by remember(project.path) { mutableStateOf<ProjectIcon?>(project.icon) }
    var draftFolders by remember(project.path) { mutableStateOf(initialFolders) }
    var draftIgnored by remember(project.path) { mutableStateOf<List<String>>(emptyList()) }
    var initialIgnored by remember(project.path) { mutableStateOf<List<String>>(emptyList()) }
    var repositories by remember(project.path) { mutableStateOf(project.repositories.orEmpty()) }
    val effectiveIcon = if (iconEdited) draftIcon else liveProject.icon

    var pickingIcon by remember { mutableStateOf(false) }
    var addingFolder by remember { mutableStateOf(false) }
    var askingRemove by remember { mutableStateOf(false) }
    var rescanning by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    // Fetch raw `projects.list` once to read `ignoreRepositories` if the host reports it.
    LaunchedEffect(host.id, project.path, online) {
        if (!online) return@LaunchedEffect
        val rawList = runCatching { host.client.channel.request("projects.list") }.getOrNull() as? JsonArray
            ?: return@LaunchedEffect
        val match = rawList.firstOrNull { el ->
            val obj = el as? JsonObject ?: return@firstOrNull false
            obj.str("path") == project.path
        } as? JsonObject ?: return@LaunchedEffect
        val ignoredArr = match["ignoreRepositories"] as? JsonArray ?: return@LaunchedEffect
        val parsed = ignoredArr.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
        initialIgnored = parsed
        draftIgnored = parsed
    }

    val isPrimaryRepo = remember(repositories, liveProject) {
        repositories.firstOrNull { ProjectRpcActions.samePath(it.path, project.path) }?.git
            ?: liveProject.isRepository
    }

    val hasChanges = remember(
        displayName,
        effectiveIcon,
        iconEdited,
        draftFolders,
        draftIgnored,
        initialName,
        initialFolders,
        initialIgnored,
        liveProject.icon,
    ) {
        EditProjectPatchLogic.hasChanges(
            initialName = initialName,
            draftName = displayName,
            initialIcon = liveProject.icon,
            draftIcon = effectiveIcon,
            iconEdited = iconEdited,
            initialFolders = initialFolders,
            draftFolders = draftFolders,
            initialIgnored = initialIgnored,
            draftIgnored = draftIgnored,
        )
    }

    fun ignoreKey(rel: String): String = rel.trim().replace('\\', '/').trim('/')

    val visibleDiscovered = remember(repositories, draftIgnored, project.path) {
        val excluded = draftIgnored.mapTo(HashSet()) { ignoreKey(it) }
        repositories.mapNotNull { repo ->
            if (repo.source != "discovered") return@mapNotNull null
            val rel = ProjectRpcActions.relativeRepoPath(project.path, repo.path) ?: return@mapNotNull null
            if (ignoreKey(rel) in excluded) return@mapNotNull null
            repo to rel
        }
    }
    val addedFolders = remember(draftFolders) {
        if (draftFolders.size > 1) draftFolders.drop(1) else emptyList()
    }

    fun save() {
        if (!online || saving || !hasChanges) return
        saving = true
        errorMessage = null
        val patch = EditProjectPatchLogic.buildPatch(
            initialIcon = liveProject.icon,
            draftIcon = effectiveIcon,
            iconEdited = iconEdited,
            draftName = displayName,
            draftFolders = draftFolders,
            initialIgnored = initialIgnored,
            draftIgnored = draftIgnored,
        )
        scope.launch {
            ProjectRpcActions.updateProjectFull(
                host = host,
                path = project.path,
                name = patch.name,
                folders = patch.folders,
                icon = patch.icon,
                ignoreRepositories = patch.ignoreRepositories,
            ).onSuccess {
                saving = false
                onDismiss()
            }.onFailure { err ->
                saving = false
                errorMessage = err.message ?: KettuStrings.t("Couldn't update project")
            }
        }
    }

    fun rescan() {
        if (!online || rescanning || saving) return
        rescanning = true
        errorMessage = null
        scope.launch {
            ProjectRpcActions.rescanProject(host, project.path)
                .onSuccess { updated ->
                    repositories = updated.repositories.orEmpty()
                    rescanning = false
                }
                .onFailure { err ->
                    rescanning = false
                    errorMessage = err.message ?: KettuStrings.t("Couldn't rescan repositories")
                }
        }
    }

    fun appendFolder(pickedPath: String) {
        if (draftFolders.any { ProjectRpcActions.samePath(it, pickedPath) }) {
            throw IllegalStateException(KettuStrings.t("This folder is already in this project."))
        }
        for (other in hostState.projects) {
            if (ProjectRpcActions.samePath(other.path, project.path)) continue
            val otherFolders = other.folders?.takeIf { it.isNotEmpty() } ?: listOf(other.path)
            if (otherFolders.any { ProjectRpcActions.samePath(it, pickedPath) }) {
                throw IllegalStateException(
                    KettuStrings.tf("This folder already belongs to \"%@\".", other.name),
                )
            }
        }
        draftFolders = draftFolders + pickedPath
    }

    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { !saving },
    )

    ModalBottomSheet(
        onDismissRequest = { if (!saving) onDismiss() },
        sheetState = sheetState,
        containerColor = colors.desk,
        dragHandle = null,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 680.dp)
                .imePadding()
                .navigationBarsPadding(),
        ) {
            // Top bar: Close | Edit project + host/folder subtitle | Save
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            ) {
                val closeLabel = KettuStrings.t("Close")
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .size(32.dp)
                        .semantics {
                            contentDescription = closeLabel
                            role = Role.Button
                        }
                        .clip(CircleShape)
                        .background(if (colors.isDark) colors.subtle else colors.card)
                        .clickable(enabled = !saving, onClickLabel = closeLabel, role = Role.Button, onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink2)
                }

                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .padding(horizontal = 64.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Edit project"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp),
                        color = colors.ink,
                        maxLines = 1,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        HostSystemIcon(system = hostState.platform, size = 11.dp, tint = colors.ink3)
                        Text(
                            text = "${hostState.name} · $folderName",
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                val canSave = online && !saving && hasChanges
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(enabled = canSave, onClick = ::save)
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (saving) {
                        DotMatrix(size = 14.dp, color = colors.control, animated = true)
                    } else {
                        Text(
                            text = KettuStrings.t("Save"),
                            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
                            color = if (canSave) colors.control else colors.disabled,
                        )
                    }
                }
            }

            Column(
                modifier = Modifier
                    .weight(1f, fill = false)
                    .fillMaxWidth()
                    .sheetProtectedBody()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                if (!errorMessage.isNullOrBlank()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.dangerTint)
                            .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(12.dp))
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.dangerStrong)
                        SelectionContainer(modifier = Modifier.weight(1f)) {
                            Text(text = errorMessage!!, style = KettuType.facts, color = colors.dangerStrong)
                        }
                    }
                }

                // 1. Icon & Display name section
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        // Tappable 62dp icon tile with edit badge
                        Box(
                            modifier = Modifier
                                .size(62.dp)
                                .clickable(enabled = online && !saving) { pickingIcon = true },
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(62.dp)
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(colors.card)
                                    .border(0.5.dp, colors.line, RoundedCornerShape(16.dp)),
                                contentAlignment = Alignment.Center,
                            ) {
                                ProjectIconMark(
                                    icon = effectiveIcon,
                                    size = 28.dp,
                                    imageSize = 44.dp,
                                    isRepository = isPrimaryRepo,
                                )
                            }
                            Box(
                                modifier = Modifier
                                    .align(Alignment.BottomEnd)
                                    .offset(x = 4.dp, y = 4.dp)
                                    .size(22.dp)
                                    .kettuRaised(
                                        raise = KettuRaise.Card,
                                        shape = CircleShape,
                                        fill = colors.card,
                                        borderColor = colors.line,
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Edit, size = 11.dp, tint = colors.ink2)
                            }
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Display name"),
                                style = KettuType.tag.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink3,
                            )
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(44.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.card)
                                    .border(0.8.dp, colors.lineStrong, RoundedCornerShape(12.dp))
                                    .padding(horizontal = 12.dp),
                                contentAlignment = Alignment.CenterStart,
                            ) {
                                if (displayName.isEmpty()) {
                                    Text(
                                        text = folderName,
                                        style = KettuType.body,
                                        color = colors.faint,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                BasicTextField(
                                    value = displayName,
                                    onValueChange = { displayName = it },
                                    singleLine = true,
                                    textStyle = KettuType.body.copy(color = colors.ink),
                                    cursorBrush = SolidColor(colors.control),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }
                    }

                    Text(
                        text = KettuStrings.tf(
                            "Leave blank to use the folder name (%@). Tap the icon to change it.",
                            folderName,
                        ),
                        style = KettuType.tag.copy(fontSize = 12.5.sp),
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }

                // 2. Repositories & folders section
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = KettuStrings.t("Repositories & folders"),
                            style = KettuType.section,
                            color = colors.ink3,
                            modifier = Modifier.weight(1f),
                        )
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable(enabled = online && !rescanning && !saving, onClick = ::rescan)
                                .alpha(if (online && !saving) 1f else 0.45f)
                                .padding(horizontal = 6.dp, vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            if (rescanning) {
                                DotMatrix(size = 11.dp, color = colors.primaryInk, animated = true)
                            } else {
                                KettuIconView(icon = KettuIcon.Refresh, size = 13.dp, tint = colors.primaryInk)
                            }
                            Text(
                                text = KettuStrings.t("Rescan"),
                                style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                            )
                        }
                    }

                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 16.dp,
                        borderColor = colors.line,
                        padding = PaddingValues(0.dp),
                    ) {
                        // Primary root row
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 56.dp)
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                ProjectIconMark(icon = null, size = 20.dp, isRepository = isPrimaryRepo)
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = folderName,
                                    style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = ProjectRpcActions.shortDisplayPath(project.path),
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(colors.subtle)
                                    .border(0.5.dp, colors.line, RoundedCornerShape(8.dp))
                                    .padding(horizontal = 9.dp, vertical = 4.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Primary root"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink2,
                                )
                            }
                        }

                        // Discovered child repos
                        visibleDiscovered.forEach { (repo, relPath) ->
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = colors.line,
                                modifier = Modifier.padding(start = 50.dp),
                            )
                            DiscoveredRepoRow(
                                repo = repo,
                                relativePath = relPath,
                                onIgnore = {
                                    if (draftIgnored.none { ignoreKey(it) == ignoreKey(relPath) }) {
                                        draftIgnored = draftIgnored + relPath
                                    }
                                },
                            )
                        }

                        // Manually added folders
                        addedFolders.forEach { folder ->
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = colors.line,
                                modifier = Modifier.padding(start = 50.dp),
                            )
                            val isGit = repositories.firstOrNull { ProjectRpcActions.samePath(it.path, folder) }?.git == true
                            val addedName = ProjectRpcActions.folderName(folder)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 56.dp)
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                    ProjectIconMark(icon = null, size = 20.dp, isRepository = isGit)
                                }
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = addedName,
                                        style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = "${ProjectRpcActions.shortDisplayPath(folder)} · ${KettuStrings.t("Added")}",
                                        style = KettuType.code.copy(fontSize = 12.sp),
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Box(
                                    modifier = Modifier
                                        .size(28.dp)
                                        .clip(CircleShape)
                                        .background(colors.subtle)
                                        .clickable {
                                            draftFolders = draftFolders.filterNot {
                                                ProjectRpcActions.samePath(it, folder) &&
                                                    !ProjectRpcActions.samePath(it, project.path)
                                            }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = colors.ink3)
                                }
                            }
                        }

                        // Add folder…
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.line,
                            modifier = Modifier.padding(start = 50.dp),
                        )
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 50.dp)
                                .clickable(enabled = online && !saving) { addingFolder = true }
                                .alpha(if (online && !saving) 1f else 0.45f)
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                KettuIconView(icon = KettuIcon.FolderAdd, size = 18.dp, tint = colors.primaryInk)
                            }
                            Text(
                                text = KettuStrings.t("Add folder…"),
                                style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                            )
                        }
                    }

                    Text(
                        text = KettuStrings.t("Discovered child repositories stay synced from disk. Added folders stay available across sessions."),
                        style = KettuType.tag.copy(fontSize = 12.5.sp),
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }

                // 3. Ignored repositories section
                if (draftIgnored.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            text = KettuStrings.t("Ignored repositories"),
                            style = KettuType.section,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = 16.dp,
                            borderColor = colors.line,
                            padding = PaddingValues(0.dp),
                        ) {
                            draftIgnored.forEachIndexed { idx, rel ->
                                if (idx > 0) {
                                    HorizontalDivider(
                                        thickness = 0.5.dp,
                                        color = colors.line,
                                        modifier = Modifier.padding(start = 50.dp),
                                    )
                                }
                                val name = rel.substringAfterLast('/')
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 56.dp)
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .width(24.dp)
                                            .alpha(0.55f),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        ProjectIconMark(icon = null, size = 20.dp, isRepository = true)
                                    }
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        Text(
                                            text = name,
                                            style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                            color = colors.ink2,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = "./$rel · ${KettuStrings.t("Ignored")}",
                                            style = KettuType.code.copy(fontSize = 12.sp),
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Text(
                                        text = KettuStrings.t("Restore"),
                                        style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                                        color = colors.primaryInk,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .clickable {
                                                draftIgnored = draftIgnored.filterNot { ignoreKey(it) == ignoreKey(rel) }
                                            }
                                            .padding(horizontal = 6.dp, vertical = 4.dp),
                                    )
                                }
                            }
                        }
                    }
                }

                // 4. Remove project section
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 50.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(16.dp))
                            .clickable(enabled = online && !saving) { askingRemove = true }
                            .alpha(if (online && !saving) 1f else 0.45f),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = KettuStrings.t("Remove project…"),
                            style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                            color = colors.dangerStrong,
                        )
                    }
                    Text(
                        text = KettuStrings.tf("Its sessions and files on %@ stay.", hostState.name),
                        style = KettuType.tag.copy(fontSize = 12.5.sp),
                        color = colors.ink3,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }

    // Nested icon picker updates draftIcon locally until Save is tapped.
    if (pickingIcon) {
        ProjectIconPickerSheet(
            project = liveProject.copy(icon = effectiveIcon),
            online = online,
            onDismiss = { pickingIcon = false },
            onSave = { picked ->
                iconEdited = true
                draftIcon = picked
                Result.success(liveProject.copy(icon = picked))
            },
            onSaved = { pickingIcon = false },
        )
    }

    // Add folder browser with New folder creation.
    if (addingFolder) {
        ProjectFolderBrowserSheet(
            host = host,
            actionLabel = KettuStrings.t("Add"),
            verbLabel = KettuStrings.t("Adds"),
            note = KettuStrings.tf(
                "Added folders stay available across sessions in %@ on %@.",
                liveProject.name,
                hostState.name,
            ),
            onDismiss = { addingFolder = false },
            onChoose = { picked -> appendFolder(picked) },
        )
    }

    // Remove project confirmation dialog.
    if (askingRemove) {
        ProjectRemovalDialog(
            host = host,
            project = liveProject,
            onDismiss = { askingRemove = false },
            isOriginStillShowing = {
                sheetActive.get() || (isParentPageStillShowing?.invoke() == true)
            },
            onRemoved = {
                if (sheetActive.get()) {
                    askingRemove = false
                    onDismiss()
                }
                if (isParentPageStillShowing == null || isParentPageStillShowing.invoke()) {
                    onRemoved?.invoke()
                }
            },
        )
    }
}

@Composable
private fun DiscoveredRepoRow(
    repo: ProjectRepository,
    relativePath: String,
    onIgnore: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
            ProjectIconMark(icon = null, size = 20.dp, isRepository = repo.git)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = repo.name,
                style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = "./$relativePath · ${KettuStrings.t("Discovered")}",
                style = KettuType.code.copy(fontSize = 12.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Text(
            text = KettuStrings.t("Ignore"),
            style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
            color = colors.primaryInk,
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(onClick = onIgnore)
                .padding(horizontal = 6.dp, vertical = 4.dp),
        )
    }
}
