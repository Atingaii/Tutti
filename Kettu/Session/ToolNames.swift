import KettuKit
import SwiftUI

/// The MCP tool a tool call runs, read from the call's title as each agent writes it, so earlier
/// sessions are named the same way.
struct McpCall: Equatable {
  static let kettu = "kettu"

  let server: String
  let tool: String
  /// False when a script the agent ran called the tool, so the call's input is the script.
  let direct: Bool

  /// The tools a title names: one, or a comma-separated list as OpenCode titles a script that calls
  /// several; nil unless every part names one.
  static func of(_ title: String) -> [McpCall]? {
    let calls = title.split(separator: ",", omittingEmptySubsequences: false).map { one(String($0)) }
    guard !calls.isEmpty, calls.allSatisfy({ $0 != nil }) else { return nil }
    return calls.compactMap(\.self)
  }

  // Built once: a regex literal is parsed again each time it is evaluated.
  private static let claudeName = /mcp__(\S+?)__(\S+)/
  private static let colonName = /kettu\s*[:：]\s*([a-z0-9_]+)/
  private static let joinedName = /kettu([_.\/])([a-z0-9_]+)/

  private static func one(_ title: String) -> McpCall? {
    let name = title.trimmingCharacters(in: .whitespaces)
    // Claude Code and the agents that title a call as it does.
    if let match = name.wholeMatch(of: Self.claudeName) {
      return McpCall(server: String(match.1), tool: String(match.2), direct: true)
    }
    // Codex, Cline, dsh and Pi, with a full-width colon in Chinese.
    if let match = name.wholeMatch(of: Self.colonName) {
      return McpCall(server: kettu, tool: String(match.1), direct: true)
    }
    // A dot is OpenCode's Code Mode, whose script calls `tools.kettu.<tool>`.
    if let match = name.wholeMatch(of: Self.joinedName) {
      return McpCall(server: kettu, tool: String(match.2), direct: match.1 != ".")
    }
    return nil
  }
}

/// How a step names a call of an MCP tool: Kettu's own tools by what they do with the argument that
/// tells the call apart, another server's as `server: tool`.
struct ToolName: Equatable {
  /// The bold words: Kettu's tool's name, or `server:`.
  let name: String
  let target: String?
  /// The target is a path, an address or a command, drawn in mono.
  let mono: Bool
  let icon: ImageResource

  /// Where a call's target comes from: an argument as written, a path within the project, a list of
  /// words, or the session an id names.
  private enum Target {
    case arg(String, mono: Bool = false)
    case path(String)
    case list(String, separator: String)
    case session(String)
  }

