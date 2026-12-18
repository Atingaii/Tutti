import Foundation

/// Zero-eval pure recursive-descent AST expression evaluator, template interpolator, and condition
/// matcher for GenUI cards, mirroring `src/shared/genui.ts` in the host protocol.
public enum GenUiEvaluator {
  /// Maximum expression length accepted by the tokenizer.
  public static let maxExprChars = 256
  /// Maximum AST evaluation steps permitted per expression.
  private static let maxExprNodes = 128
  /// Forbidden JavaScript prototype keys rejected unconditionally.
  private static let forbiddenKeys: Set<String> = ["__proto__", "constructor", "prototype"]

  private enum TokenKind: Equatable {
    case num
    case str
    case id
    case op
    case lparen
    case rparen
    case comma
    case qmark
    case colon
    case dot
    case eof
  }

  private struct Token: Equatable {
    let kind: TokenKind
    let value: String
  }

  /// Evaluates a declarative expression against `state`. Returns `nil` when syntax is invalid,
  /// forbidden keys are referenced, or an unknown function is invoked.
  public static func evaluate(_ expr: String, state: GenUiState) -> GenUiValue? {
    let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let tokens = tokenize(trimmed) else { return nil }
    var parser = Parser(tokens: tokens, state: state)
    let result = parser.parseTernary()
    guard !parser.failed, parser.peek().kind == .eof else { return nil }
    if case .number(let n) = result {
      return .number(n.isFinite ? n : 0)
    }
    return result
  }

  /// Replaces `{{expr}}` tokens inside `template` using `evaluate(_:state:)`.
  public static func interpolate(_ template: String, state: GenUiState) -> String {
    guard template.contains("{{") else { return template }
    var output = ""
    output.reserveCapacity(template.count)
    var index = template.startIndex
    while index < template.endIndex {
      if template[index...].hasPrefix("{{") {
        let exprStart = template.index(index, offsetBy: 2)
        if let closeRange = template.range(of: "}}", range: exprStart..<template.endIndex) {
          let raw = String(template[exprStart..<closeRange.lowerBound])
          // Match TS regex `\{\{([^}]{1,256})\}\}`: non-empty, no inner `}`, at most 256 chars.
          if !raw.isEmpty, raw.count <= maxExprChars, !raw.contains("}") {
            if let evaluated = evaluate(raw, state: state), evaluated != .null {
              output.append(evaluated.displayString)
            }
            index = closeRange.upperBound
            continue
          }
        }
      }
      output.append(template[index])
      index = template.index(after: index)
    }
    return output
  }

  /// Evaluates a declarative `visibleWhen` or `disabledWhen` condition against `state`.
  public static func evaluateCondition(_ condition: GenUiVisibleWhen?, state: GenUiState) -> Bool {
    guard let condition else { return true }
    guard !forbiddenKeys.contains(condition.key) else { return false }
    let value = state[condition.key] ?? .null
    if let eq = condition.eq, value != eq { return false }
    if let neq = condition.neq, value == neq { return false }
    if let truthy = condition.truthy, value.isTruthy != truthy { return false }
    if let inValues = condition.inValues, !inValues.contains(value) { return false }
    return true
  }

  // MARK: - Tokenizer

