package cn.sparkon.tutti.ui.workbench

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.changes.rememberChangesGitWatch
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.filesText
import sh.kettu.kit.client.gitChanges

/**
 * How many files are changed in [projectPath], or null while that is not known: before the first
 * answer, after a failed read and in a folder without Git. It is read each time the Workbench comes
 * into view, the app comes back to the front, or the computer comes online.
 */
@Composable
internal fun rememberChangedFilesCount(host: HostModel, projectPath: String): Int? {
    val watch = rememberChangesGitWatch(host = host, projectPath = projectPath)
    val hostUi by host.state.collectAsState()
    val online = hostUi.linkVisual == HostLinkVisual.Online
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var count by remember(watch) { mutableStateOf<Int?>(null) }

    LaunchedEffect(watch, lifecycle, online, hostUi.connectionEpoch) {
        if (!online) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            count = try {
                if (watch.loadStatus().repo == null) null else host.client.gitChanges(projectPath).size
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                null
            }
        }
    }
    return count
}

/** The line under the Changes tile; empty while the number is not known. */
internal fun changesTileText(changedFiles: Int?): String = when {
    changedFiles == null -> ""
    changedFiles > 0 -> filesText(changedFiles)
    else -> KettuStrings.t("Clean (git)")
}
