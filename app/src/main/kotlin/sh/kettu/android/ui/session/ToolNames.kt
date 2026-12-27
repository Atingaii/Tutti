package cn.sparkon.tutti.ui.session

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import sh.kettu.kit.model.PluginToolName
import sh.kettu.kit.model.ToolEntry
import java.util.Locale

/**
 * The MCP tool a tool call runs, parsed from the tool title as each agent writes it,
 * aligned 1:1 with iOS `ToolNames.swift`.
 */
internal data class McpCall(
    val server: String,
    val tool: String,
    /** False when a script the agent ran called the tool, so the call's input is the script. */
    val direct: Boolean,
) {
    companion object {
        const val KETTU = "kettu"

        private val CLAUDE_NAME = Regex("""^mcp__(\S+?)__(\S+)$""")
        private val COLON_NAME = Regex("""^kettu\s*[:：]\s*([a-z0-9_]+)$""")
        private val JOINED_NAME = Regex("""^kettu([_./])([a-z0-9_]+)$""")

        /**
         * Returns the MCP tool(s) a title names: one, or a comma-separated list (OpenCode Code Mode);
         * null unless every part names an MCP tool.
         */
        fun of(title: String): List<McpCall>? {
            val parts = title.split(',')
            if (parts.isEmpty()) return null
            val calls = ArrayList<McpCall>(parts.size)
            for (part in parts) {
                val parsed = one(part) ?: return null
                calls.add(parsed)
            }
            return calls
        }

        private fun one(raw: String): McpCall? {
            val name = raw.trim()
            if (name.isEmpty()) return null
            CLAUDE_NAME.matchEntire(name)?.let { m ->
                return McpCall(server = m.groupValues[1], tool = m.groupValues[2], direct = true)
            }
            COLON_NAME.matchEntire(name)?.let { m ->
                return McpCall(server = KETTU, tool = m.groupValues[1], direct = true)
            }
            JOINED_NAME.matchEntire(name)?.let { m ->
                return McpCall(server = KETTU, tool = m.groupValues[2], direct = m.groupValues[1] != ".")
            }
            return null
        }
    }
}

/**
 * Short localized display name, optional argument target, monospace hint, and icon for a tool call.
 */
internal data class ToolDisplayName(
    val name: String,
    val target: String?,
    val mono: Boolean,
    val icon: KettuIcon,
)

internal object ToolNames {
    private sealed class Target {
        data class Arg(val key: String, val mono: Boolean = false) : Target()
        data class Path(val key: String) : Target()
        data class JoinList(val key: String, val separator: String) : Target()
        data class Session(val key: String) : Target()
    }

    private data class ToolSpec(
        val key: String,
        val targets: List<Target> = emptyList(),
    )

