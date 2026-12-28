import Foundation

// What plugins add to the places that name things and to the composer, as the host speaks it
// (`src/shared/plugin-refs.ts`, `plugin-views.ts`, `agent-host.ts` and `thread.ts`): the sources of
// the `@` menu, the links in replies, Kettu's slash commands and roles, and what a message carries
// of them. A plugin's script only gives data; the app draws it.

// MARK: Commands and roles

/// Where a command Kettu keeps in a file comes from: a plugin, whose name qualifies its commands as
/// `name:command`, or the user's own folder.
public enum CommandOrigin: Hashable, Sendable, Codable {
  case plugin(id: String, name: String, title: String)
  case user

  private enum Keys: String, CodingKey { case kind, id, name, title }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    if try c.decode(String.self, forKey: .kind) == "plugin" {
      self = .plugin(
        id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
        title: try c.decodeIfPresent(String.self, forKey: .title) ?? (try c.decode(String.self, forKey: .name)))
    } else {
      self = .user
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .plugin(let id, let name, let title):
      try c.encode("plugin", forKey: .kind)
      try c.encode(id, forKey: .id)
      try c.encode(name, forKey: .name)
      try c.encode(title, forKey: .title)
    case .user:
      try c.encode("user", forKey: .kind)
    }
  }

  /// What qualifies a command's name where two share it: `name:command`.
  public var qualifier: String {
    switch self {
    case .plugin(_, let name, _): name
    case .user: "user"
    }
  }
}

/// Where a command in the slash list comes from; `kettu` is one the app itself provides.
public enum CommandSource: Hashable, Sendable, Codable {
  case plugin(id: String, name: String, title: String)
  case user
  case kettu

  public init(from decoder: any Decoder) throws {
    let kind = try decoder.container(keyedBy: CommandOrigin.Kind.self).decode(String.self, forKey: .kind)
    switch kind {
    case "kettu": self = .kettu
    default:
      switch try CommandOrigin(from: decoder) {
      case .plugin(let id, let name, let title): self = .plugin(id: id, name: name, title: title)
      case .user: self = .user
      }
    }
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .kettu:
      var c = encoder.container(keyedBy: CommandOrigin.Kind.self)
      try c.encode("kettu", forKey: .kind)
    case .plugin(let id, let name, let title):
      try CommandOrigin.plugin(id: id, name: name, title: title).encode(to: encoder)
    case .user: try CommandOrigin.user.encode(to: encoder)
    }
  }

  public init(_ origin: CommandOrigin) {
    switch origin {
    case .plugin(let id, let name, let title): self = .plugin(id: id, name: name, title: title)
    case .user: self = .user
    }
  }
}

extension CommandOrigin {
  fileprivate enum Kind: String, CodingKey { case kind }
}

/// One of Kettu's commands that a file holds, a plugin's or the user's own.
public struct KettuCommand: Hashable, Sendable, Codable {
  /// The command's own name, as its file names it.
  public var name: String
  public var description: String
  /// The arguments it takes, as `<file> [focus]`.
  public var inputHint: String?
  public var origin: CommandOrigin
}

/// A command of Kettu's as the host expanded it: the message the agent got in its place.
public struct CommandRun: Hashable, Sendable, Codable {
  /// The command's own name, without any plugin before it.
  public var name: String
  public var origin: CommandOrigin
  public var sent: String
}

extension [SlashCommand] {
  /// The slash list as the composer shows it: the commands of Kettu's that plugins and the user's
  /// folder hold, then the agent's. A name two of them share is listed for each, the agent's own as
  /// it is and a file command with its source before it, as `plugin:command`, which is what the
  /// host runs.
  public func merged(withKettu kettu: [KettuCommand]) -> [SlashCommand] {
    var seenAgent: Set<String> = []
    let uniqueAgent = filter { seenAgent.insert($0.name).inserted }
    var counts: [String: Int] = [:]
    for command in kettu { counts[command.name, default: 0] += 1 }
    let files = kettu.map { command in
      let clash = seenAgent.contains(command.name) || counts[command.name, default: 0] > 1
      return SlashCommand(
        name: clash ? "\(command.origin.qualifier):\(command.name)" : command.name,
        description: command.description, inputHint: command.inputHint, source: CommandSource(command.origin))
    }
    return files + uniqueAgent
  }
}

