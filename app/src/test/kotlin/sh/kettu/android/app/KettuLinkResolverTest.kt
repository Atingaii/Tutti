package cn.sparkon.tutti.app

import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class KettuLinkResolverTest {

    private class FakeHost(
        override val id: String,
        override val name: String,
        override val isOnline: Boolean = true,
        private val artifacts: Set<String> = emptySet(),
        override val sessionIds: Set<String> = emptySet(),
        private val throwOnProbe: Boolean = false,
    ) : KettuLinkHostHandle {
        override suspend fun hasArtifact(artifactId: String): Boolean {
            if (throwOnProbe) throw IllegalStateException("network timeout")
            return artifactId in artifacts
        }
    }

    @Test
    fun `opens artifact directly on preferred host with sub-location preserved`() = runTest {
        val artId = "art_01M8YG41KWYR99RSENN8EMKZHW"
        val hostA = FakeHost("h-a", "Work Mac", artifacts = setOf(artId))
        val hostB = FakeHost("h-b", "Studio Linux", artifacts = setOf(artId))

        val res = resolveKettuLink(
            rawUri = "kettu://artifact/$artId/slide/3-metrics",
            hosts = listOf(hostA, hostB),
            preferredHostId = "h-a",
        )

        assertEquals(
            KettuLinkResolution.OpenRoute(
                route = AppRoute.Artifact(
                    hostId = "h-a",
                    artifactId = artId,
                    initialPlace = "slide/3-metrics",
                ),
            ),
            res,
        )
    }

    @Test
    fun `opens artifact found on another online computer and reports cross-host notice`() = runTest {
        val artId = "art_01M8YG41KWYR99RSENN8EMKZHW"
        val hostA = FakeHost("h-a", "Work Mac", artifacts = emptySet())
        val hostB = FakeHost("h-b", "Dev Container", artifacts = setOf(artId))

        val res = resolveKettuLink(
            rawUri = "kettu://artifact/$artId",
            hosts = listOf(hostA, hostB),
            preferredHostId = "h-a",
        )

        assertEquals(
            KettuLinkResolution.OpenRoute(
                route = AppRoute.Artifact(hostId = "h-b", artifactId = artId),
                noticeKey = "Opened artifact from %@",
                noticeArg = "Dev Container",
            ),
            res,
        )
    }

    @Test
    fun `reports readable error when artifact id does not exist on online hosts`() = runTest {
        val missing = "art_01M8YG41KWYR99RSENN8EMKZHW"
        val singleHost = FakeHost("h-a", "Work Mac", artifacts = emptySet())

        assertEquals(
            KettuLinkResolution.Notice(
                messageKey = "Artifact not found on %@. It may have been deleted or created on another computer.",
                arg = "Work Mac",
            ),
            resolveKettuLink(
                rawUri = "kettu://artifact/$missing",
                hosts = listOf(singleHost),
                preferredHostId = "h-a",
            ),
        )

        val secondHost = FakeHost("h-b", "Linux Box", artifacts = emptySet())
        assertEquals(
            KettuLinkResolution.Notice(
                "Artifact not found. It may have been deleted or created on another computer.",
            ),
            resolveKettuLink(
                rawUri = "kettu://artifact/$missing",
                hosts = listOf(singleHost, secondHost),
                preferredHostId = "h-a",
            ),
        )
    }

    @Test
    fun `distinguishes offline preferred host, partial offline hosts, and no paired computers`() = runTest {
        val artId = "art_01M8YG41KWYR99RSENN8EMKZHW"

        assertEquals(
            KettuLinkResolution.Notice("No computer connected. Pair a computer first to open this artifact."),
            resolveKettuLink(rawUri = "kettu://artifact/$artId", hosts = emptyList()),
        )

        val offlinePreferred = FakeHost("h-a", "Home Mac", isOnline = false)
        val onlineOther = FakeHost("h-b", "Office PC", isOnline = true)
        assertEquals(
            KettuLinkResolution.Notice("%@ is offline. Connect to open this artifact.", "Home Mac"),
            resolveKettuLink(
                rawUri = "kettu://artifact/$artId",
                hosts = listOf(offlinePreferred, onlineOther),
                preferredHostId = "h-a",
            ),
        )

        // External launch when preferred is not set, one online misses and one is offline.
        assertEquals(
            KettuLinkResolution.Notice("Artifact not found on connected computers. Some computers are offline."),
            resolveKettuLink(
                rawUri = "kettu://artifact/$artId",
                hosts = listOf(offlinePreferred, onlineOther),
                preferredHostId = null,
            ),
        )

        // All computers offline.
        assertEquals(
            KettuLinkResolution.Notice("All computers are offline. Connect a computer to open this artifact."),
            resolveKettuLink(
                rawUri = "kettu://artifact/$artId",
                hosts = listOf(offlinePreferred),
                preferredHostId = null,
            ),
        )
    }

    @Test
    fun `handles invalid kettu paths and session or artifact links containing callback explicitly`() = runTest {
        val artId = "art_01M8YG41KWYR99RSENN8EMKZHW"
        val hostA = FakeHost("h-a", "Mac", artifacts = setOf(artId), sessionIds = setOf("sess_1", "callback-debug-1"))
        val hostB = FakeHost("h-b", "Linux", sessionIds = setOf("sess_2"))

        assertEquals(
            KettuLinkResolution.Notice("Unsupported Kettu link."),
            resolveKettuLink("kettu://callback?code=123", hosts = listOf(hostA)),
        )
        assertEquals(
            KettuLinkResolution.OpenRoute(
                route = AppRoute.Artifact(
                    hostId = "h-a",
                    artifactId = artId,
                    initialPlace = "section/oauth-callback-handling",
                ),
            ),
            resolveKettuLink(
                "kettu://artifact/$artId/section/oauth-callback-handling",
                hosts = listOf(hostA),
                preferredHostId = "h-a",
            ),
        )
        assertEquals(
            KettuLinkResolution.OpenRoute(
                route = AppRoute.Session(SessionRef("h-a", "callback-debug-1")),
            ),
            resolveKettuLink("kettu://session/callback-debug-1", hosts = listOf(hostA), preferredHostId = "h-a"),
        )
        assertEquals(
            KettuLinkResolution.Notice("Invalid artifact link."),
            resolveKettuLink("kettu://artifact/", hosts = listOf(hostA)),
        )
        assertEquals(
            KettuLinkResolution.Notice("Unsupported Kettu link."),
            resolveKettuLink("kettu://unknown/path", hosts = listOf(hostA)),
        )
        assertEquals(
            KettuLinkResolution.OpenRoute(
                route = AppRoute.Session(SessionRef("h-b", "sess_2")),
                noticeKey = "Opened session from %@",
                noticeArg = "Linux",
            ),
            resolveKettuLink(
                rawUri = "kettu://session/sess_2",
                hosts = listOf(hostA, hostB),
                preferredHostId = "h-a",
            ),
        )
    }
}