  private static func tokenize(_ source: String) -> [Token]? {
    guard source.count <= maxExprChars else { return nil }
    let chars = Array(source)
    var tokens: [Token] = []
    var i = 0

    func isDigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
    func isIdentStart(_ ch: Character) -> Bool {
      (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || ch == "_"
    }
    func isIdentCont(_ ch: Character) -> Bool { isIdentStart(ch) || isDigit(ch) }

    while i < chars.count {
      let ch = chars[i]
      if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
        i += 1
        continue
      }
      if isDigit(ch) || (ch == "." && i + 1 < chars.count && isDigit(chars[i + 1])) {
        let start = i
        var sawDot = false
        while i < chars.count {
          let c = chars[i]
          if isDigit(c) {
            i += 1
          } else if c == "." && !sawDot {
            sawDot = true
            i += 1
          } else {
            break
          }
        }
        tokens.append(Token(kind: .num, value: String(chars[start..<i])))
        continue
      }
      if ch == "'" || ch == "\"" {
        let quote = ch
        i += 1
        var out = ""
        var closed = false
        while i < chars.count {
          let c = chars[i]
          if c == "\\", i + 1 < chars.count {
            out.append(chars[i + 1])
            i += 2
            continue
          }
          if c == quote {
            closed = true
            i += 1
            break
          }
          out.append(c)
          i += 1
        }
        guard closed else { return nil }
        tokens.append(Token(kind: .str, value: out))
        continue
      }
      if isIdentStart(ch) {
        let start = i
        i += 1
        while i < chars.count, isIdentCont(chars[i]) {
          i += 1
        }
        tokens.append(Token(kind: .id, value: String(chars[start..<i])))
        continue
      }
      if i + 1 < chars.count {
        let two = String([ch, chars[i + 1]])
        if two == "==" || two == "!=" || two == "<=" || two == ">=" || two == "&&" || two == "||" {
          tokens.append(Token(kind: .op, value: two))
          i += 2
          continue
        }
      }
      switch ch {
      case "+", "-", "*", "/", "%", "<", ">", "!":
        tokens.append(Token(kind: .op, value: String(ch)))
        i += 1
      case "(":
        tokens.append(Token(kind: .lparen, value: "("))
        i += 1
      case ")":
        tokens.append(Token(kind: .rparen, value: ")"))
        i += 1
      case ",":
        tokens.append(Token(kind: .comma, value: ","))
        i += 1
      case "?":
        tokens.append(Token(kind: .qmark, value: "?"))
        i += 1
      case ":":
        tokens.append(Token(kind: .colon, value: ":"))
        i += 1
      case ".":
        tokens.append(Token(kind: .dot, value: "."))
        i += 1
      default:
        return nil
      }
    }
    tokens.append(Token(kind: .eof, value: ""))
    return tokens
  }

  // MARK: - Recursive-Descent Parser

  private struct Parser {
    let tokens: [Token]
    let state: GenUiState
    var pos = 0
    var steps = 0
    var failed = false

    func peek() -> Token {
      pos < tokens.count ? tokens[pos] : Token(kind: .eof, value: "")
    }

    mutating func consume() -> Token {
      guard pos < tokens.count else { return Token(kind: .eof, value: "") }
      let tok = tokens[pos]
      pos += 1
      return tok
    }

    mutating func fail() -> GenUiValue {
      failed = true
      return .null
    }

    mutating func step() -> Bool {
      if failed { return false }
      steps += 1
      if steps > GenUiEvaluator.maxExprNodes {
        failed = true
        return false
      }
      return true
    }

    mutating func parseTernary() -> GenUiValue {
      guard step() else { return .null }
      let cond = parseOr()
      if failed { return .null }
      if peek().kind == .qmark {
        _ = consume()
        let whenTrue = parseTernary()
        if failed || peek().kind != .colon { return fail() }
        _ = consume()
        let whenFalse = parseTernary()
        if failed { return .null }
        return cond.isTruthy ? whenTrue : whenFalse
      }
      return cond
    }

    mutating func parseOr() -> GenUiValue {
      var left = parseAnd()
      while !failed, peek().kind == .op, peek().value == "||" {
        guard step() else { return .null }
        _ = consume()
        let right = parseAnd()
        left = left.isTruthy ? left : right
      }
      return left
    }

    mutating func parseAnd() -> GenUiValue {
      var left = parseEquality()
      while !failed, peek().kind == .op, peek().value == "&&" {
        guard step() else { return .null }
        _ = consume()
        let right = parseEquality()
        left = left.isTruthy ? right : left
      }
      return left
    }

