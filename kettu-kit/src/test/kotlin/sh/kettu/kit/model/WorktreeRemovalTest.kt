package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.botDeliveryAction
import sh.kettu.kit.client.inspectTaskWorktree
import sh.kettu.kit.client.inspectWorktree
import sh.kettu.kit.client.removeTaskWorktree
import sh.kettu.kit.client.removeWorktree
import sh.kettu.kit.client.sessionSummary
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson

/** What removing a worktree would lose, as the host sends it, and the answer it checks against that. */
class WorktreeRemovalTest {

    private fun json(text: String): JsonObject = KettuJson.parseToJsonElement(text) as JsonObject

    private fun state(more: String = "{}"): JsonObject = JsonObject(
        json(
            """{"exists":true,"branchExists":true,"head":"a1","uncommitted":0,"unpushed":0,"merged":false,"checkout":"a1"}""",
        ) + json(more),
    )

    private fun inspection(more: String = "{}"): WorktreeInspection = ModelJson.decodeFromJsonElement(state(more))

    /** Two commits made with a detached HEAD, which no branch has. */
    private val detached = """
        {"checkout":"d2","unsavedHead":true,"unsaved":{"branch":null,"count":2,
         "commits":[{"oid":"d2","subject":"Second try"},{"oid":"d1","subject":"First try"}]}}
    """

    private val removedSession = json(
        """
        {"id":"s1","agentId":"claude-code","projectPath":"/p","status":"ready","createdAt":1,"updatedAt":1,
         "worktree":{"path":"/w","branch":"kettu/x","base":"main","baseOid":"o","state":"removed",
          "saved":[{"repo":"/p","ref":"refs/kettu/removed/1-kettu-x-d2","count":2,"until":5}]}}
        """,
    )

    /** Answers each call with the next result, the last one again once they ran out. */
    private fun FixtureChannel.script(method: String, vararg results: Any): FixtureChannel {
        var next = 0
        return handle(method) {
            when (val result = results[next.also { if (next < results.lastIndex) next++ }]) {
                is Throwable -> throw result
                else -> result as JsonElement
            }
        }
    }

    private fun question(client: HostClient) = WorktreeRemoval(
        inspect = { client.inspectWorktree("s1") },
        remove = { shown ->
            val next = client.removeWorktree("s1", deleteBranch = false, inspected = shown)
            WorktreeRemoved(text = "Removed", saved = next.worktree?.saved.orEmpty())
        },
    )

    @Test
    fun `tells commits apart by what keeps them`() {
        val lost = inspection(detached)
        assertEquals(WorktreeInspection.Choice.AT_STAKE, lost.choice)
        assertEquals(2, lost.commitsAfterRemoval().lost)
        assertEquals(listOf("Second try", "First try"), lost.commitsAfterRemoval().lostNewest.map { it.subject })
        assertFalse(lost.commitsAfterRemoval().unknown)

        val elsewhere = inspection(
            """{"checkout":"o1","unsavedHead":true,"unsaved":{"branch":"spike","count":1,"commits":[{"oid":"o1","subject":"Spike"}]}}""",
        ).commitsAfterRemoval()
        assertEquals(listOf(WorktreeInspection.Commits.Elsewhere("spike", 1)), elsewhere.elsewhere)
        assertEquals(0, elsewhere.lost)

        val own = inspection("""{"unpushed":1,"commits":[{"oid":"a1","subject":"Mine"}]}""")
        assertEquals(1, own.commitsAfterRemoval().onBranch)
        assertEquals(0, own.commitsAfterRemoval().lost)
        // A discard takes the branch along.
        assertEquals(listOf("a1"), own.commitsAfterRemoval(droppingBranch = true).lostNewest.map { it.oid })
        assertEquals(0, own.commitsAfterRemoval(droppingBranch = true).onBranch)
    }

    @Test
    fun `offers nothing to lose only when everything is kept`() {
        assertEquals(WorktreeInspection.Choice.BRANCH, inspection("""{"unpushed":3,"merged":true}""").choice)
        assertEquals(WorktreeInspection.Choice.WORKTREE, inspection().choice)
        assertTrue(inspection("""{"unlisted":true}""").commitsAfterRemoval().unknown)
        // A checkout that cannot be read has no list of commits.
        val unreadable = inspection("""{"checkout":null,"unsavedHead":true}""")
        assertTrue(unreadable.isAtStake && unreadable.commitsAfterRemoval().unknown)
        val away = inspection("""{"exists":false,"checkout":null,"unreachable":true}""")
        assertTrue(away.isUnreachable && away.isAtStake)
    }