    private val TOOLS: Map<String, ToolSpec> = mapOf(
        "read_kettu_guide" to ToolSpec("Read Kettu guide", listOf(Target.Arg("topic"))),
        "call_kettu_tool" to ToolSpec("Look up Kettu tool", listOf(Target.Arg("tool", mono = true))),
        "create_artifact" to ToolSpec("Create artifact", listOf(Target.Arg("title"))),
        "read_artifact" to ToolSpec("Read artifact", listOf(Target.Arg("path", mono = true))),
        "update_artifact" to ToolSpec("Update artifact", listOf(Target.Arg("title"))),
        "list_artifacts" to ToolSpec("List artifacts", listOf(Target.Arg("query"))),
        "delete_artifact" to ToolSpec("Delete artifact"),
        "list_artifact_versions" to ToolSpec("List artifact versions"),
        "restore_artifact_version" to ToolSpec("Restore artifact version"),
        "list_artifact_types" to ToolSpec("List artifact types"),
        "read_artifact_type" to ToolSpec("Read artifact type", listOf(Target.Arg("reference"), Target.Arg("type"))),
        "create_artifact_from_type" to ToolSpec("Create artifact from type", listOf(Target.Arg("title"))),
        "read_comments" to ToolSpec("Read comments"),
        "reply_comment" to ToolSpec("Reply to comment"),
        "resolve_comment" to ToolSpec("Resolve comment"),
        "read_artifact_data" to ToolSpec("Read artifact data", listOf(Target.Arg("collection", mono = true))),
        "write_artifact_data" to ToolSpec("Write artifact data", listOf(Target.Arg("collection", mono = true))),
        "list_agents" to ToolSpec("List agents"),
        "list_sessions" to ToolSpec("List sessions", listOf(Target.Arg("query"))),
        "get_session" to ToolSpec("Read session", listOf(Target.Session("id"))),
        "rename_session" to ToolSpec("Rename session", listOf(Target.Arg("title"))),
        "archive_session" to ToolSpec("Archive session", listOf(Target.Session("id"))),
        "start_session" to ToolSpec("Start session", listOf(Target.Arg("title"))),
        "read_session_history" to ToolSpec("Read session history", listOf(Target.Session("id"))),
        "send_message" to ToolSpec("Send message", listOf(Target.Session("id"))),
        "set_plan" to ToolSpec("Update plan"),
        "report_problem" to ToolSpec("Draft problem report", listOf(Target.Arg("title"))),
        "request_decision" to ToolSpec("Ask for decision", listOf(Target.Arg("title"))),
        "request_file_access" to ToolSpec("Request file access"),
        "browser_navigate" to ToolSpec("Open page", listOf(Target.Arg("url", mono = true))),
        "browser_navigate_back" to ToolSpec("Go back"),
        "browser_reload" to ToolSpec("Reload page"),
        "browser_snapshot" to ToolSpec("Read page"),
        "browser_click" to ToolSpec("Click on page", listOf(Target.Arg("element"))),
        "browser_type" to ToolSpec("Type on page", listOf(Target.Arg("element"))),
        "browser_press_key" to ToolSpec("Press key on page", listOf(Target.Arg("key", mono = true))),
        "browser_scroll" to ToolSpec("Scroll page"),
        "browser_select_option" to ToolSpec("Choose option on page", listOf(Target.Arg("element"))),
        "browser_take_screenshot" to ToolSpec("Browser screenshot"),
        "browser_wait_for" to ToolSpec("Wait for page", listOf(Target.Arg("text"), Target.Arg("text_gone"))),
        "browser_console_messages" to ToolSpec("Read console"),
        "browser_network_requests" to ToolSpec("Read network requests"),
        "browser_evaluate" to ToolSpec("Run script on page"),
        "browser_ask_user" to ToolSpec("Ask for your help", listOf(Target.Arg("reason"))),
        "browser_tabs" to ToolSpec("Browser tabs"),
        "device_list" to ToolSpec("List devices"),
        "device_open" to ToolSpec("Open device"),
        "device_close" to ToolSpec("Close device"),
        "device_snapshot" to ToolSpec("Read device screen"),
        "device_tap" to ToolSpec("Tap on device"),
        "device_fill" to ToolSpec("Fill in on device"),
        "device_type" to ToolSpec("Type on device"),
        "device_scroll" to ToolSpec("Scroll on device"),
        "device_swipe" to ToolSpec("Swipe on device"),
        "device_press_button" to ToolSpec("Press device button"),
        "device_rotate" to ToolSpec("Rotate device"),
        "device_screenshot" to ToolSpec("Device screenshot"),
        "device_install_app" to ToolSpec("Install app", listOf(Target.Path("path"))),
        "device_launch_app" to ToolSpec("Launch app", listOf(Target.Arg("app", mono = true))),
        "device_terminate_app" to ToolSpec("Quit app", listOf(Target.Arg("app", mono = true))),
        "device_open_url" to ToolSpec("Open link on device", listOf(Target.Arg("url", mono = true))),
        "device_logs" to ToolSpec("Read device logs"),
        "device_set_appearance" to ToolSpec("Set device appearance"),
        "device_set_location" to ToolSpec("Set device location"),
        "device_set_permission" to ToolSpec("Set app permission", listOf(Target.Arg("app", mono = true))),
        "terminal_list" to ToolSpec("List terminals"),
        "terminal_run" to ToolSpec("Run in terminal", listOf(Target.Arg("command", mono = true))),
        "terminal_read" to ToolSpec("Read terminal"),
        "terminal_wait" to ToolSpec("Wait for terminal"),
        "terminal_input" to ToolSpec("Type in terminal"),
        "terminal_stop" to ToolSpec("Stop terminal"),
        "terminal_rename" to ToolSpec("Rename terminal", listOf(Target.Arg("name"))),
        "computer_list_apps" to ToolSpec("List apps"),
        "computer_list_windows" to ToolSpec("List windows"),
        "computer_get_window_state" to ToolSpec("Read window", listOf(Target.Arg("query"))),
        "computer_click" to ToolSpec("Click in app"),
        "computer_type_text" to ToolSpec("Type in app"),
        "computer_press_key" to ToolSpec("Press key in app", listOf(Target.Arg("key", mono = true))),
        "computer_hotkey" to ToolSpec("Press shortcut", listOf(Target.JoinList("keys", "+"))),
        "computer_scroll" to ToolSpec("Scroll in app"),
        "computer_drag" to ToolSpec("Drag in app"),
        "computer_invoke_menu" to ToolSpec("Choose menu item", listOf(Target.JoinList("path", " \u203A "))),
        "list_memories" to ToolSpec("List memories"),
        "read_memory" to ToolSpec("Read memory", listOf(Target.Arg("id", mono = true))),
        "remember" to ToolSpec("Remember", listOf(Target.Arg("title"))),
        "update_memory" to ToolSpec("Update memory", listOf(Target.Arg("title"), Target.Arg("id", mono = true))),
        "forget_memory" to ToolSpec("Forget memory", listOf(Target.Arg("id", mono = true))),
        "marketplace_check" to ToolSpec("Check before publishing", listOf(Target.Path("path"))),
        "marketplace_publish" to ToolSpec("Publish to Marketplace", listOf(Target.Path("path"))),
        "marketplace_mine" to ToolSpec("List published"),
        "marketplace_unlist" to ToolSpec("Unlist from Marketplace", listOf(Target.Arg("listing"))),
        "list_workflows" to ToolSpec("List workflows"),
        "suggest_workflow" to ToolSpec("Suggest workflow", listOf(Target.Arg("title"))),
        "create_workflow" to ToolSpec("Create workflow"),
        "report_step" to ToolSpec("Report step", listOf(Target.Arg("outcome"))),
        "pick_step_agents" to ToolSpec("Pick step agents"),
        "find_settings" to ToolSpec("Find settings", listOf(Target.Arg("query"))),
        "open_settings" to ToolSpec("Open settings", listOf(Target.Arg("id", mono = true))),
        "change_settings" to ToolSpec("Change settings"),
        "ssh_list_servers" to ToolSpec("List managed SSH servers", listOf(Target.Arg("group"), Target.Arg("query"))),
        "ssh_request_access" to ToolSpec("Request SSH access", listOf(Target.JoinList("servers", ", "))),
        "ssh_read_file" to ToolSpec("Read remote SSH file", listOf(Target.Arg("path", mono = true), Target.Arg("server"))),
        "ssh_exec" to ToolSpec("Run SSH command", listOf(Target.Arg("command", mono = true))),
    )