    mutating func parseEquality() -> GenUiValue {
      var left = parseComparison()
      while !failed, peek().kind == .op, peek().value == "==" || peek().value == "!=" {
        guard step() else { return .null }
        let op = consume().value
        let right = parseComparison()
        left = .bool(op == "==" ? left == right : left != right)
      }
      return left
    }

    mutating func parseComparison() -> GenUiValue {
      var left = parseAdditive()
      while !failed, peek().kind == .op,
        peek().value == "<" || peek().value == "<=" || peek().value == ">" || peek().value == ">="
      {
        guard step() else { return .null }
        let op = consume().value
        let right = parseAdditive()
        let a = left.numericCoercion
        let b = right.numericCoercion
        let result: Bool =
          switch op {
          case "<": a < b
          case "<=": a <= b
          case ">": a > b
          default: a >= b
          }
        left = .bool(result)
      }
      return left
    }

    mutating func parseAdditive() -> GenUiValue {
      var left = parseMultiplicative()
      while !failed, peek().kind == .op, peek().value == "+" || peek().value == "-" {
        guard step() else { return .null }
        let op = consume().value
        let right = parseMultiplicative()
        if failed { return .null }
        if op == "+", case .string = left {
          left = .string(left.displayString + right.displayString)
        } else if op == "+", case .string = right {
          left = .string(left.displayString + right.displayString)
        } else {
          let a = left.numericCoercion
          let b = right.numericCoercion
          left = .number(op == "+" ? a + b : a - b)
        }
      }
      return left
    }

    mutating func parseMultiplicative() -> GenUiValue {
      var left = parseUnary()
      while !failed, peek().kind == .op,
        peek().value == "*" || peek().value == "/" || peek().value == "%"
      {
        guard step() else { return .null }
        let op = consume().value
        let right = parseUnary()
        if failed { return .null }
        let a = left.numericCoercion
        let b = right.numericCoercion
        if op == "*" {
          left = .number(a * b)
        } else if op == "/" {
          left = .number(b == 0 ? 0 : a / b)
        } else {
          left = .number(b == 0 ? 0 : a.truncatingRemainder(dividingBy: b))
        }
      }
      return left
    }

    mutating func parseUnary() -> GenUiValue {
      guard step() else { return .null }
      if peek().kind == .op, peek().value == "-" || peek().value == "+" || peek().value == "!" {
        let op = consume().value
        let val = parseUnary()
        if failed { return .null }
        if op == "!" { return .bool(!val.isTruthy) }
        return .number(op == "-" ? -val.numericCoercion : val.numericCoercion)
      }
      return parsePrimary()
    }

    mutating func parsePrimary() -> GenUiValue {
      guard step() else { return .null }
      let tok = peek()
      switch tok.kind {
      case .num:
        _ = consume()
        if let parsed = Double(tok.value), parsed.isFinite {
          return .number(parsed)
        }
        return .number(0)

      case .str:
        _ = consume()
        return .string(tok.value)

      case .lparen:
        _ = consume()
        let inner = parseTernary()
        if failed || peek().kind != .rparen { return fail() }
        _ = consume()
        return inner

      case .id:
        _ = consume()
        if tok.value == "true" { return .bool(true) }
        if tok.value == "false" { return .bool(false) }
        if tok.value == "null" { return .null }

        // Function invocation against the strict safe allowlist.
        if peek().kind == .lparen {
          guard GenUiEvaluator.isAllowedFunction(tok.value) else { return fail() }
          _ = consume()
          var args: [GenUiValue] = []
          if peek().kind != .rparen {
            while true {
              args.append(parseTernary())
              if failed { return .null }
              if peek().kind == .comma {
                _ = consume()
                continue
              }
              break
            }
          }
          if peek().kind != .rparen { return fail() }
          _ = consume()
          return GenUiEvaluator.invokeFunction(tok.value, args: args)
        }

        if GenUiEvaluator.forbiddenKeys.contains(tok.value) { return fail() }

        // Support dotted state keys and `.length` on array/string values.
        var key = tok.value
        var value = state[key] ?? .null
        while peek().kind == .dot {
          _ = consume()
          let prop = consume()
          if prop.kind != .id || GenUiEvaluator.forbiddenKeys.contains(prop.value) {
            return fail()
          }
          if prop.value == "length" {
            switch value {
            case .stringArray(let items):
              value = .number(Double(items.count))
              continue
            case .string(let text):
              value = .number(Double(text.utf16.count))
              continue
            default:
              break
            }
          }
          key = "\(key).\(prop.value)"
          value = state[key] ?? .null
        }
        return value

      default:
        return fail()
      }
    }
  }

