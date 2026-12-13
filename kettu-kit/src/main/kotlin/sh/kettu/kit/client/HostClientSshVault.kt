package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.int
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.SshAuditQuery
import sh.kettu.kit.model.SshAuditRecord
import sh.kettu.kit.model.SshCredentialMeta
import sh.kettu.kit.model.SshCredentialUpsertInput
import sh.kettu.kit.model.SshPortForward
import sh.kettu.kit.model.SshProbeResult
import sh.kettu.kit.model.SshServerUpsertInput
import sh.kettu.kit.model.SshTrustHostKeyEntry
import sh.kettu.kit.model.SshVaultFullSnapshot
import sh.kettu.kit.model.SshVaultServer

// Managed SSH Vault management RPCs (`sshVault.*` & `ssh.*`).

suspend fun HostClient.sshVaultDetails(): SshVaultFullSnapshot =
    call("sshVault.get")

suspend fun HostClient.setSshVaultEnabled(enabled: Boolean): SshVaultFullSnapshot =
    call("sshVault.setEnabled", buildJsonObject { put("enabled", enabled) })

suspend fun HostClient.upsertSshServer(input: SshServerUpsertInput): SshVaultServer =
    call("sshVault.upsertServer", buildJsonObject { put("input", input.toJson()) })

suspend fun HostClient.deleteSshServers(ids: List<String>): SshVaultFullSnapshot =
    call(
        "sshVault.deleteServers",
        buildJsonObject {
            put("ids", JsonArray(ids.map { JsonPrimitive(it) }))
        },
    )

suspend fun HostClient.upsertSshCredential(input: SshCredentialUpsertInput): SshCredentialMeta =
    call("sshVault.upsertCredential", buildJsonObject { put("input", input.toJson()) })

suspend fun HostClient.deleteSshCredential(id: String): SshVaultFullSnapshot =
    call("sshVault.deleteCredential", buildJsonObject { put("id", id) })

suspend fun HostClient.trustSshHostKeys(entries: List<SshTrustHostKeyEntry>): SshVaultFullSnapshot =
    call(
        "sshVault.trustHostKeys",
        buildJsonObject {
            put("entries", ModelJson.encodeToJsonElement(entries))
        },
    )

suspend fun HostClient.querySshAudit(query: SshAuditQuery? = null): List<SshAuditRecord> =
    call(
        "sshVault.queryAudit",
        buildJsonObject {
            if (query != null) put("query", query.toJson())
        },
    )

suspend fun HostClient.exportSshAudit(): String =
    call("sshVault.exportAudit")

suspend fun HostClient.probeSshServers(serverIds: List<String>): List<SshProbeResult> =
    call(
        "ssh.probeServers",
        buildJsonObject {
            put("serverIds", JsonArray(serverIds.map { JsonPrimitive(it) }))
        },
    )

suspend fun HostClient.listSshForwards(sessionId: String? = null): List<SshPortForward> = try {
    call(
        "ssh.listForwards",
        buildJsonObject {
            if (sessionId != null) put("sessionId", sessionId)
        },
    )
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

suspend fun HostClient.stopSshForward(
    id: String? = null,
    sessionId: String? = null,
    all: Boolean? = null,
): Int {
    val result = channel.request(
        "ssh.stopForward",
        buildJsonObject {
            if (id != null) put("id", id)
            if (sessionId != null) put("sessionId", sessionId)
            if (all != null) put("all", all)
        },
    ) as? JsonObject
    return result?.int("stopped") ?: 0
}