/// What a role suggests for the session it starts; each is a hint the person starting it may change.
public struct RoleSuggests: Hashable, Sendable, Codable {
  /// An agent's id, or a harness's id for the first agent of that harness.
  public var agent: String?
  /// A model's id or name as the agent lists it.
  public var model: String?
  public var effort: String?

  public init(agent: String? = nil, model: String? = nil, effort: String? = nil) {
    self.agent = agent
    self.model = model
    self.effort = effort
  }
}

extension RoleSuggests {
  /// The value of `option` that a suggested model or effort names: a choice whose value or name is
  /// it, else the first whose name or value holds it, ignoring case. Nil when nothing fits, so the
  /// agent's own choice stays.
  public static func choice(_ wanted: String?, in option: ConfigOption?) -> String? {
    guard let wanted = wanted?.trimmingCharacters(in: .whitespaces), !wanted.isEmpty,
      let choices = option?.choices
    else { return nil }
    if let exact = choices.first(where: {
      $0.value.caseInsensitiveCompare(wanted) == .orderedSame || $0.name.caseInsensitiveCompare(wanted) == .orderedSame
    }) {
      return exact.value
    }
    return choices.first {
      $0.name.localizedCaseInsensitiveContains(wanted) || $0.value.localizedCaseInsensitiveContains(wanted)
    }?.value
  }
}

/// One of Kettu's roles that a file holds, a plugin's or the user's own.
public struct KettuRole: Hashable, Sendable, Codable, Identifiable {
  /// Present on newer hosts for the user's own templates.
  public var version: String?
  /// What names it where a session starts as it: its own name, qualified when two share it.
  public var ref: String
  public var title: String
  public var description: String
  public var suggests: RoleSuggests
  public var origin: CommandOrigin

  public var id: String { ref }
}

// MARK: What a message carries

/// What one plugin attached to a message before it was sent.
public struct PluginAttached: Hashable, Sendable, Codable {
  public struct Item: Hashable, Sendable, Codable {
    public var title: String?
    public var text: String
    /// Why a mentioned item could not be added (`text` is then empty): the plugin did not answer in
    /// time, was unavailable, or answered with what was not content.
    public var failed: String?
  }

  public var pluginId: String
  /// The plugin's title.
  public var plugin: String
  public var items: [Item]

  /// What it added, which a message shows one tap away.
  public var added: [Item] { items.filter { $0.failed == nil } }
  public var missed: [Item] { items.filter { $0.failed != nil } }
}

/// A plugin denied a permission request, which the agent was told: the request is the command, or
/// the tool's title for any other request.
public struct PluginDenialEntry: Hashable, Sendable, Codable {
  public var id: String
  public var pluginId: String
  public var plugin: String
  public var request: String
  public var reason: String
  public var after: String?
}

/// An item a plugin's mention source offered that the user chose; the plugin adds its content to the
/// message when it is sent.
public struct PluginMentionRef: Hashable, Sendable {
  public var pluginId: String
  public var source: String
  public var item: String
  /// What the text names it by after the `@`.
  public var word: String
  public var name: String

  public init(pluginId: String, source: String, item: String, word: String, name: String) {
    self.pluginId = pluginId
    self.source = source
    self.item = item
    self.word = word
    self.name = name
  }
}

// MARK: `@` sources and link cards

/// An installed plugin as the composer and the thread know it: what it declares for them.
public struct PluginRefSource: Hashable, Sendable, Codable, Identifiable {
  public var pluginId: String
  /// The plugin's name, which its tile is drawn from.
  public var name: String
  /// The plugin's title as the thread names it.
  public var title: String
  /// The plugin's icon as a data URL.
  public var icon: String?
  public var mentions: [PluginMentionDecl]
  public var links: [PluginLinkDecl]

  public var id: String { pluginId }
}

