import SwiftUI

/// Code's colors, light and dark, in the thread's code blocks, diffs and files.
/// Resolves active theme syntax tokens first and falls back to Kettu's built-in palette.
/// SwiftUI resolves these off the main thread, so none of it may be main-actor isolated.
nonisolated enum CodeColors {
  enum Token: UInt8 {
    case plain, comment, keyword, constant, entity, function, tag, string, invalid
  }

  static let foreground = Color(themeTokens: ["text-primary"], light: 0x1F1F1F, dark: 0xF2F2F2)

  static func color(_ token: Token) -> Color {
    switch token {
    case .plain: foreground
    case .comment: comment
    case .keyword: keyword
    case .constant: constant
    case .entity: entity
    case .function: function
    case .tag: tag
    case .string: string
    case .invalid: invalid
    }
  }

  private static let comment = Color(themeTokens: ["syntax-comment"], light: 0x6B7785, dark: 0x7F8C98)
  private static let keyword = Color(themeTokens: ["syntax-keyword"], light: 0xAD3DA4, dark: 0xFF7AB2)
  private static let constant = Color(themeTokens: ["syntax-number"], light: 0x272AD8, dark: 0xD9C97C)
  private static let entity = Color(themeTokens: ["syntax-type", "text-primary"], light: 0x1F1F1F, dark: 0xF2F2F2)
  private static let function = Color(themeTokens: ["syntax-function"], light: 0x0F68A0, dark: 0x6BDFFF)
  private static let tag = Color(themeTokens: ["syntax-type", "syntax-function"], light: 0x0F68A0, dark: 0x6BDFFF)
  private static let string = Color(themeTokens: ["syntax-string"], light: 0xC41A16, dark: 0xFF8170)
  private static let invalid = Color(themeTokens: ["code-danger", "danger"], light: 0x82071E, dark: 0xFFA198)

  /// The token each tree-sitter capture is colored as; JSON keys as tags. Nil leaves
  /// the color of what the capture sits inside.
  private static let captures: [String: Token?] = [
    "comment": .comment,
    "keyword": .keyword, "operator": .plain, "escape": .keyword, "string.escape": .keyword,
    "character.special": .keyword, "punctuation.special": .keyword,
    "import": .keyword, "charset": .keyword, "media": .keyword, "keyframes": .keyword, "supports": .keyword,
    "string": .string, "string.special.key": .tag,
    "number": .constant, "boolean": .constant, "constant": .constant, "character": .constant,
    "attribute": .constant, "variable.builtin": .constant, "function.builtin": .constant, "type.builtin": .constant,
    "function": .function,
    "type": .entity, "constructor": .entity, "namespace": .entity, "module": .entity, "label": .entity,
    "tag": .tag, "tag.error": .invalid,
    "variable": .plain, "property": .plain, "punctuation": .plain,
    "embedded": Token?.none, "spell": Token?.none,
  ]

  /// A capture's token, or that of the nearest capture it extends: `keyword.control` is a keyword.
  static func token(_ capture: String) -> Token? {
    var name = Substring(capture)
    while true {
      if let token = captures[String(name)] { return token }
      guard let dot = name.lastIndex(of: ".") else { return nil }
      name = name[..<dot]
    }
  }

  /// A search match marked in its line: the desktop's `mark`, laid on the sheet.
  static let match = Color(themeTokens: ["mark"], light: 0xFBE8A7, dark: 0x5B4E2D)
}