  // MARK: - Safe Allowlisted Helpers

  private static let allowedFunctions: Set<String> = [
    "round", "floor", "ceil", "abs", "min", "max", "clamp",
    "count", "len", "sum", "includes", "if", "formatNum",
  ]

  private static func isAllowedFunction(_ name: String) -> Bool {
    allowedFunctions.contains(name)
  }

  /// JavaScript-compatible `Math.round` (rounds half toward +infinity).
  private static func jsRound(_ x: Double) -> Double {
    guard x.isFinite else { return 0 }
    let result = Foundation.floor(x + 0.5)
    return result == 0 ? 0 : result
  }

  private static func invokeFunction(_ name: String, args: [GenUiValue]) -> GenUiValue {
    func arg(_ index: Int) -> GenUiValue { index < args.count ? args[index] : .null }

    switch name {
    case "round":
      let n = arg(0).numericCoercion
      if args.count < 2 { return .number(jsRound(n)) }
      let d = Swift.max(0, Swift.min(6, Int(trunc(arg(1).numericCoercion))))
      let factor = pow(10.0, Double(d))
      return .number(jsRound(n * factor) / factor)

    case "floor":
      return .number(Foundation.floor(arg(0).numericCoercion))

    case "ceil":
      return .number(Foundation.ceil(arg(0).numericCoercion))

    case "abs":
      return .number(Swift.abs(arg(0).numericCoercion))

    case "min":
      guard !args.isEmpty else { return .number(0) }
      return .number(args.map(\.numericCoercion).min() ?? 0)

    case "max":
      guard !args.isEmpty else { return .number(0) }
      return .number(args.map(\.numericCoercion).max() ?? 0)

    case "clamp":
      let x = arg(0).numericCoercion
      let lo = arg(1).numericCoercion
      let hi = arg(2).numericCoercion
      return .number(Swift.min(hi, Swift.max(lo, x)))

    case "count", "len":
      switch arg(0) {
      case .stringArray(let items): return .number(Double(items.count))
      case .string(let text): return .number(Double(text.utf16.count))
      default: return .number(0)
      }

    case "sum":
      var total = 0.0
      for item in args {
        switch item {
        case .stringArray(let arr):
          for element in arr {
            total += GenUiValue.string(element).numericCoercion
          }
        default:
          total += item.numericCoercion
        }
      }
      return .number(total)

    case "includes":
      let target = arg(0)
      let needle = arg(1)
      switch target {
      case .stringArray(let items):
        guard case .string(let value) = needle else { return .bool(false) }
        return .bool(items.contains(value))
      case .string(let text):
        let sub = needle == .null ? "" : needle.displayString
        return .bool(sub.isEmpty ? true : text.contains(sub))
      default:
        return .bool(false)
      }

    case "if":
      return arg(0).isTruthy ? arg(1) : arg(2)

    case "formatNum":
      let n = arg(0).numericCoercion
      let formatter = NumberFormatter()
      formatter.locale = Locale(identifier: "en_US")
      formatter.numberStyle = .decimal
      formatter.usesGroupingSeparator = true
      if args.count >= 2 {
        let d = Swift.max(0, Swift.min(6, Int(trunc(arg(1).numericCoercion))))
        formatter.minimumFractionDigits = d
        formatter.maximumFractionDigits = d
      } else {
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 3
      }
      let normalized = n == 0 ? 0.0 : n
      return .string(formatter.string(from: NSNumber(value: normalized)) ?? GenUiValue.formatNumber(n))

    default:
      return .null
    }
  }
}

