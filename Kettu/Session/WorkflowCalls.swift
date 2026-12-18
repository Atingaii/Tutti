import KettuKit
import Observation
import SwiftUI

/// The calls of the workflow tools of Kettu's MCP server that the thread draws as cards: an
/// agent's suggestion to start a task, and a workflow it wrote. Read from what the call asked and
/// what Kettu answered, as the desktop reads them.
enum WorkflowCall {
  case suggestion
  case created

  /// The card a call is drawn as, once it ended: the host's card when it made one, which a
  /// workflow written to keep also shows; else, on a host before those cards, a suggestion only
  /// when it reads.
  static func of(_ tool: ToolEntry) -> WorkflowCall? {
    guard tool.permission == nil, let name = workflowTool(tool.title) else { return nil }
    switch name {
    case "suggest_workflow":
      let reads = SuggestionCards.cardId(of: tool) != nil || SuggestedWorkflowCall(tool) != nil
      return tool.status == .completed && reads ? .suggestion : nil
    case "create_workflow":
      if tool.status == .completed && SuggestionCards.cardId(of: tool) != nil { return .suggestion }
      return tool.status == .completed || tool.status == .failed ? .created : nil
    default:
      return nil
    }
  }

  /// Built once: a regex literal is parsed again each time it is evaluated, which the thread did for
  /// every tool call each time it was drawn.
  private static let toolPattern = /(?:mcp__kettu__|kettu\s*[:：]\s*|kettu[_.\/])?([a-z_]+)/

  /// The workflow tool a call's title names, `suggest_workflow` or `create_workflow`. Only a title
  /// with the word is matched against the pattern, since every step of a turn is asked each time
  /// the turn's rows are made.
  static func workflowTool(_ title: String) -> String? {
    guard title.contains("_workflow"), let name = toolName(title),
      name == "suggest_workflow" || name == "create_workflow"
    else { return nil }
    return name
  }

  /// Claude Code names a call `mcp__kettu__<tool>`, Codex `kettu: <tool>`, other agents their way.
  static func toolName(_ title: String) -> String? {
    let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = text.wholeMatch(of: toolPattern) else { return nil }
    return String(match.output.1)
  }

  /// The call's arguments, as the host kept them as JSON text.
  static func input(_ tool: ToolEntry) -> JSONObject {
    guard let raw = tool.rawInput?.data(using: .utf8),
      let value = try? JSONDecoder().decode(JSONValue.self, from: raw)
    else { return [:] }
    return value.objectValue ?? [:]
  }

  /// What Kettu answered in words, as the agent read it.
  static func resultText(_ tool: ToolEntry) -> String {
    tool.content.compactMap { if case .markdown(let text, _) = $0 { text } else { nil } }.joined(separator: "\n")
  }
}

/// What an agent's `suggest_workflow` asked for, read from the call on a host that keeps no card.
struct SuggestedWorkflowCall {
  var workflowId: String
  /// The workflow's name as Kettu gave it back, for when the library no longer has it.
  var workflowName: String?
  var task: String
  var title: String?
  var pace: Pace
  var paceReason: String?

  init?(_ tool: ToolEntry) {
    let input = WorkflowCall.input(tool)
    let given = tool.structured?["suggestion"]?.objectValue ?? [:]
    func text(_ value: JSONValue?) -> String? {
      guard let string = value?.stringValue, !string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
      return string
    }
    guard let workflowId = text(given["workflow_id"]) ?? text(input["workflow_id"]),
      let task = text(given["task"]) ?? text(input["task"]),
      let pace = (given["pace"] ?? input["pace"])?.stringValue.flatMap(Pace.init(rawValue:))
    else { return nil }
    self.workflowId = workflowId
    workflowName = text(given["workflow_name"])
    self.task = task
    title = text(given["title"]) ?? text(input["title"])
    self.pace = pace
    paceReason = text(given["pace_reason"]) ?? text(input["pace_reason"])
  }
}

/// What became of an agent's `create_workflow`: saved for approval, or refused with its problems.
enum SavedWorkflow {
  case saved(workflowId: String, name: String)
  case refused(problems: [String])

  init?(_ tool: ToolEntry) {
    let result = tool.structured
    if case .bool(true)? = result?["saved"], let id = result?["workflow_id"]?.stringValue,
      let name = result?["name"]?.stringValue
    {
      self = .saved(workflowId: id, name: name)
    } else if case .bool(false)? = result?["saved"], case .array(let problems)? = result?["problems"] {
      self = .refused(
        problems: problems.compactMap { problem in
          guard let message = problem["message"]?.stringValue else { return nil }
          guard let at = problem["at"]?.stringValue, !at.isEmpty else { return message }
          return "\(at): \(message)"
        })
    } else if tool.status == .failed {
      // A harness that passed on only Kettu's words lists each problem on a line of its own.
      let lines = WorkflowCall.resultText(tool).split(separator: "\n").filter { $0.hasPrefix("- ") }
      self = .refused(problems: lines.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) })
    } else {
      return nil
    }
  }
}

/// What the user answered on a workflow card, kept on this device only, as the desktop keeps it
/// per window: the host keeps no answer for a tool call, and a task it started names only the
/// session it came from. The latest 200 are kept.
@Observable
@MainActor
final class WorkflowCardAnswers {
  enum Answer: Codable, Equatable {
    case started(taskId: String)
    case declined
    /// A workflow to approve, put off with Not now.
    case later
  }

  private struct Kept: Codable {
    var key: String
    var answer: Answer
  }

  static let shared = WorkflowCardAnswers()
  private static let defaultsKey = "workflowCardAnswers"
  private static let kept = 200
  private var list: [Kept]

  private init() {
    let data = UserDefaults.standard.data(forKey: Self.defaultsKey)
    list = data.flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
  }

  private static func key(_ sessionId: String, _ entryId: String) -> String { "\(sessionId)/\(entryId)" }

  func answer(session sessionId: String, entry entryId: String) -> Answer? {
    let key = Self.key(sessionId, entryId)
    return list.last { $0.key == key }?.answer
  }

  func set(_ answer: Answer, session sessionId: String, entry entryId: String) {
    let key = Self.key(sessionId, entryId)
    list.removeAll { $0.key == key }
    list.append(Kept(key: key, answer: answer))
    if list.count > Self.kept { list.removeFirst(list.count - Self.kept) }
    if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
  }
}
