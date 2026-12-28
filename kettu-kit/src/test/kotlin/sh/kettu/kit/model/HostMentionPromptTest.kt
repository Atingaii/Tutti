package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class HostMentionPromptTest {
    @Test
    fun `splits single computer reference block and restores inline token`() {
        val prompt = buildString {
            appendLine("Run integration tests on [@friendMac] please.")
            appendLine()
            appendLine(HOST_MENTION_SINGLE_HEADER)
            append("- [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`, `status`: `online`)")
        }

        val parsed = splitHostMentionsPrompt(prompt)
        assertNotNull(parsed)
        assertEquals("Run integration tests on [[host:h1]] please.", parsed!!.text)
        assertEquals(
            listOf(
                HostMentionRef(
                    id = "h1",
                    hostId = "host_friend",
                    name = "friendMac",
                    platform = "darwin",
                    hostName = null,
                    status = "online",
                ),
            ),
            parsed.hosts,
        )
        assertEquals("Run integration tests on @friendMac please.", readableHostMentionsText(prompt))
        assertEquals("Run integration tests on @friendMac please.", visibleUserText(prompt))
    }

    @Test
    fun `splits plural block with local host, hostName, and colliding name prefixes`() {
        val prompt = buildString {
            appendLine("Sync [@Studio Mac] and [@Studio Mac #2] now.")
            appendLine()
            appendLine(HOST_MENTION_PLURAL_HEADER)
            appendLine("- [@Studio Mac] (`host`: `local`, `name`: `Studio Mac`, `platform`: `darwin`, `hostName`: `MBP.local`, `status`: `online`)")
            append("- [@Studio Mac #2] (`host`: `host_win`, `name`: `Studio Mac`, `platform`: `win32`, `status`: `standby`)")
        }

        val parsed = splitHostMentionsPrompt(prompt)
        assertNotNull(parsed)
        assertEquals("Sync [[host:h1]] and [[host:h2]] now.", parsed!!.text)
        assertEquals(2, parsed.hosts.size)
        assertNull(parsed.hosts[0].hostId)
        assertEquals("MBP.local", parsed.hosts[0].hostName)
        assertEquals("host_win", parsed.hosts[1].hostId)
        assertEquals("win32", parsed.hosts[1].platform)
        assertEquals("standby", parsed.hosts[1].status)
    }

    @Test
    fun `extracts computer block before trailing session and artifact blocks`() {
        val prompt = buildString {
            appendLine("Compare [@friendMac] with \"Previous session\"")
            appendLine()
            appendLine(HOST_MENTION_SINGLE_HEADER)
            appendLine("- [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`, `status`: `online`)")
            appendLine()
            appendLine("Referenced sessions (the user picked these; read them with get_session / read_session_history and message them with send_message, using the exact id):")
            append("- [Previous session](kettu://session/sess-1) (`sessionId`: `sess-1`, `project`: `/repo/app`)")
        }

        val sessionSplit = splitSessionMentionsPrompt(prompt)
        assertNotNull(sessionSplit)
        val hostSplit = splitHostMentionsPrompt(sessionSplit!!.text)
        assertNotNull(hostSplit)
        assertEquals("Compare [[host:h1]] with \"Previous session\"", hostSplit!!.text)
        assertEquals(listOf("friendMac"), hostSplit.hosts.map { it.name })
        assertEquals("Compare @friendMac with \"Previous session\"", visibleUserText(prompt))

        // Direct split also works when trailing canonical blocks remain attached.
        val directSplit = splitHostMentionsPrompt(prompt)
        assertNotNull(directSplit)
        assertFalse(directSplit!!.text.contains("Referenced computer"))
        assertTrue(directSplit.text.startsWith("Compare [[host:h1]]"))
    }

    @Test
    fun `rejects malformed lines, unknown platforms, and mid-message headers`() {
        val midMessage = buildString {
            appendLine("Example:")
            appendLine()
            appendLine(HOST_MENTION_SINGLE_HEADER)
            appendLine("- [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`)")
            appendLine()
            append("Regular follow-up prose.")
        }
        assertNull(splitHostMentionsPrompt(midMessage))

        val badPlatform = buildString {
            appendLine("Run on [@box]")
            appendLine()
            appendLine(HOST_MENTION_SINGLE_HEADER)
            append("- [@box] (`host`: `host_x`, `name`: `box`, `platform`: `solaris`)")
        }
        assertNull(splitHostMentionsPrompt(badPlatform))
    }

    @Test
    fun `findHostMentionTokens scans spans and QueuedPrompt preview strips computer block`() {
        val prompt = buildString {
            appendLine("Build on [@gpu-box]")
            appendLine()
            appendLine(HOST_MENTION_SINGLE_HEADER)
            append("- [@gpu-box] (`host`: `host_gpu`, `name`: `gpu-box`, `platform`: `linux`, `status`: `standby`)")
        }
        val parsed = splitHostMentionsPrompt(prompt)!!
        val tokens = findHostMentionTokens(parsed.text) { parsed.hostsById[it] }
        assertEquals(1, tokens.size)
        assertEquals("gpu-box", tokens[0].host.name)
        assertEquals("[[host:h1]]", parsed.text.substring(tokens[0].range))

        val queued = QueuedPrompt(id = "q1", content = listOf(UserContent.Text(prompt)), at = 1.0)
        assertEquals("Build on @gpu-box", queued.preview().primaryText)
    }
}
