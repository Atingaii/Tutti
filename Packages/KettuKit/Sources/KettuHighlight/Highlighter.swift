import Foundation
import SwiftTreeSitter
import Synchronization
import TreeSitterBash
import TreeSitterCSS
import TreeSitterGo
import TreeSitterHTML
import TreeSitterJSON
import TreeSitterJavaScript
import TreeSitterPython
import TreeSitterRust
import TreeSitterSwift
import TreeSitterTSX
import TreeSitterTypeScript
import TreeSitterYAML

/// The languages the file preview and diffs color.
public enum CodeLanguage: String, CaseIterable, Sendable {
  case typescript, tsx, javascript, python, go, rust, swift, json, yaml, bash, css, html

  /// The language a file's extension names, or nil to show it plain.
  public init?(path: String) {
    let name = (path as NSString).lastPathComponent.lowercased()
    switch (name as NSString).pathExtension {
    case "ts", "mts", "cts", "ets": self = .typescript
    case "tsx": self = .tsx
    case "js", "mjs", "cjs", "jsx": self = .javascript
    case "py", "pyi": self = .python
    case "go": self = .go
    case "rs": self = .rust
    case "swift": self = .swift
    case "json", "jsonc": self = .json
    case "yml", "yaml": self = .yaml
    case "sh", "bash", "zsh": self = .bash
    case "css": self = .css
    case "html", "htm": self = .html
    default:
      if [".bashrc", ".zshrc", ".profile"].contains(name) { self = .bash } else { return nil }
    }
  }

  /// The grammar a fence's language token names, by its name or a file extension.
  public init?(fenceLanguage: String?) {
    guard let name = fenceLanguage?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty
    else { return nil }
    if let language = CodeLanguage(rawValue: name) {
      self = language
      return
    }
    switch name {
    case "shell", "console", "shellsession", "shell-session", "sh", "zsh":
      self = .bash
    case "arkts":
      self = .typescript
    default:
      guard let language = CodeLanguage(path: "file.\(name)") else { return nil }
      self = language
    }
  }
}

/// A run of text and the capture that named it, such as `keyword` or `string.special`.
public struct HighlightSpan: Hashable, Sendable {
  public let range: NSRange
  public let name: String
}

/// Colors code with tree-sitter's grammars and their highlight queries.
public final class SyntaxHighlighter: Sendable {
  public static let shared = SyntaxHighlighter()

  private struct Grammar: @unchecked Sendable {
    let language: Language
    let query: Query
  }

  // Queries are read once per language; a Query is immutable after it is built.
  private let grammars = Mutex<[CodeLanguage: Grammar]>([:])

  public init() {}

  /// The spans to color, in order, less specific ones first so later ones win where they overlap.
  public func spans(in text: String, language: CodeLanguage) -> [HighlightSpan] {
    guard let grammar = grammar(language) else { return [] }
    // A parser is cheap and not thread-safe, so each call has its own.
    let parser = Parser()
    guard (try? parser.setLanguage(grammar.language)) != nil, let tree = parser.parse(text) else { return [] }
    let cursor = grammar.query.execute(in: tree)
    return cursor.resolve(with: .init(string: text)).highlights().map { HighlightSpan(range: $0.range, name: $0.name) }
  }

  private func grammar(_ language: CodeLanguage) -> Grammar? {
    if let cached = grammars.withLock({ $0[language] }) { return cached }
    guard let grammar = Self.load(language) else { return nil }
    grammars.withLock { $0[language] = grammar }
    return grammar
  }

  private static func load(_ language: CodeLanguage) -> Grammar? {
    let (pointer, sources): (OpaquePointer?, [(target: String, file: String)]) =
      switch language {
      // TypeScript's highlights add to JavaScript's, which the grammar does not repeat.
      case .typescript:
        (tree_sitter_typescript(), [("TreeSitterJavaScript", "highlights"), ("TreeSitterTypeScript", "highlights")])
      case .tsx:
        (
          tree_sitter_tsx(),
          [
            ("TreeSitterJavaScript", "highlights"), ("TreeSitterJavaScript", "highlights-jsx"),
            ("TreeSitterTSX", "highlights"),
          ]
        )
      case .javascript:
        (
          tree_sitter_javascript(),
          [("TreeSitterJavaScript", "highlights"), ("TreeSitterJavaScript", "highlights-jsx")]
        )
      case .python: (tree_sitter_python(), [("TreeSitterPython", "highlights")])
      case .go: (tree_sitter_go(), [("TreeSitterGo", "highlights")])
      case .rust: (tree_sitter_rust(), [("TreeSitterRust", "highlights")])
      case .swift: (tree_sitter_swift(), [("TreeSitterSwift", "highlights")])
      case .json: (tree_sitter_json(), [("TreeSitterJSON", "highlights")])
      case .yaml: (tree_sitter_yaml(), [("TreeSitterYAML", "highlights")])
      case .bash: (tree_sitter_bash(), [("TreeSitterBash", "highlights")])
      case .css: (tree_sitter_css(), [("TreeSitterCSS", "highlights")])
      case .html: (tree_sitter_html(), [("TreeSitterHTML", "highlights")])
      }
    guard let pointer else { return nil }
    let tsLanguage = Language(pointer)
    var text = ""
    for source in sources {
      guard let directory = queriesDirectory(target: source.target),
        let data = try? String(contentsOf: directory.appendingPathComponent(source.file + ".scm"), encoding: .utf8)
      else { return nil }
      text += data + "\n"
    }
    guard let query = try? Query(language: tsLanguage, data: Data(text.utf8)) else { return nil }
    return Grammar(language: tsLanguage, query: query)
  }

  private final class Marker {}

  /// A grammar package's queries, copied into a resource bundle named after its target. The
  /// bundle sits in the app's resources, or beside the test bundle under `swift test`.
  private static func queriesDirectory(target: String) -> URL? {
    let module = Bundle(for: Marker.self)
    let containers = [
      Bundle.main.resourceURL, Bundle.main.bundleURL, module.bundleURL.deletingLastPathComponent(), module.resourceURL,
    ]
    .compactMap { $0 }
    let files = FileManager.default
    for container in containers {
      guard let names = try? files.contentsOfDirectory(atPath: container.path) else { continue }
      for name in names where name.hasSuffix("_\(target).bundle") {
        let bundle = container.appendingPathComponent(name)
        for path in ["queries", "Contents/Resources/queries"] {
          let url = bundle.appendingPathComponent(path)
          if files.fileExists(atPath: url.path) { return url }
        }
      }
    }
    return nil
  }
}