  /// Each tool's name and targets, the first of its arguments the call gives. What the agent types
  /// is left out, since it may be a password.
  private static let tools: [String: (String.LocalizationValue, [Target])] = [
    "read_kettu_guide": ("Read Tutti guide", [.arg("topic")]),
    "call_kettu_tool": ("Look up Tutti tool", [.arg("tool", mono: true)]),
    "create_artifact": ("Create artifact", [.arg("title")]),
    "read_artifact": ("Read artifact", [.arg("path", mono: true)]),
    "update_artifact": ("Update artifact", [.arg("title")]),
    "list_artifacts": ("List artifacts", [.arg("query")]),
    "delete_artifact": ("Delete artifact", []),
    "list_artifact_versions": ("List artifact versions", []),
    "restore_artifact_version": ("Restore artifact version", []),
    "list_artifact_types": ("List artifact types", []),
    "read_artifact_type": ("Read artifact type", [.arg("reference"), .arg("type")]),
    "create_artifact_from_type": ("Create artifact from type", [.arg("title")]),
    "read_comments": ("Read comments", []),
    "reply_comment": ("Reply to comment", []),
    "resolve_comment": ("Resolve comment", []),
    "read_artifact_data": ("Read artifact data", [.arg("collection", mono: true)]),
    "write_artifact_data": ("Write artifact data", [.arg("collection", mono: true)]),
    "list_agents": ("List agents", []),
    "list_sessions": ("List sessions", [.arg("query")]),
    "get_session": ("Read session", [.session("id")]),
    "rename_session": ("Rename session", [.arg("title")]),
    "archive_session": ("Archive session", [.session("id")]),
    "start_session": ("Start session", [.arg("title")]),
    "read_session_history": ("Read session history", [.session("id")]),
    "send_message": ("Send message", [.session("id")]),
    "set_plan": ("Update plan", []),
    "report_problem": ("Draft problem report", [.arg("title")]),
    "browser_navigate": ("Open page", [.arg("url", mono: true)]),
    "browser_navigate_back": ("Go back", []),
    "browser_reload": ("Reload page", []),
    "browser_snapshot": ("Read page", []),
    "browser_click": ("Click on page", [.arg("element")]),
    "browser_type": ("Type on page", [.arg("element")]),
    "browser_press_key": ("Press key on page", [.arg("key", mono: true)]),
    "browser_scroll": ("Scroll page", []),
    "browser_select_option": ("Choose option on page", [.arg("element")]),
    "browser_take_screenshot": ("Browser screenshot", []),
    "browser_wait_for": ("Wait for page", [.arg("text"), .arg("text_gone")]),
    "browser_console_messages": ("Read console", []),
    "browser_network_requests": ("Read network requests", []),
    "browser_evaluate": ("Run script on page", []),
    "browser_ask_user": ("Ask for your help", [.arg("reason")]),
    "browser_tabs": ("Browser tabs", []),
    "device_list": ("List devices", []),
    "device_open": ("Open device", []),
    "device_close": ("Close device", []),
    "device_snapshot": ("Read device screen", []),
    "device_tap": ("Tap on device", []),
    "device_fill": ("Fill in on device", []),
    "device_type": ("Type on device", []),
    "device_scroll": ("Scroll on device", []),
    "device_swipe": ("Swipe on device", []),
    "device_press_button": ("Press device button", []),
    "device_rotate": ("Rotate device", []),
    "device_screenshot": ("Device screenshot", []),
    "device_install_app": ("Install app", [.path("path")]),
    "device_launch_app": ("Launch app", [.arg("app", mono: true)]),
    "device_terminate_app": ("Quit app", [.arg("app", mono: true)]),
    "device_open_url": ("Open link on device", [.arg("url", mono: true)]),
    "device_logs": ("Read device logs", []),
    "device_set_appearance": ("Set device appearance", []),
    "device_set_location": ("Set device location", []),
    "device_set_permission": ("Set app permission", [.arg("app", mono: true)]),
    "terminal_list": ("List terminals", []),
    "terminal_run": ("Run in terminal", [.arg("command", mono: true)]),
    "terminal_read": ("Read terminal", []),
    "terminal_wait": ("Wait for terminal", []),
    "terminal_input": ("Type in terminal", []),
    "terminal_stop": ("Stop terminal", []),
    "terminal_rename": ("Rename terminal", [.arg("name")]),
    "computer_list_apps": ("List apps", []),
    "computer_list_windows": ("List windows", []),
    "computer_get_window_state": ("Read window", [.arg("query")]),
    "computer_click": ("Click in app", []),
    "computer_type_text": ("Type in app", []),
    "computer_press_key": ("Press key in app", [.arg("key", mono: true)]),
    "computer_hotkey": ("Press shortcut", [.list("keys", separator: "+")]),
    "computer_scroll": ("Scroll in app", []),
    "computer_drag": ("Drag in app", []),
    "computer_invoke_menu": ("Choose menu item", [.list("path", separator: " \u{203A} ")]),
    "list_memories": ("List memories", []),
    "read_memory": ("Read memory", [.arg("id", mono: true)]),
    "remember": ("Remember", [.arg("title")]),
    "update_memory": ("Update memory", [.arg("title"), .arg("id", mono: true)]),
    "forget_memory": ("Forget memory", [.arg("id", mono: true)]),
    "marketplace_check": ("Check before publishing", [.path("path")]),
    "marketplace_publish": ("Publish to Marketplace", [.path("path")]),
    "marketplace_mine": ("List published", []),
    "marketplace_unlist": ("Unlist from Marketplace", [.arg("listing")]),
    "list_workflows": ("List workflows", []),
    "suggest_workflow": ("Suggest workflow", [.arg("title")]),
    "create_workflow": ("Create workflow", []),
    "report_step": ("Report step", [.arg("outcome")]),
    "pick_step_agents": ("Pick step agents", []),
    "find_settings": ("Find settings", [.arg("query")]),
    "open_settings": ("Open settings", [.arg("id", mono: true)]),
    "change_settings": ("Change settings", []),
    "ssh_list_servers": ("List managed SSH servers", [.arg("group"), .arg("query")]),
    "ssh_request_access": ("Request SSH access", [.list("servers", separator: ", ")]),
    "ssh_read_file": ("Read remote SSH file", [.arg("path", mono: true), .arg("server")]),
    "ssh_exec": ("Run SSH command", [.arg("command", mono: true)]),
    "request_file_access": ("Request file access", []),
    "request_decision": ("Ask you to pick", [.arg("title")]),
  ]

