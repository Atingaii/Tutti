package cn.sparkon.tutti.ui.hosts

import cn.sparkon.tutti.app.HostModel
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

// Only called from the explicit update action on a pre-control computer.
internal suspend fun startWorkspaceUpgrade(host: HostModel, origin: String, key: String) {
    require(origin.matches(Regex("https://[a-z0-9.-]+(:[0-9]{1,5})?")))
    require(key.matches(Regex("[A-Za-z0-9+/]{59}=")))
    val state = host.state.value
    check(state.terminalAllowed)
    val path = state.sessions.firstOrNull { it.scratch }?.projectPath
        ?: state.sessions.firstOrNull()?.projectPath
        ?: state.projects.firstOrNull { !it.missing }?.path
        ?: error("Open a project or scratch session before starting the terminal update.")
    val script = listOf(
        "set -eu",
        "umask 077",
        "if test -s \"\$HOME/.local/share/tutti/update-trust\" || test -s \"\$HOME/.local/share/kettu-workspace/update-trust\"; then exec systemctl --user start kettu-workspace-update.service; fi",
        "work=\$(mktemp -d)",
        "trap \"rm -rf -- \\\"\$work\\\"\" EXIT",
        "cd \"\$work\"",
        "echo $key | openssl base64 -d > release.der",
        "curl -qfsS --max-time 40 $origin/workspace/install.sh -o installer",
        "curl -qfsS --max-time 40 $origin/workspace/install.sh.sig -o signature",
        "openssl pkeyutl -verify -pubin -keyform DER -inkey release.der -rawin -in installer -sigfile signature",
        "/bin/sh installer --bootstrap-upgrade",
    ).joinToString("; ")
    val command = "exec systemd-run --quiet --user --collect --on-active=5s --timer-property=AccuracySec=1s /bin/sh -c '$script'"
    val term = host.terminals.create(projectPath = path, cols = 100, rows = 24)
    try {
        withTimeout(20_000L) {
            host.terminals.input(term.id, command + "\r")
            while (true) {
                delay(400)
                val current = host.terminals.list(path).first { it.id == term.id }
                if (current.exitCode != null) {
                    check(current.exitCode == 0)
                    break
                }
            }
        }
    } finally {
        withContext(NonCancellable) { runCatching { withTimeout(3000L) { host.terminals.kill(term.id) } } }
    }
}