// MARK: - Semantic Passive-Action Notice

/// Parsed semantic action notice submitted by a passive GenUI card, rendered as a quiet action
/// line inside user turns rather than a raw JSON bubble.
public struct GenUiActionNotice: Hashable, Sendable {
  public var entryId: String
  public var title: String
  public var action: String
  public var summary: String
  public var state: GenUiState
  public var payload: JSONObject?

  public init(
    entryId: String, title: String, action: String, summary: String, state: GenUiState = [:],
    payload: JSONObject? = nil
  ) {
    self.entryId = entryId
    self.title = title
    self.action = action
    self.summary = summary
    self.state = state
    self.payload = payload
  }

  private static let prefix = "I submitted an action in GenUI card `"

  private static let noticeRegex: NSRegularExpression = {
    let pattern =
      #"^I submitted an action in GenUI card `([^`\n]+)` \(`([^`\n]+)`\): ([^\n]+)\n\n```json\n([\s\S]*?)\n```\s*$"#
    return try! NSRegularExpression(pattern: pattern, options: [])
  }()

  /// Recognizes a passive GenUI submission message so threads draw a clean semantic action line.
  public static func parse(_ text: String) -> GenUiActionNotice? {
    guard text.hasPrefix(prefix) else { return nil }
    let fullRange = NSRange(text.startIndex..., in: text)
    guard let match = noticeRegex.firstMatch(in: text, options: [], range: fullRange),
      match.numberOfRanges == 5,
      let titleRange = Range(match.range(at: 1), in: text),
      let entryIdRange = Range(match.range(at: 2), in: text),
      let summaryRange = Range(match.range(at: 3), in: text),
      let jsonRange = Range(match.range(at: 4), in: text)
    else { return nil }

    let title = String(text[titleRange])
    let entryId = String(text[entryIdRange])
    let summary = String(text[summaryRange])
    let rawJson = String(text[jsonRange])

    guard let data = rawJson.data(using: .utf8),
      let parsed = try? JSONValue(parsing: data),
      case .object(let object) = parsed,
      let action = object["action"]?.stringValue
    else { return nil }

    let state: GenUiState
    if case .object(let stateObj)? = object["state"] {
      state = GenUiState(genUiJSONObject: stateObj)
    } else {
      state = [:]
    }

    let payload: JSONObject?
    if case .object(let payloadObj)? = object["payload"] {
      payload = payloadObj
    } else {
      payload = nil
    }

    return GenUiActionNotice(
      entryId: entryId, title: title, action: action, summary: summary, state: state,
      payload: payload)
  }

  /// Formats this notice using the exact wire template emitted by the agent host.
  public func formatted() -> String {
    let safeTitle =
      title.replacingOccurrences(of: #"[`\r\n]+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let safeSummary =
      summary.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    var bodyObj: JSONObject = [
      "entryId": .string(entryId),
      "action": .string(action),
      "state": .object(state.jsonObject),
    ]
    if let payload {
      bodyObj["payload"] = .object(payload)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let body = (try? String(decoding: encoder.encode(JSONValue.object(bodyObj)), as: UTF8.self)) ?? "{}"
    let finalTitle = safeTitle.isEmpty ? "Interactive UI" : safeTitle
    let finalSummary = safeSummary.isEmpty ? action : safeSummary
    return
      "I submitted an action in GenUI card `\(finalTitle)` (`\(entryId)`): \(finalSummary)\n\n```json\n\(body)\n```"
  }
}
