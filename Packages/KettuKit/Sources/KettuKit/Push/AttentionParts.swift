import Foundation

/// What a notification's text is made of, which newer hosts send next to the text so that this
/// device can write Kettu's own words in its own language. The command, the file, the reply and
/// the title are the ones the text has. They say nothing of what may be allowed: the host decides that.
public enum AttentionParts: Hashable, Sendable {
  /// A command: its first line, and how many more follow. Without `command` the agent did not give
  /// it, and `agentWords` is what it says of it, which may be anything but the command.
  case run(command: String?, moreLines: Int = 0, agentWords: String? = nil)
  /// A change of files: the first one, and how many more; `agentWords` as in `run`.
  case files(Change, file: String?, moreFiles: Int = 0, agentWords: String? = nil)
  /// Any other tool, by the name the text gives it.
  case use(tool: String)
  case ask(question: String)
  /// A request that says nothing about itself.
  case permission
  case turnEnded(Turn)

  public enum Change: String, Hashable, Sendable { case edit, delete, move }

  /// A turn that ended. With neither `reply` nor `reason`, only the text has the reply.
  public struct Turn: Hashable, Sendable {
    public enum Reason: String, Hashable, Sendable {
      case endTurn = "end_turn"
      case maxTokens = "max_tokens"
      case maxTurnRequests = "max_turn_requests"
      case refusal, cancelled
    }

    /// The session's title, without the words that say it is done.
    public var session: String
    public var isDone = false
    public var reply: String?
    public var reason: Reason?
    public var changedFiles = 0
    public var backgroundTasks = 0
  }

  /// The longest text a notification shows, as the hosts cut it.
  static let maxText = 400

  /// Nil for a kind this version does not know, and as soon as a field it knows is malformed: words
  /// made of the rest would say less than the text next to them.
  init?(json: JSONValue?) {
    guard let json, let made = try? Self.read(json) else { return nil }
    self = made
  }

  private struct Malformed: Error {}

  private static func read(_ json: JSONValue) throws -> AttentionParts? {
    func text(_ key: String) throws -> String? {
      guard let value = json[key] else { return nil }
      guard let text = value.stringValue, !text.isEmpty, text.utf16.count <= maxText else { throw Malformed() }
      return text
    }
    func count(_ key: String) throws -> Int {
      guard let value = json[key] else { return 0 }
      guard let count = value.intValue, count > 0 else { throw Malformed() }
      return count
    }
    switch json["kind"]?.stringValue {
    case "run":
      let command = try text("command")
      return .run(
        command: command, moreLines: command == nil ? 0 : try count("moreLines"), agentWords: try text("agentWords"))
    case "edit", "delete", "move":
      guard let change = json["kind"]?.stringValue.flatMap(Change.init(rawValue:)) else { return nil }
      let file = try text("file")
      return .files(
        change, file: file, moreFiles: file == nil ? 0 : try count("moreFiles"), agentWords: try text("agentWords"))
    case "use": return try text("tool").map { .use(tool: $0) }
    case "ask": return try text("question").map { .ask(question: $0) }
    case "permission": return .permission
    case "turn-ended":
      guard let session = try text("session") else { return nil }
      var turn = Turn(session: session)
      turn.isDone = json["done"]?.boolValue == true
      turn.reply = try text("reply")
      if let raw = try text("reason") {
        guard let reason = Turn.Reason(rawValue: raw) else { throw Malformed() }
        turn.reason = reason
      }
      turn.changedFiles = try count("changedFiles")
      turn.backgroundTasks = try count("backgroundTasks")
      return .turnEnded(turn)
    default: return nil
    }
  }

  /// The text in this device's language; nil when the parts cannot say all of it.
  var words: String? {
    switch self {
    case .run(let command?, let more, _):
      t("Wants to run \(more == 0 ? command : t("\(command) … and \(more) more lines"))")
    case .run(nil, _, let said?): t("Wants to run a command. The agent says: \(said)")
    case .run(nil, _, nil): t("Wants to run a command")
    case .files(let change, let file, let more, let said):
      (file.map { more == 0 ? $0 : t("\($0) and \(more) more files") } ?? said).map { target in
        switch change {
        case .edit: t("Wants to edit \(target)")
        case .delete: t("Wants to delete \(target)")
        case .move: t("Wants to move \(target)")
        }
      }
    case .use(let tool): t("Wants to use \(tool)")
    case .ask(let question): t("Asks: \(question)")
    case .permission: t("Asks for permission")
    case .turnEnded(let turn): turn.words
    }
  }
}

extension AttentionParts.Turn {
  var title: String { isDone ? t("\(session) · done") : session }

  fileprivate var words: String? {
    guard var words = reply ?? reason?.words else { return nil }
    if changedFiles > 0 { words = t("\(words) \(changedFiles) files changed.") }
    if backgroundTasks > 0 { words = "\(t("Replied, \(backgroundTasks) background tasks still running")) · \(words)" }
    return words
  }
}

extension AttentionParts.Turn.Reason {
  fileprivate var words: String {
    switch self {
    case .endTurn: t("Finished")
    case .cancelled: t("Cancelled")
    case .maxTokens: t("Stopped at the token limit")
    case .maxTurnRequests: t("Stopped at the request limit")
    case .refusal: t("The agent refused")
    }
  }
}

extension PushContent {
  /// The title and body with Kettu's own words in this device's language, or as the host sent them
  /// where it did not say what they are made of. What the parts say never decides on an answer.
  var shownText: (title: String?, body: String?) {
    guard let title, let body, let parts else { return (title, body) }
    // Words that would be cut may lose what the request is about, or the counts at the end.
    let words = parts.words.flatMap { $0.utf16.count <= AttentionParts.maxText ? $0 : nil } ?? body
    if case .turnEnded(let turn) = parts { return (turn.title, words) }
    return (title, words)
  }
}