/// Why a view, a source or a card did not come out.
public struct PluginViewError: Hashable, Sendable, Codable {
  /// `not_found`, `disabled`, `crashed`, `timeout`, `unavailable`, `failed` or `invalid`.
  public var code: String
  public var detail: String?
}

/// One item a mention source found.
public struct PluginMentionItem: Hashable, Sendable, Codable, Identifiable {
  /// What the plugin knows it by, at most 128 characters.
  public var id: String
  public var title: String
  public var subtitle: String?
  /// A short figure at the row's end, such as a state.
  public var end: String?
  public var icon: String?
  /// The word written after the `@`, with no space in it; made from the id or title when left out.
  public var word: String?
}

public enum PluginMentionResult: Hashable, Sendable, Decodable {
  case found([PluginMentionItem], truncated: Bool)
  case failed(PluginViewError)

  private enum Keys: String, CodingKey { case ok, items, truncated, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    if try c.decode(Bool.self, forKey: .ok) {
      self = .found(
        try c.decodeIfPresent([PluginMentionItem].self, forKey: .items) ?? [],
        truncated: try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false)
    } else {
      self = .failed(try c.decode(PluginViewError.self, forKey: .error))
    }
  }
}

public struct PluginViewBadge: Hashable, Sendable, Codable {
  public var text: String
  /// `neutral`, `info`, `success`, `warning` or `danger`.
  public var tone: String?
}

public struct PluginViewField: Hashable, Sendable, Codable {
  public var label: String
  public var value: String
  public var mono: Bool?
}

/// The card a link shows, and the label it is drawn with in a line.
public struct PluginLinkCard: Hashable, Sendable, Codable {
  public var label: String?
  public var title: String
  public var subtitle: String?
  public var icon: String?
  /// The first is the state in the card's head.
  public var badges: [PluginViewBadge]?
  public var fields: [PluginViewField]?
  /// Plain text.
  public var body: String?
}

public enum PluginLinkResult: Hashable, Sendable, Decodable {
  case card(PluginLinkCard)
  case failed(PluginViewError)

  private enum Keys: String, CodingKey { case ok, card, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    if try c.decode(Bool.self, forKey: .ok) {
      self = .card(try c.decode(PluginLinkCard.self, forKey: .card))
    } else {
      self = .failed(try c.decode(PluginViewError.self, forKey: .error))
    }
  }
}

// MARK: Words and patterns

public enum PluginMention {
  /// The most characters a word may have.
  public static let wordLimit = 40

