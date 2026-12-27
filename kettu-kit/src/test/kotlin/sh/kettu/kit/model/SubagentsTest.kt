package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

/** The model cases are those of Kettu's own `subagent-model.test.ts`. */
class SubagentsTest {
    private fun info(json: String): SubagentInfo? =
        ModelJson.decodeFromString<SessionView>(
            """{"id":"c","agentId":"a","projectPath":"/p","status":"running","subagent":$json}""",
        ).subagent

    private val menus: List<ConfigOption> = ModelJson.decodeFromString(
        """[{"id":"model","name":"Model","category":"model","type":"select","value":"sonnet","choices":[
            {"value":"sonnet","modelId":"claude-sonnet-4-5","name":"Sonnet 4.5"},
            {"value":"haiku","modelId":"claude-haiku-4-5","name":"Haiku 4.5"},
            {"value":"haiku-alias","modelId":"claude-haiku-4-5-alias","name":"Haiku Alias","shownAs":"haiku"},
            {"value":"deepseek/deepseek-flash","name":"DeepSeek Flash"}]},
          {"id":"effort","name":"Thinking","category":"thought_level","type":"select","value":"high","choices":[
            {"value":"high","name":"High"},{"value":"low","name":"Thinking: low"}]}]""",
    )

    @Test
    fun `reads the model and effort of a sub-agent, and none from an older host`() {
        val told = info("""{"canCancel":true,"stateKnown":true,"model":" claude-haiku-4-5 ","effort":"high"}""")
        assertEquals(SubagentRan("claude-haiku-4-5", "high"), told.ran)
        assertEquals(SubagentRan("claude-haiku-4-5"), info("""{"model":"claude-haiku-4-5","effort":null}""").ran)
        assertEquals(SubagentRan(), info("""{"canCancel":true}""").ran)
        assertEquals(SubagentRan(), info("""{"model":"  "}""").ran)
        assertEquals(SubagentRan(), (null as SubagentInfo?).ran)
    }

    @Test
    fun `splits an effort named behind the model, and nothing else in parentheses`() {
        assertEquals(SubagentRan("openai/gpt-5", "medium"), info("""{"model":"openai/gpt-5 (medium)","effort":""}""").ran)
        assertEquals(SubagentRan("local/qwen (8bit)"), info("""{"model":"local/qwen (8bit)"}""").ran)
        assertEquals(SubagentRan("m (low)", "high"), info("""{"model":"m (low)","effort":"high"}""").ran)
    }

    @Test
    fun `names a model as the parent's menu does`() {
        fun name(id: String) = subagentNames(menus, SubagentRan(id)).model
        assertEquals("Haiku 4.5", name("claude-haiku-4-5-20251001"))
        assertEquals("Sonnet 4.5", name("Claude-Sonnet-4-5[1m]"))
        assertEquals("Haiku 4.5", name("claude-haiku-4-5-alias"))
        assertEquals("DeepSeek Flash", name("deepseek/deepseek-flash"))
        assertEquals("custom/model-x", name("custom/model-x"))
        assertEquals("claude-haiku-4-5", subagentNames(emptyList(), SubagentRan("claude-haiku-4-5")).model)
    }

    @Test
    fun `names an effort only beside a model, and never the parent's own`() {
        assertEquals("High", subagentNames(menus, SubagentRan("sonnet", "high")).effort)
        assertEquals("Low", subagentNames(menus, SubagentRan("sonnet", "low")).effort)
        assertEquals("Xhigh", subagentNames(menus, SubagentRan("sonnet", "xhigh")).effort)
        assertNull(subagentNames(menus, SubagentRan("sonnet")).effort)
        assertEquals(SubagentNames(), subagentNames(menus, SubagentRan(null, "high")))
    }

    @Test
    fun `reads the effort a Swarm worker's id ends with, only where no menu has the whole id`() {
        val levels = menus.map { option ->
            if (option.category != ConfigOption.Category.THOUGHT_LEVEL) return@map option
            option.copy(choices = option.choices.orEmpty() + ConfigOption.Choice("xhigh", "Extra high"))
        }
        val flash = "deepseek/deepseek-flash"
        fun read(id: String, effort: String? = null) = subagentNames(levels, SubagentRan(id, effort)).copy(origin = null)
        assertEquals(SubagentNames("DeepSeek Flash", "Extra high"), read("$flash-xhigh"))
        assertEquals(SubagentNames("DeepSeek Flash", "High"), read("$flash-HIGH"))
        assertEquals(SubagentNames("DeepSeek Flash", "Low"), read("$flash-xhigh", "low"))
        assertEquals(SubagentNames("custom/x-high"), read("custom/x-high"))
        assertEquals(SubagentNames("$flash-max"), read("$flash-max"))
        assertEquals(SubagentNames("-high"), read("-high"))

        val served = HostModelProvider(
            id = "p1", name = "Magpie", models = listOf(ProviderModel("a/qwen-high", "Qwen High"), ProviderModel("b/qwen", "Qwen")),
        )
        fun onProvider(id: String) = subagentNames(levels, SubagentRan(id), "p1", listOf(served))
        assertEquals(SubagentNames("Qwen High", null, ModelOrigin("Magpie", "a")), onProvider("a/qwen-high"))
        assertEquals(SubagentNames("Qwen", "High", ModelOrigin("Magpie", "b")), onProvider("b/qwen-high"))
        assertEquals("Magpie \u00B7 b \u00B7 Qwen High", onProvider("b/qwen-high").text)

        val worker = info("""{"model":"old","swarmMember":{"name":"w","model":"$flash-high"}}""")
        assertEquals(SubagentRan("$flash-high"), worker.ran)
    }

