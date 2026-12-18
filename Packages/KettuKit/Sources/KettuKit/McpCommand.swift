import Foundation

/// A server's command line as the desktop reads and writes it: words split on whitespace, with
/// single and double quotes and backslashes, and written back quoting only the words that need it.
public enum McpCommand {
  /// The words of a line, or nil when a quote is left open.
  public static func split(_ line: String) -> [String]? {
    var words: [String] = []
    var word = ""
    var has = false
    var quote: Character?
    var chars = Array(line)[...]
    while let char = chars.popFirst() {
      if let open = quote {
        if char == open {
          quote = nil
        } else if char == "\\", open == "\"", let next = chars.popFirst() {
          word.append(next)
        } else {
          word.append(char)
        }
      } else if char == "\"" || char == "'" {
        quote = char
        has = true
      } else if char == "\\", let next = chars.popFirst() {
        word.append(next)
        has = true
      } else if char.isWhitespace {
        if has { words.append(word) }
        word = ""
        has = false
      } else {
        word.append(char)
        has = true
      }
    }
    if quote != nil { return nil }
    if has { words.append(word) }
    return words
  }

  private static let plain = try! NSRegularExpression(pattern: "^[a-zA-Z0-9_./:@=+-]+$")

  /// The command and its arguments as one line that `split` reads back the same.
  public static func format(_ command: String, _ args: [String]) -> String {
    ([command] + args).map { word in
      let range = NSRange(word.startIndex..., in: word)
      if plain.firstMatch(in: word, range: range) != nil { return word }
      return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    .joined(separator: " ")
  }
}

extension McpSpec {
  /// A command server's command line, or a remote server's address.
  public var commandLine: String {
    if let url { return url }
    var args: [String] = []
    if case .array(let items)? = json["args"] { args = items.compactMap(\.stringValue) }
    return McpCommand.format(json["command"]?.stringValue ?? "", args)
  }

  /// This command server running `line` instead, or nil when the line has no command.
  public func running(_ line: String) -> McpSpec? {
    guard !isRemote, var object = json.objectValue, let words = McpCommand.split(line), let first = words.first
    else { return nil }
    object["command"] = .string(first)
    object["args"] = .array(words.dropFirst().map(JSONValue.string))
    return McpSpec(json: .object(object))
  }
}