  /// The name of a call of an MCP tool, nil for any other call. `session` names a session by its id.
  static func of(_ tool: ToolEntry, projectPath: String?, session: (String) -> String?) -> ToolName? {
    guard let calls = McpCall.of(tool.title), let call = calls.first else { return nil }
    if calls.count > 1 {
      // A script that calls several tools is named by them all.
      let names = calls.map { $0.server == McpCall.kettu ? kettuName($0.tool) : "\($0.server): \($0.tool)" }
      return ToolName(name: names.joined(separator: ", "), target: nil, mono: false, icon: .mcp)
    }
    guard call.server == McpCall.kettu else {
      return ToolName(
        name: "\(call.server):", target: call.tool, mono: true, icon: call.server == "github" ? .github : .mcp)
    }
    let icon = icon(call.tool)
    guard let (_, targets) = tools[call.tool] else {
      // A plugin's tool: its own name in bold and the plugin after it.
      if let plugin = PluginToolName(call.tool) {
        return ToolName(name: plugin.tool, target: plugin.plugin, mono: false, icon: .puzzle)
      }
      return ToolName(name: call.tool, target: nil, mono: false, icon: icon)
    }
    let args = call.direct ? arguments(tool.rawInput) : [:]
    for target in targets {
      if let (text, mono) = value(target, args, projectPath: projectPath, session: session) {
        return ToolName(name: kettuName(call.tool), target: text, mono: mono, icon: icon)
      }
    }
    return ToolName(name: kettuName(call.tool), target: nil, mono: false, icon: icon)
  }

  private static func kettuName(_ tool: String) -> String {
    guard let (key, _) = tools[tool] else { return tool }
    return String(localized: key)
  }

  private static func icon(_ tool: String) -> ImageResource {
    switch tool {
    case "browser_take_screenshot", "device_screenshot": .screenshot
    case "set_plan": .plan
    case "list_agents", "pick_step_agents": .users
    case "report_problem": .bug
    case "request_file_access": .lock
    case "request_decision": .layers
    case "read_kettu_guide": .book
    case "call_kettu_tool": .search
    case _ where tool.contains("settings"): .settings
    case _ where tool.hasPrefix("browser_"): .globe
    case _ where tool.hasPrefix("device_"): .phone
    case _ where tool.hasPrefix("terminal_"): .terminal
    case _ where tool.hasPrefix("computer_"): .cursor
    case _ where tool.contains("artifact") || tool.contains("comment"): .artifacts
    case _ where tool.contains("session") || tool == "send_message": .subsession
    case _ where tool.contains("memor") || tool == "remember": .memory
    case _ where tool.hasPrefix("marketplace_"): .marketplace
    case _ where tool.hasPrefix("ssh_"): .server
    case _ where tool.contains("workflow") || tool.contains("step"): .workflow
    default: .mcp
    }
  }

