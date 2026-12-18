// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

/**
 * Read-only host snapshot used to summarize device relay usage.
 */
data class RelayHostSnapshot(
    val state: ConnectionState,
    val reach: HostReach?,
    val ownRelay: String? = null,
    val ownRelays: List<String> = emptyList(),
    val usesKettuRelay: Boolean? = null,
)

/**
 * Live state of a configured owner-hosted relay in the Connection screen.
 */
data class OwnRelayStatus(
    val origin: String,
    val state: State,
) {
    enum class State {
        /** At least one computer is currently connected through this relay. */
        IN_USE,
        /** No computer is connected through this relay and the last attempt could not reach it. */
        UNREACHABLE,
        /** No computer is currently routed through this relay (for example direct LAN or offline). */
        STANDBY,
    }

    val name: String
        get() = OwnRelay.name(origin)
}

/**
 * Summarizes active official Kettu relays and host-run own relays across known hosts.
 * Keeps official region origins and owner-hosted origins strictly separated while reflecting
 * active own-relay usage even when signed out or when the official relay toggle is off.
 */
data class RelayUse(
    val isSignedIn: Boolean,
    val kettuRelayOn: Boolean,
    val kettuOrigins: Set<String>,
    val ownOrigins: Set<String>,
    val kettuUnreachable: Boolean,
    val ownUnreachable: Boolean,
    val ownRelays: List<OwnRelayStatus>,
) {
    sealed interface Summary {
        data class Kettu(val origins: List<String>) : Summary
        data class Own(val origins: List<String>) : Summary
        data class Both(val kettu: List<String>, val own: List<String>) : Summary
        data object Unreachable : Summary
        data object SignedOut : Summary
        data object Off : Summary
        data object Standby : Summary
    }

    val hasOwnRelay: Boolean
        get() = ownRelays.isNotEmpty()

    val isConnected: Boolean
        get() = kettuOrigins.isNotEmpty() || ownOrigins.isNotEmpty()

    val summary: Summary
        get() {
            val kettu = kettuOrigins.sorted()
            val own = ownOrigins.sorted()
            if (kettu.isNotEmpty() && own.isNotEmpty()) return Summary.Both(kettu = kettu, own = own)
            if (kettu.isNotEmpty()) return Summary.Kettu(origins = kettu)
            if (own.isNotEmpty()) return Summary.Own(origins = own)
            if (ownUnreachable || (isSignedIn && kettuRelayOn && kettuUnreachable)) return Summary.Unreachable
            if (!hasOwnRelay) {
                if (!isSignedIn) return Summary.SignedOut
                if (!kettuRelayOn) return Summary.Off
            }
            return Summary.Standby
        }

    companion object {
        /** Delegates reach classification to [Relay.isOwnReach]. */
        fun isOwnReach(origin: String, region: String?, main: String = Relay.MAIN): Boolean =
            Relay.isOwnReach(origin = origin, region = region, main = main)

        fun summarize(
            isSignedIn: Boolean,
            kettuRelayOn: Boolean,
            hosts: List<RelayHostSnapshot>,
            main: String = Relay.MAIN,
            isOfficialOrigin: (String) -> Boolean = { false },
        ): RelayUse {
            val kettuOrigins = LinkedHashSet<String>()
            val ownOrigins = LinkedHashSet<String>()
            val configuredOwn = LinkedHashSet<String>()
            val unreachableOwn = LinkedHashSet<String>()
            var kettuUnreachable = false
            var ownUnreachable = false

            for (host in hosts) {
                val hostOwns = buildList {
                    host.ownRelay?.let { add(Relay.origin(it) ?: it) }
                    for (raw in host.ownRelays) {
                        val norm = Relay.origin(raw) ?: raw
                        if (norm !in this) add(norm)
                    }
                }
                for (own in hostOwns) configuredOwn.add(own)

                val reach = host.reach
                if (reach is HostReach.Relay && host.state is ConnectionState.Online) {
                    val origin = Relay.origin(reach.origin) ?: reach.origin
                    val isOwn = when {
                        reach.own != null -> reach.own
                        isOfficialOrigin(origin) || Relay.isTrusted(origin, main) || !reach.region.isNullOrEmpty() -> false
                        hostOwns.isNotEmpty() -> origin in hostOwns
                        host.usesKettuRelay == false && Relay.isOwn(origin, main) -> true
                        else -> false
                    }
                    if (isOwn) {
                        ownOrigins.add(origin)
                        configuredOwn.add(origin)
                    } else {
                        kettuOrigins.add(origin)
                    }
                } else if (
                    reach is HostReach.Missed &&
                    reach.relay == RelayProblem.UNREACHABLE &&
                    host.state !is ConnectionState.Online
                ) {
                    val usesKettu = host.usesKettuRelay ?: hostOwns.isEmpty()
                    if (hostOwns.isNotEmpty()) {
                        ownUnreachable = true
                        unreachableOwn.addAll(hostOwns)
                    }
                    if (usesKettu) {
                        kettuUnreachable = true
                    }
                }
            }

            fun stateRank(state: OwnRelayStatus.State): Int = when (state) {
                OwnRelayStatus.State.IN_USE -> 0
                OwnRelayStatus.State.UNREACHABLE -> 1
                OwnRelayStatus.State.STANDBY -> 2
            }

            val ownRelays = configuredOwn.map { origin ->
                val state = when (origin) {
                    in ownOrigins -> OwnRelayStatus.State.IN_USE
                    in unreachableOwn -> OwnRelayStatus.State.UNREACHABLE
                    else -> OwnRelayStatus.State.STANDBY
                }
                OwnRelayStatus(origin = origin, state = state)
            }.sortedWith(compareBy({ stateRank(it.state) }, { it.origin }))

            return RelayUse(
                isSignedIn = isSignedIn,
                kettuRelayOn = kettuRelayOn,
                kettuOrigins = kettuOrigins,
                ownOrigins = ownOrigins,
                kettuUnreachable = kettuUnreachable,
                ownUnreachable = ownUnreachable,
                ownRelays = ownRelays,
            )
        }
    }
}