    @Test
    fun `reads an older host's answer as before`() {
        val sent = """{"exists":true,"branchExists":true,"head":null,"uncommitted":1,"unpushed":2,"merged":false}"""
        val older = ModelJson.decodeFromJsonElement<WorktreeInspection>(
            JsonObject(json(sent) + json("""{"others":["s2"]}""")),
        )
        assertFalse(older.saysWhatIsLost)
        assertEquals(listOf("s2"), older.others)
        assertEquals(WorktreeInspection.Choice.AT_STAKE, older.choice)
        assertEquals(2, older.commitsAfterRemoval().onBranch)
        assertEquals(json(sent), older.expectedJson())
        // Hosts before that refusal sent these two already, so they do not tell a newer one.
        val flagged = ModelJson.decodeFromJsonElement<WorktreeInspection>(
            json(
                """{"exists":true,"branchExists":true,"head":"a","uncommitted":0,"unpushed":0,"merged":true,"unsavedHead":true,"unlisted":true}""",
            ),
        )
        assertFalse(flagged.saysWhatIsLost)
        assertTrue(inspection().saysWhatIsLost)
    }

    @Test
    fun `sends back every repository as shown`() {
        val one = state("""{"repo":"/p/one","path":"/w/one","uncommitted":2}""")
        val two = JsonObject(state("""{"repo":"/p/two","path":"/w/two"}""") + json(detached))
        val several = ModelJson.decodeFromJsonElement<WorktreeInspection>(
            JsonObject(
                state("""{"checkout":null,"uncommitted":2,"unsavedHead":true}""") +
                    ("repositories" to kotlinx.serialization.json.JsonArray(listOf(one, two))),
            ),
        )
        assertTrue(several.saysWhatIsLost)
        assertEquals(2, several.commitsAfterRemoval().lost)
        assertEquals(
            json(
                """
                {"exists":true,"branchExists":true,"head":"a1","uncommitted":2,"unpushed":0,"merged":false,"unsavedHead":true,
                 "repositories":[
                  {"exists":true,"branchExists":true,"head":"a1","uncommitted":2,"unpushed":0,"merged":false,"checkout":"a1",
                   "repo":"/p/one","path":"/w/one"},
                  {"exists":true,"branchExists":true,"head":"a1","uncommitted":0,"unpushed":0,"merged":false,"checkout":"d2",
                   "unsavedHead":true,"repo":"/p/two","path":"/w/two"}]}
                """,
            ),
            several.expectedJson(),
        )
    }

    @Test
    fun `removes with exactly what was shown and says where the commits are`() = runTest {
        val channel = FixtureChannel()
            .respond("worktrees.inspect", state(detached))
            .respond("worktrees.remove", removedSession)
        val removal = question(HostClient(channel))
        removal.read()
        removal.answer(removal.state.value.inspected!!)
        val saved = removal.state.value.removed!!.saved.single()
        assertEquals("refs/kettu/removed/1-kettu-x-d2" to 2, saved.ref to saved.count)
        assertEquals(listOf("worktrees.inspect", "worktrees.remove"), channel.recorded.map { it.method })
        assertEquals(
            json(
                """{"exists":true,"branchExists":true,"head":"a1","uncommitted":0,"unpushed":0,"merged":false,"checkout":"d2","unsavedHead":true}""",
            ),
            channel.lastRequest!!.params["expected"],
        )
    }

    @Test
    fun `reads again after a refusal and waits for a new answer`() = runTest {
        val channel = FixtureChannel()
            .script("worktrees.inspect", state(), state("""{"uncommitted":1}"""))
            .script("worktrees.remove", HostRpcException("conflict", ""), removedSession)
        val removal = question(HostClient(channel))
        removal.read()
        val first = removal.state.value.inspected!!
        assertEquals(WorktreeInspection.Choice.WORKTREE, first.choice)
        removal.answer(first)
        // It shows the new state and sends nothing by itself.
        val refused = removal.state.value
        assertTrue(refused.changed && refused.removed == null && !refused.removing)
        assertEquals(1, refused.inspected?.uncommitted)
        // A tap that still means the old list removes nothing either.
        removal.answer(first)
        assertEquals(
            listOf("worktrees.inspect", "worktrees.remove", "worktrees.inspect"),
            channel.recorded.map { it.method },
        )
        removal.answer(refused.inspected!!)
        assertNotNull(removal.state.value.removed)
        assertFalse(removal.state.value.changed)
        assertEquals(JsonPrimitive(1), (channel.lastRequest!!.params["expected"] as JsonObject)["uncommitted"])
    }

    @Test
    fun `keeps why the host refused when nothing in the worktree changed`() = runTest {
        val channel = FixtureChannel()
            .respond("worktrees.inspect", state())
            .script("worktrees.remove", HostRpcException("conflict", "This session is working on it."))
        val removal = question(HostClient(channel))
        removal.read()
        removal.answer(removal.state.value.inspected!!)
        val refused = removal.state.value
        assertFalse(refused.changed)
        assertEquals("This session is working on it.", refused.failure?.message)
    }