  /// A call's arguments: the hosts keep its input as JSON, or as the command alone.
  private static func arguments(_ raw: String?) -> [String: Any] {
    guard let raw, let data = raw.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return raw.map { ["command": $0] } ?? [:] }
    return object
  }

  private static func words(_ value: Any?) -> String? {
    if let text = value as? String {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
    return nil
  }

  private static func value(
    _ target: Target, _ args: [String: Any], projectPath: String?, session: (String) -> String?
  ) -> (String, Bool)? {
    switch target {
    case .arg(let key, let mono):
      return words(args[key]).map { ($0, mono) }
    case .path(let key):
      guard let path = words(args[key]) else { return nil }
      return (ToolEntry.relative(path, to: projectPath), true)
    case .list(let key, let separator):
      guard let list = args[key] as? [Any] else { return nil }
      let parts = list.compactMap(words)
      return parts.isEmpty ? nil : (parts.joined(separator: separator), true)
    case .session(let key):
      return words(args[key]).flatMap(session).map { ($0, false) }
    }
  }
}

extension ToolEntry {
  /// A path as it reads within the project.
  static func relative(_ path: String, to projectPath: String?) -> String {
    guard let projectPath else { return path }
    let root = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
    if path.hasPrefix(root) { return String(path.dropFirst(root.count)) }
    // The host may resolve /tmp to /private/tmp on one side only.
    if path.hasPrefix("/private" + root) { return String(path.dropFirst(root.count + 8)) }
    if root.hasPrefix("/private/"), path.hasPrefix(String(root.dropFirst(8))) {
      return String(path.dropFirst(root.count - 8))
    }
    return path
  }
}

extension ToolEntry {
  /// What a step's row says: the verb, in the past once it is done, and what it acted on; an MCP
  /// tool by its name.
  func words(done: Bool, projectPath: String?, session: (String) -> String?) -> (
    verb: String, target: String?, mono: Bool
  ) {
    if let name = ToolName.of(self, projectPath: projectPath, session: session) {
      return (name.name, name.target, name.mono)
    }
    let verb: String? =
      switch toolKind {
      case .read: done ? String(localized: "Read") : String(localized: "Reading")
      case .edit: done ? String(localized: "Edited") : String(localized: "Editing")
      case .delete: done ? String(localized: "Deleted") : String(localized: "Deleting")
      case .move: done ? String(localized: "Moved") : String(localized: "Moving")
      case .search: done ? String(localized: "Searched") : String(localized: "Searching")
      case .execute: done ? String(localized: "Ran") : String(localized: "Running")
      case .fetch: done ? String(localized: "Fetched") : String(localized: "Fetching")
      case .think: done ? String(localized: "Thought") : String(localized: "Thinking")
      case .switchMode, .other: nil
      }
    guard let verb else { return (label ?? title, nil, false) }
    switch toolKind {
    case .read, .edit, .delete, .move:
      if let path { return (verb, Self.relative(path, to: projectPath), true) }
      // A title such as "Read File" says no more than the verb.
      let same = title.lowercased().hasPrefix(String(verb.lowercased().prefix(4)))
      return (verb, same ? nil : title, false)
    case .execute:
      return (verb, target.isEmpty ? nil : target, true)
    default:
      let text = target.trimmingCharacters(in: .whitespacesAndNewlines)
      return (verb, text.isEmpty || text == verb ? nil : text, true)
    }
  }
}

extension HostModel {
  /// A session's title, when this computer's list has it.
  func sessionTitle(_ id: String) -> String? { summary(id)?.shownTitle }
}