  /// A mention word: letters and digits with `.`, `_`, `#`, `/` and `-` between them, so that it
  /// ends where a sentence's punctuation begins.
  private static var valid: Regex<Substring> { /[\p{L}\p{N}](?:[\p{L}\p{N}._#\/-]*[\p{L}\p{N}])?/ }

  private static func isWord(_ text: String) -> Bool {
    text.count <= wordLimit && text.wholeMatch(of: valid) != nil
  }

  /// The word an item is written as: its own when it is one, else made of its id, else its title.
  public static func word(for item: PluginMentionItem) -> String {
    for candidate in [item.word, item.id] {
      if let candidate, isWord(candidate) { return candidate }
    }
    let made = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacing(/[^\p{L}\p{N}._#\/-]+/, with: "-")
    let cut = String(made.prefix(wordLimit)).replacing(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/, with: "")
    return isWord(cut) ? cut : "item"
  }
}

/// A link pattern, `https://host/path`, which matches addresses and never runs as code. The host is
/// a name or `*.name`; each segment of the path is a literal, `*` for any one segment, `{name}` for
/// one segment, and a last `**` for the rest.
public struct PluginLinkPattern: Hashable, Sendable {
  enum Segment: Hashable, Sendable {
    case literal(String)
    case any
    case capture(String)
  }

  let host: String
  let segments: [Segment]
  let rest: Bool

  private static var hostName: Regex<Substring> { /(?:\*\.)?(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}/ }
  private static var literal: Regex<Substring> { /[A-Za-z0-9._~%:@!$&'()+,;=-]+/ }
  private static var captureName: Regex<Substring> { /[a-z][a-zA-Z0-9_]{0,31}/ }

  /// Reads a pattern; nil when it is not one.
  public init?(_ text: String) {
    guard text.count <= 200, text.hasPrefix("https://") else { return nil }
    let tail = String(text.dropFirst("https://".count))
    guard tail.firstMatch(of: /[?#\s\\]/) == nil else { return nil }
    let slash = tail.firstIndex(of: "/")
    let host = (slash.map { String(tail[..<$0]) } ?? tail).lowercased()
    guard host.wholeMatch(of: Self.hostName) != nil else { return nil }
    let path = slash.map { String(tail[tail.index(after: $0)...]) } ?? ""
    var parts = path.isEmpty ? [] : path.components(separatedBy: "/")
    if parts.count > 1, parts.last == "" { parts.removeLast() }
    guard parts.count <= 12 else { return nil }
    var segments: [Segment] = []
    var names: Set<String> = []
    var rest = false
    for (index, part) in parts.enumerated() {
      if part == "**" {
        guard index == parts.count - 1 else { return nil }
        rest = true
      } else if part == "*" {
        segments.append(.any)
      } else if part.hasPrefix("{"), part.hasSuffix("}") {
        let name = String(part.dropFirst().dropLast())
        guard name.wholeMatch(of: Self.captureName) != nil, names.insert(name).inserted, names.count <= 8 else {
          return nil
        }
        segments.append(.capture(name))
      } else if !part.isEmpty, part != ".", part != "..", part.count <= 100, part.wholeMatch(of: Self.literal) != nil {
        segments.append(.literal(part))
      } else {
        return nil
      }
    }
    self.host = host
    self.segments = segments
    self.rest = rest
  }

  private func covers(_ name: String) -> Bool {
    guard host.hasPrefix("*.") else { return name == host }
    let suffix = String(host.dropFirst())
    return name.hasSuffix(suffix) && name.count > suffix.count
  }

  /// What the pattern's `{name}` parts matched in an address, or nil when it is not one the pattern
  /// names. Only the host and the path count, and one trailing slash does not.
  public func match(_ url: URL) -> [String: String]? {
    guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
      let name = url.host?.lowercased(), covers(name)
    else { return nil }
    var parts = url.path.isEmpty || url.path == "/" ? [] : url.path.dropFirst().components(separatedBy: "/")
    if parts.count > 1, parts.last == "" { parts.removeLast() }
    guard parts.count >= segments.count, rest || parts.count == segments.count else { return nil }
    var found: [String: String] = [:]
    for (index, segment) in segments.enumerated() {
      let part = parts[index]
      guard !part.isEmpty else { return nil }
      switch segment {
      case .literal(let text): guard text == part else { return nil }
      case .capture(let key): found[key] = String((part.removingPercentEncoding ?? part).prefix(200))
      case .any: break
      }
    }
    return found
  }
}

extension PluginLinkDecl {
  /// Whether one of the kind's patterns names the address.
  public func matches(_ url: URL) -> Bool {
    patterns.contains { PluginLinkPattern($0)?.match(url) != nil }
  }
}

// MARK: A plugin's tool in a thread

/// A tool a plugin gives agents, as it is named on Kettu's tool service: its plugin's short name,
/// `__`, then its own, such as `release_tools__summary`.
public struct PluginToolName: Hashable, Sendable {
  /// The plugin's short name as words: "Release tools".
  public let plugin: String
  /// The tool's own name as words: "Summary".
  public let tool: String

  private static var shape: Regex<(Substring, Substring, Substring)> {
    /([a-z0-9_]{1,24})__([a-z][a-z0-9_]{0,23})/
  }

  public init?(_ name: String) {
    guard let match = name.wholeMatch(of: Self.shape) else { return nil }
    plugin = Self.words(String(match.1))
    tool = Self.words(String(match.2))
  }

  private static func words(_ name: String) -> String {
    let spaced = name.split(separator: "_").joined(separator: " ")
    return spaced.prefix(1).uppercased() + spaced.dropFirst()
  }
}