    @Test
    fun `says why when it cannot be read again or removed`() = runTest {
        val gone = HostRpcException("git_error", "no such repository")
        val lost = FixtureChannel()
            .script("worktrees.inspect", state(), gone)
            .script("worktrees.remove", HostRpcException("conflict", ""))
        val unread = question(HostClient(lost))
        unread.read()
        unread.answer(unread.state.value.inspected!!)
        val after = unread.state.value
        assertTrue(after.unread != null && after.inspected == null && !after.changed && !after.removing)

        val refused = FixtureChannel().respond("worktrees.inspect", state()).script("worktrees.remove", gone)
        val failed = question(HostClient(refused))
        failed.read()
        failed.answer(failed.state.value.inspected!!)
        assertEquals("no such repository", failed.state.value.failure?.message)
        assertTrue(failed.state.value.inspected != null && failed.state.value.removed == null)
    }

    @Test
    fun `discards a Bot's work with what was shown`() = runTest {
        val channel = FixtureChannel()
            .respondJson("bots.deliveryAction", """{"id":"r1","botId":"b1","title":"Fix","status":"done"}""")
        val client = HostClient(channel)
        client.botDeliveryAction("r1", BotDeliveryAction.DISCARD)
        assertEquals(json("""{"requestId":"r1","action":"discard"}"""), channel.lastRequest!!.params)
        val shown = inspection(detached)
        client.botDeliveryAction("r1", BotDeliveryAction.DISCARD, shown)
        assertEquals(shown.expectedJson(), channel.lastRequest!!.params["expected"])
    }

    @Test
    fun `reads one session`() = runTest {
        val channel = FixtureChannel().script(
            "sessions.summary",
            JsonObject(mapOf("summary" to removedSession)),
            json("""{"summary":null}"""),
        )
        val client = HostClient(channel)
        assertEquals(1, client.sessionSummary("s1")?.worktree?.saved?.size)
        assertNull(client.sessionSummary("s1"))
    }

    @Test
    fun `asks about a task's worktree by its branch`() = runTest {
        val channel = FixtureChannel()
            .respond("tasks.inspectWorktree", state("""{"uncommitted":1}"""))
            .respond("tasks.removeWorktree", json("""{"task":$task,"kept":[{"repo":"/p","path":"/w/2","why":"uncommitted","count":1}]}"""))
        val client = HostClient(channel)
        val shown = client.inspectTaskWorktree("t1", "l2")
        assertEquals(1, shown.uncommitted)
        assertEquals(json("""{"taskId":"t1","lane":"l2"}"""), channel.lastRequest!!.params)
        val removed = client.removeTaskWorktree("t1", "l2", shown)
        assertEquals(WorktreeHold.Why.UNCOMMITTED, removed.kept?.single()?.why)
        assertEquals(
            JsonObject(json("""{"taskId":"t1","lane":"l2"}""") + ("expected" to shown.expectedJson())),
            channel.lastRequest!!.params,
        )
    }

    @Test
    fun `reads the worktrees an ended task kept`() {
        assertNull(ModelJson.decodeFromJsonElement<TaskView>(json(task)).keptWorktrees)
        val kept = ModelJson.decodeFromJsonElement<TaskView>(
            JsonObject(
                json(task) + json(
                    """
                    {"keptWorktrees":[
                      {"lane":"l2","path":"/w/2","branch":"kettu/x-2","holds":[
                        {"repo":"/p","path":"/w/2","why":"uncommitted","count":3},
                        {"repo":"/q","path":"/w/2/q","why":"failed","message":"locked"}]},
                      {"lane":"l3","path":"/w/3","branch":"kettu/x-3","holds":[{"repo":"/p","path":"/w/3","why":"later"}]},
                      {"lane":"l4"}]}
                    """,
                ),
            ),
        ).keptWorktrees!!
        // One it cannot read is left out rather than failing the page, and a reason it does not
        // know counts as one that could not be checked.
        assertEquals(listOf("l2", "l3"), kept.map { it.lane })
        assertEquals(listOf(WorktreeHold.Why.UNCOMMITTED, WorktreeHold.Why.FAILED), kept[0].holds.map { it.why })
        assertFalse(kept[0].isUnchecked)
        assertTrue(kept[1].isUnchecked)
    }

    private val task = """
        {"id":"t1","projectPath":"/p","title":"Ship","workflowId":"w1","workflowName":"Flow","status":"done",
         "createdAt":1,"updatedAt":2,"text":"","pace":"balanced","workflow":{"name":"Flow","steps":[]},"workflowHash":"h"}
    """
}