    private val lenientJson = Json { ignoreUnknownKeys = true; isLenient = true }

    /** Resolves an MCP tool call into a short display name, target, monospace flag, and icon. */
    fun ofMcp(
        tool: ToolEntry,
        projectPath: String? = null,
        sessionTitleLookup: (String) -> String? = { null },
        projectRoots: List<String> = emptyList(),
    ): ToolDisplayName? {
        val calls = McpCall.of(tool.title) ?: return null
        val first = calls.firstOrNull() ?: return null
        if (calls.size > 1) {
            val names = calls.map { call ->
                if (call.server == McpCall.KETTU) kettuName(call.tool) else "${call.server}: ${call.tool}"
            }
            return ToolDisplayName(name = names.joinToString(", "), target = null, mono = false, icon = KettuIcon.Mcp)
        }
        if (first.server != McpCall.KETTU) {
            val icon = if (first.server.equals("github", ignoreCase = true)) KettuIcon.Github else KettuIcon.Mcp
            return ToolDisplayName(name = "${first.server}:", target = first.tool, mono = true, icon = icon)
        }
        val icon = iconForKettuTool(first.tool)
        val spec = TOOLS[first.tool]
        if (spec == null) {
            PluginToolName.parse(first.tool)?.let { plugin ->
                return ToolDisplayName(name = plugin.tool, target = plugin.plugin, mono = false, icon = KettuIcon.Puzzle)
            }
            return ToolDisplayName(name = first.tool, target = null, mono = false, icon = icon)
        }
        val args = if (first.direct) parseArgs(tool.rawInput) else emptyMap()
        for (target in spec.targets) {
            val resolved = resolveTarget(target, args, projectPath, projectRoots, sessionTitleLookup)
            if (resolved != null) {
                return ToolDisplayName(
                    name = KettuStrings.t(spec.key),
                    target = resolved.first,
                    mono = resolved.second,
                    icon = icon,
                )
            }
        }
        return ToolDisplayName(name = KettuStrings.t(spec.key), target = null, mono = false, icon = icon)
    }