    @Test
    fun `tells where a model comes from by the models of the session above`() {
        val magpie = HostModelProvider(
            id = "p1", name = "Magpie",
            models = listOf(
                ProviderModel("opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
                ProviderModel("workbuddy/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
            ),
        )
        val ran = SubagentRan("workbuddy/deepseek-v4.1-flash", "high")
        assertEquals(
            SubagentNames("DeepSeek V4.1 Flash", "High", ModelOrigin("Magpie", "workbuddy")),
            subagentNames(menus, ran, "p1", listOf(magpie)),
        )
        // On no provider, or on one without the model, it is one of the agent's own.
        val account = AgentAccount("account", "Max")
        assertEquals(SubagentNames("Sonnet 4.5"), subagentNames(menus, SubagentRan("sonnet"), "p1", listOf(magpie), account))
        assertNull(subagentNames(menus, ran, null, listOf(magpie), account).origin)

        val gateway: List<ConfigOption> = ModelJson.decodeFromString(
            """[{"id":"model","name":"Model","category":"model","type":"select","value":"opencode/glm-5","choices":[
                {"value":"opencode/glm-5","name":"GLM-5 · opencode","description":"via magpie"},
                {"value":"workbuddy/glm-5","name":"GLM-5 · workbuddy","description":"via magpie"}]}]""",
        )
        assertEquals(
            SubagentNames("GLM-5", origin = ModelOrigin("Magpie", "opencode")),
            subagentNames(gateway, SubagentRan("opencode/glm-5")),
        )
    }

    private fun session(id: String, parent: String?, status: String, more: String = ""): SessionSummary =
        ModelJson.decodeFromString(
            """{"id":"$id","agentId":"a","projectPath":"/p","status":"$status","createdAt":1000
            ${parent?.let { ""","parentId":"$it","origin":"subagent"""" }.orEmpty()}$more}""",
        )

    @Test
    fun `counts the sub-agents that run, nested ones too and archived ones never`() {
        val index = SubagentIndex(
            listOf(
                session("p", null, "ready"),
                session("run", "p", "running"),
                session("ask", "p", "awaiting_permission"),
                session("done", "p", "ready"),
                session("nested", "done", "starting"),
                session("old", "p", "running", ""","archivedAt":5"""),
                session("sub", null, "running", ""","parentId":"p""""),
            ),
        )
        assertEquals(listOf("run", "ask", "done", "nested"), index.of("p").map { it.id })
        assertEquals(3, index.runningCount("p"))
        assertEquals(1, index.runningCount("done"))
        assertEquals(0, index.runningCount("run"))
    }

    @Test
    fun `takes the larger of what is listed and what the agent reports, and ends in a loop`() {
        fun count(reported: Int) = SubagentIndex(
            listOf(
                session("p", null, "ready", ""","stillRunning":{"commands":4,"subagents":$reported}"""),
                session("run", "p", "running"),
            ),
        ).runningCount("p")
        assertEquals(1, count(0))
        assertEquals(3, count(3))
        val loop = SubagentIndex(listOf(session("a", "b", "running"), session("b", "a", "running")))
        assertEquals(1, loop.runningCount("a"))
    }

    @Test
    fun `times the first run from its start and a later one from its turn`() {
        val again = SubagentProgress(durationMs = 700.0)
        assertEquals(500.0, subagentElapsedMs(session("c", "p", "running"), null, 1500.0))
        assertNull(subagentElapsedMs(session("c", "p", "running"), again, 1500.0))
        val turn = session("c", "p", "running", ""","turnStartedAt":1400""")
        assertEquals(100.0, subagentElapsedMs(turn, again, 1500.0))
        assertEquals(700.0, subagentElapsedMs(session("c", "p", "ready"), again, 1500.0))
        assertNull(subagentElapsedMs(session("c", "p", "ready"), null, 1500.0))
    }
}
