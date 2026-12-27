package sh.kettu.kit.remote

import sh.kettu.kit.account.AccountClient

/**
 * One computer signed in to the account, as a list of the account's computers shows it, with
 * where it stands for this device and so what to do next.
 */
data class AccountComputer(
    /** The relay's id for a listed computer, else the account's id of its client. */
    val id: String,
    val name: String,
    /** As Node.js names it, for a listed computer; null for one only the account knows. */
    val platform: String?,
    /** The account's client of it, null for one only the relay lists. */
    val client: AccountClient?,
    val state: State,
) {
    sealed interface State {
        /** The relay lists it and this device has not added it: Pair. */
        data class Connect(val host: AccountHost) : State

        /** This device already has it, by the known host's id. */
        data class Added(val hostId: String) : State

        /**
         * Used the account within the last five minutes, but the relay does not list it: remote
         * access is off there, or it is hidden from the account's devices.
         */
        data object RemoteOff : State

        /** Quiet for longer; null when the account never said when it was last used. */
        data class Offline(val lastSeenMs: Long?) : State
    }

    /** The computer Pair connects to now. */
    val host: AccountHost?
        get() = (state as? State.Connect)?.host

    private val rank: Int
        get() = when (state) {
            is State.Connect -> 0
            is State.Added -> 1
            State.RemoteOff -> 2
            is State.Offline -> 3
        }

    companion object {
        /** How long a computer that last used the account counts as on, as the account service counts it. */
        const val ACTIVE_WINDOW_MS: Long = 5 * 60_000L

        /**
         * Every computer of the account once: those the relay lists, each by its relay id, then
         * those only the account knows. Listed computers are matched to the account's signed-in
         * clients by relay-verified [AccountHost.clientId] first, then by case-insensitive name
         * for remaining listed computers, so a host with a custom device name still merges with
         * its account client without letting name fallback steal a client claimed by another
         * host's [AccountHost.clientId]. A listed computer is added when this device knows its key
         * or relay id; one only the account knows, when this device knows its name. Pair comes
         * first, then what is added, then what is on but not listed, then what is away.
         *
         * @param listed what the relay lists, the known ones included; null when it could not be asked.
         * @param clients the account's signed-in clients; those not computers and this one are left out.
         * @param known the hosts this device has; one of [accountId] is added even when neither lists it.
         */
        fun merge(
            listed: List<AccountHost>?,
            clients: List<AccountClient>,
            known: List<KnownHost>,
            accountId: String? = null,
            nowMs: Long = System.currentTimeMillis(),
        ): List<AccountComputer> {
            fun same(a: String, b: String) = a.equals(b, ignoreCase = true)
            val computers = clients.filter { it.isComputer && !it.current }
            val listedHosts = listed.orEmpty()
            val matchedClients = arrayOfNulls<AccountClient>(listedHosts.size)
            val matched = HashSet<String>()
            val computersById = HashMap<String, AccountClient>(computers.size)
            for (client in computers) {
                computersById.putIfAbsent(client.id, client)
            }
            // Pass 1: Match listed hosts with a relay-verified clientId before any name fallback.
            for (index in listedHosts.indices) {
                val clientId = listedHosts[index].clientId ?: continue
                val client = computersById[clientId] ?: continue
                if (matched.add(client.id)) {
                    matchedClients[index] = client
                }
            }
            // Pass 2: Fall back to case-insensitive name matching for remaining listed hosts.
            for (index in listedHosts.indices) {
                if (matchedClients[index] != null) continue
                val host = listedHosts[index]
                val client = computers.firstOrNull { it.id !in matched && same(it.name, host.name) }
                if (client != null) {
                    matched.add(client.id)
                    matchedClients[index] = client
                }
            }
            val rows = ArrayList<AccountComputer>()
            for (index in listedHosts.indices) {
                val host = listedHosts[index]
                val knownHost = known.firstOrNull {
                    it.publicKey.contentEquals(host.publicKey) || it.relay?.id == host.relayId
                }
                rows.add(
                    AccountComputer(
                        id = host.relayId,
                        name = host.name,
                        platform = host.platform,
                        client = matchedClients[index],
                        state = knownHost?.let { State.Added(it.id) } ?: State.Connect(host),
                    ),
                )
            }
            val addedHosts = rows.mapNotNullTo(HashSet()) { (it.state as? State.Added)?.hostId }
            for (client in computers) {
                if (client.id in matched) continue
                // One row a name, as two sign-ins of one computer share it.
                if (rows.any { same(it.name, client.name) }) continue
                val knownHost = known.firstOrNull {
                    same(it.name, client.name) || same(it.effectiveName, client.name)
                }
                val used = client.lastUsedAtMs
                val state = when {
                    knownHost != null -> {
                        addedHosts.add(knownHost.id)
                        State.Added(knownHost.id)
                    }
                    used != null && nowMs - used <= ACTIVE_WINDOW_MS && listed != null -> State.RemoteOff
                    else -> State.Offline(used)
                }
                rows.add(AccountComputer(id = client.id, name = client.name, platform = null, client = client, state = state))
            }
            if (accountId != null) {
                for (host in known) {
                    if (host.accountId != accountId || host.id in addedHosts) continue
                    if (rows.any { same(it.name, host.name) || same(it.name, host.effectiveName) }) continue
                    rows.add(
                        AccountComputer(
                            id = host.id,
                            name = host.effectiveName,
                            platform = host.platform,
                            client = null,
                            state = State.Added(host.id),
                        ),
                    )
                }
            }
            return rows.withIndex()
                .sortedWith(compareBy({ it.value.rank }, { it.index }))
                .map { it.value }
        }
    }
}