    /**
     * Resolves any [ToolEntry] into short verb + target + mono + icon, matching iOS `ToolEntry.words`.
     */
    fun resolve(
        tool: ToolEntry,
        done: Boolean,
        projectPath: String? = null,
        sessionTitleLookup: (String) -> String? = { null },
        projectRoots: List<String> = emptyList(),
    ): ToolDisplayName {
        ofMcp(tool, projectPath, sessionTitleLookup, projectRoots)?.let { return it }

        val verb: String? = when (tool.toolKind) {
            ToolEntry.Kind.READ -> KettuStrings.t(if (done) "Read" else "Reading")
            ToolEntry.Kind.EDIT -> KettuStrings.t(if (done) "Edited" else "Editing")
            ToolEntry.Kind.DELETE -> KettuStrings.t(if (done) "Deleted" else "Deleting")
            ToolEntry.Kind.MOVE -> KettuStrings.t(if (done) "Moved" else "Moving")
            ToolEntry.Kind.SEARCH -> KettuStrings.t(if (done) "Searched" else "Searching")
            ToolEntry.Kind.EXECUTE -> KettuStrings.t(if (done) "Ran" else "Running")
            ToolEntry.Kind.FETCH -> KettuStrings.t(if (done) "Fetched" else "Fetching")
            ToolEntry.Kind.THINK -> KettuStrings.t(if (done) "Thought" else "Thinking")
            ToolEntry.Kind.SWITCH_MODE, ToolEntry.Kind.OTHER -> null
        }
        val fallbackIcon = defaultIcon(tool.toolKind)
        if (verb == null) {
            val fallbackName = tool.label?.takeIf { it.isNotBlank() } ?: tool.title.ifBlank { tool.toolKind.rawValue }
            return ToolDisplayName(name = fallbackName, target = null, mono = false, icon = fallbackIcon)
        }

        val firstPath = tool.locations.firstOrNull()?.path?.takeIf { it.isNotBlank() }
        return when (tool.toolKind) {
            ToolEntry.Kind.READ, ToolEntry.Kind.EDIT, ToolEntry.Kind.DELETE, ToolEntry.Kind.MOVE -> {
                if (firstPath != null) {
                    ToolDisplayName(verb, relativePath(firstPath, projectPath, projectRoots), mono = true, icon = fallbackIcon)
                } else {
                    val lowerTitle = tool.title.lowercase(Locale.ROOT)
                    val prefix = verb.lowercase(Locale.ROOT).take(4)
                    val redundant = prefix.isNotEmpty() && lowerTitle.startsWith(prefix)
                    ToolDisplayName(verb, if (redundant) null else tool.title.takeIf { it.isNotBlank() }, mono = false, icon = fallbackIcon)
                }
            }
            ToolEntry.Kind.EXECUTE -> {
                val cmd = tool.rawInput?.let(::extractCommandPreview)
                    ?: tool.title.takeIf { it.isNotBlank() && !it.equals(verb, ignoreCase = true) }
                ToolDisplayName(verb, cmd, mono = true, icon = fallbackIcon)
            }
            else -> {
                val rawTarget = extractGenericTarget(tool)?.trim()
                val cleaned = rawTarget?.takeIf { it.isNotEmpty() && !it.equals(verb, ignoreCase = true) }
                ToolDisplayName(verb, cleaned, mono = true, icon = fallbackIcon)
            }
        }
    }

    /** True when [tool] is a workflow step-check tool (`report_step` or `pick_step_agents`). */
    fun isStepCheckTool(tool: ToolEntry): Boolean {
        val calls = McpCall.of(tool.title) ?: return false
        val first = calls.singleOrNull() ?: return false
        return first.server == McpCall.KETTU && (first.tool == "report_step" || first.tool == "pick_step_agents")
    }

    internal fun kettuName(tool: String): String {
        val spec = TOOLS[tool] ?: return tool
        return KettuStrings.t(spec.key)
    }

    internal fun relativePath(
        path: String,
        projectPath: String?,
        projectRoots: List<String> = emptyList(),
    ): String {
        if (projectPath.isNullOrBlank() && projectRoots.isEmpty()) return path
        return displayPathRelativeToProject(
            path = path,
            projectFolder = projectPath.orEmpty(),
            projectRoots = projectRoots,
        )
    }

    private fun iconForKettuTool(tool: String): KettuIcon = when {
        tool == "browser_take_screenshot" || tool == "device_screenshot" -> KettuIcon.Screenshot
        tool == "set_plan" -> KettuIcon.Plan
        tool == "list_agents" || tool == "pick_step_agents" -> KettuIcon.Users
        tool == "report_problem" -> KettuIcon.Bug
        tool == "read_kettu_guide" -> KettuIcon.Book
        tool == "call_kettu_tool" -> KettuIcon.Search
        tool == "request_decision" -> KettuIcon.Shapes
        tool == "request_file_access" -> KettuIcon.Lock
        "settings" in tool -> KettuIcon.Settings
        tool.startsWith("browser_") -> KettuIcon.Globe
        tool.startsWith("device_") -> KettuIcon.Phone
        tool.startsWith("terminal_") -> KettuIcon.Terminal
        tool.startsWith("computer_") -> KettuIcon.Cursor
        "artifact" in tool || "comment" in tool -> KettuIcon.Artifacts
        "session" in tool || tool == "send_message" -> KettuIcon.Subsession
        "memor" in tool || tool == "remember" -> KettuIcon.Memory
        tool.startsWith("marketplace_") -> KettuIcon.Marketplace
        tool.startsWith("ssh_") -> KettuIcon.Server
        "workflow" in tool || "step" in tool -> KettuIcon.Workflow
        else -> KettuIcon.Mcp
    }

    private fun defaultIcon(kind: ToolEntry.Kind): KettuIcon = when (kind) {
        ToolEntry.Kind.READ -> KettuIcon.FileView
        ToolEntry.Kind.EDIT -> KettuIcon.FileEdit
        ToolEntry.Kind.DELETE -> KettuIcon.Trash
        ToolEntry.Kind.MOVE -> KettuIcon.Folder
        ToolEntry.Kind.SEARCH -> KettuIcon.Search
        ToolEntry.Kind.EXECUTE -> KettuIcon.Terminal
        ToolEntry.Kind.FETCH -> KettuIcon.Globe
        ToolEntry.Kind.THINK -> KettuIcon.Think
        ToolEntry.Kind.SWITCH_MODE -> KettuIcon.Sliders
        ToolEntry.Kind.OTHER -> KettuIcon.Wrench
    }

    private fun parseArgs(rawInput: String?): Map<String, Any?> {
        if (rawInput.isNullOrBlank()) return emptyMap()
        val parsed = runCatching { lenientJson.parseToJsonElement(rawInput) as? JsonObject }.getOrNull()
        if (parsed != null) {
            return parsed.entries.associate { (k, v) -> k to unwrapJson(v) }
        }
        return mapOf("command" to rawInput.trim())
    }

    private fun unwrapJson(el: kotlinx.serialization.json.JsonElement): Any? = when (el) {
        is JsonPrimitive -> if (el.isString) el.content else el.content
        is JsonArray -> el.mapNotNull { (it as? JsonPrimitive)?.content }
        else -> null
    }

    private fun words(value: Any?): String? {
        val text = (value as? String)?.trim() ?: return null
        return text.ifEmpty { null }
    }

    private fun resolveTarget(
        target: Target,
        args: Map<String, Any?>,
        projectPath: String?,
        projectRoots: List<String>,
        sessionTitleLookup: (String) -> String?,
    ): Pair<String, Boolean>? = when (target) {
        is Target.Arg -> words(args[target.key])?.let { it to target.mono }
        is Target.Path -> words(args[target.key])?.let { relativePath(it, projectPath, projectRoots) to true }
        is Target.JoinList -> {
            val list = (args[target.key] as? List<*>)?.mapNotNull { words(it) }.orEmpty()
            if (list.isEmpty()) null else list.joinToString(target.separator) to true
        }
        is Target.Session -> words(args[target.key])?.let { sid ->
            sessionTitleLookup(sid)?.takeIf { it.isNotBlank() }?.let { it to false }
        }
    }

    private fun extractCommandPreview(rawInput: String): String? {
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) return null
        if (trimmed.startsWith("{")) {
            val obj = runCatching { lenientJson.parseToJsonElement(trimmed) as? JsonObject }.getOrNull()
            val cmd = (obj?.get("command") as? JsonPrimitive)?.content
                ?: (obj?.get("cmd") as? JsonPrimitive)?.content
            if (!cmd.isNullOrBlank()) return cmd.lineSequence().firstOrNull { it.isNotBlank() }?.trim()?.take(80)
        }
        return trimmed.lineSequence().firstOrNull { it.isNotBlank() }?.trim()?.take(80)
    }

    private fun extractGenericTarget(tool: ToolEntry): String? {
        val trimmed = tool.rawInput?.trim()
        if (!trimmed.isNullOrEmpty() && trimmed.startsWith("{")) {
            val obj = runCatching { lenientJson.parseToJsonElement(trimmed) as? JsonObject }.getOrNull()
            for (key in listOf("query", "pattern", "url", "path", "file_path", "target")) {
                val v = (obj?.get(key) as? JsonPrimitive)?.content?.trim()
                if (!v.isNullOrEmpty()) return v.take(80)
            }
        }
        return tool.locations.firstOrNull()?.path
            ?: tool.title.takeIf { it.isNotBlank() }
    }
}
