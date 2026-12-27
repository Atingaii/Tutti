import Foundation

/// 回复与文档中的数学公式预处理，与桌面端 `maths.ts` + `remark-math` 规则保持 1:1 对齐：
/// - 块级公式：独立 `$$` 多行块、独占一行的 `$$...$$`、独占行的 `\[...\]`（单行或多行，可带引用/列表前缀）以及 ```` ```math ```` 围栏；
/// - 行内公式：`$$...$$`、遵循 Pandoc 货币安全规则的单 `$...$`，以及行内 `\(...\)` / `\[...\]`；
/// - 保护围栏代码块、4 空格缩进代码块、CommonMark 行内反引号代码与反斜杠转义（`\$`、`\\(`、`\\[`）。
/// 块级公式会被统一改写为 ```` ```math ```` 围栏，行内公式会被改写为带 `inlineMark` 哨兵的行内代码，
/// 避免内部下划线、星号、反斜杠等符号被 Foundation Markdown 解析器误解析。
public enum MathMarkup {
  /// 标记行内公式 code run 的私用区哨兵字符。
  public static let inlineMark: Character = "\u{E000}"

  /// 将 Markdown 源文本中的数学公式改写为 Foundation 解析器安全保留的形式。
  public static func prepare(_ markdown: String) -> String {
    guard markdown.contains("$") || markdown.contains("\\(") || markdown.contains("\\[") else {
      return markdown
    }
    let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var out: [String] = []
    out.reserveCapacity(lines.count)

    var fence: FenceMarker?
    var inList = false
    var blankBefore = true
    var noClosingDollarDepths: Set<Int> = []
    var noClosingBracketDepths: Set<Int> = []
    var index = 0

    while index < lines.count {
      let line = lines[index]

      // 已在围栏代码块内：原样输出直到遇到匹配的闭合围栏。
      if let open = fence {
        out.append(line)
        if closesFence(line, opening: open) {
          fence = nil
        }
        index += 1
        continue
      }

      // 检测新开启的围栏代码块（含引用前缀与缩进）。
      if let open = openingFence(line) {
        fence = open
        out.append(line)
        blankBefore = false
        index += 1
        continue
      }

      let blank = line.trimmingCharacters(in: .whitespaces).isEmpty
      if !blank {
        if isListItem(line) {
          inList = true
        } else if indentWidth(line) == 0 && blankBefore {
          inList = false
        }
      }

      let indentedCode = blankBefore && !inList && !hasQuotePrefix(line) && indentWidth(line) >= 4
      blankBefore = blank

      if indentedCode {
        out.append(line)
        index += 1
        continue
      }

      // 1. 块级多行 `$$`（独占一行，可带引用前缀和列表前缀）
      if let openDollar = parseBlockDollarOpen(line) {
        if !noClosingDollarDepths.contains(openDollar.quoteDepth),
          let closeIndex = findClosingDollarLine(
            in: lines, from: index + 1, quotePrefix: openDollar.quotePrefix)
        {
          let bodyLines = lines[(index + 1)..<closeIndex].map {
            stripQuotePrefix($0, count: openDollar.quoteDepth)
          }
          if bodyLines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            appendMathFence(
              to: &out,
              bodyLines: bodyLines,
              quotePrefix: openDollar.quotePrefix,
              listMarker: openDollar.listMarker
            )
          } else {
            for k in index...closeIndex { out.append(lines[k]) }
          }
          index = closeIndex + 1
          blankBefore = false
          continue
        }
        // No matching closing `$$` exists anywhere later at this quote depth; avoid O(N^2) rescans.
        noClosingDollarDepths.insert(openDollar.quoteDepth)
        // 流式输出中尚未闭合的 `$$` 块：保持原文不动，避免吞掉后续内容。
        out.append(line)
        index += 1
        continue
      }

      // 2. 独占一行的单行块级 `$$...$$`
      if let singleDollarBlock = parseSingleLineDollarBlock(line) {
        appendMathFence(
          to: &out,
          bodyLines: [singleDollarBlock.body],
          quotePrefix: singleDollarBlock.quotePrefix,
          listMarker: singleDollarBlock.listMarker
        )
        index += 1
        blankBefore = false
        continue
      }

      // 3. 块级 `\[...\]`（单行或多行，对齐桌面端 `fenceBracketMath`）
      if let bracketOpen = parseBracketBlockOpen(line),
        !noClosingBracketDepths.contains(bracketOpen.quoteDepth)
      {
        switch matchBracketBlock(in: lines, start: index, open: bracketOpen) {
        case .matched(let matched):
          if matched.bodyLines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            appendMathFence(
              to: &out,
              bodyLines: matched.bodyLines,
              quotePrefix: bracketOpen.quotePrefix,
              listMarker: bracketOpen.listMarker
            )
          } else {
            for k in index...matched.endIndex {
              out.append(escapeEmptyBracketLine(lines[k], isStart: k == index, isEnd: k == matched.endIndex))
            }
          }
          index = matched.endIndex + 1
          blankBefore = false
          continue
        case .unclosedEOF:
          noClosingBracketDepths.insert(bracketOpen.quoteDepth)
        case .trailingText:
          break
        }
      }

      // 4. 普通正文行：扫描行内公式（`$$...$$`、Pandoc `$...$`、`\(...\)`、`\[...\]`）。
      out.append(rewriteInline(line))
      index += 1
    }

    return out.joined(separator: "\n")
  }

  /// 从 Foundation 解析出的行内代码字符串中提取行内公式的 LaTeX 源码；非公式返回 `nil`。
  public static func tex(_ code: String) -> String? {
    code.first == inlineMark ? String(code.dropFirst()) : nil
  }

  /// 移除文本中可能残留的哨兵字符（用于表格复制或纯文本提取）。
  public static func stripSentinel(_ text: String) -> String {
    text.contains(inlineMark) ? text.replacingOccurrences(of: String(inlineMark), with: "") : text
  }

  /// 判断单行是否为独立的块级公式起始/结束标记（供长文本分块器跳过多行 `$$` / `\[...\]` 块）。
  public static func isStandaloneDollarLine(_ line: String) -> Bool {
    parseBlockDollarOpen(line) != nil
  }

  /// 判断单行是否开启了一个尚未在同行闭合的多行 `\[` 块。
  public static func opensMultilineBracketBlock(_ line: String) -> Bool {
    guard let open = parseBracketBlockOpen(line) else { return false }
    let rest = String(line[open.contentStart...])
    return findUnescapedBracketClose(in: rest) == nil
  }

  /// 判断单行是否以独立的 `\]` 闭合多行块级公式。
  public static func closesMultilineBracketBlock(_ line: String) -> Bool {
    guard let closeRange = findUnescapedBracketClose(in: line) else { return false }
    return line[closeRange.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
  }

  /// Returns whether `markdown` ends inside an unclosed fenced code block (handling quote and
  /// list-prefixed fences so completed `$$...$$` / `\[...\]` blocks are not mistaken for open fences).
  public static func hasOpenCodeFence(_ markdown: String) -> Bool {
    guard markdown.contains("```") || markdown.contains("~~~") else { return false }
    let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
    var fence: FenceMarker?
    var inList = false
    var blankBefore = true
    for rawLine in lines {
      let line = String(rawLine)
      if let open = fence {
        if closesFence(line, opening: open) {
          fence = nil
        }
        continue
      }
      let blank = line.trimmingCharacters(in: .whitespaces).isEmpty
      if !blank {
        if isListItem(line) {
          inList = true
        } else if indentWidth(line) == 0 && blankBefore {
          inList = false
        }
      }
      if let open = openingFence(line, allowListPrefix: true, inList: inList) {
        fence = open
        blankBefore = false
        continue
      }
      blankBefore = blank
    }
    return fence != nil
  }

  /// Preserves single line breaks in prose (appending CommonMark two-space hard breaks) while
  /// leaving fenced code blocks—including quote- and list-prefixed math fences—untouched.
  public static func keepingLineBreaks(_ markdown: String) -> String {
    let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
    var fence: FenceMarker?
    var inList = false
    var blankBefore = true
    var kept: [String] = []
    kept.reserveCapacity(lines.count)
    for (index, rawLine) in lines.enumerated() {
      let line = String(rawLine)
      if let open = fence {
        kept.append(line)
        if closesFence(line, opening: open) {
          fence = nil
        }
        continue
      }
      let blank = line.trimmingCharacters(in: .whitespaces).isEmpty
      if !blank {
        if isListItem(line) {
          inList = true
        } else if indentWidth(line) == 0 && blankBefore {
          inList = false
        }
      }
      if let open = openingFence(line, allowListPrefix: true, inList: inList) {
        fence = open
        kept.append(line)
        blankBefore = false
        continue
      }
      blankBefore = blank
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      let next = index + 1 < lines.count ? lines[index + 1].trimmingCharacters(in: .whitespaces) : ""
      let breaks = !trimmed.isEmpty && !next.isEmpty && !line.hasSuffix("  ") && !line.hasSuffix("\\")
      kept.append(breaks ? line + "  " : line)
    }
    return kept.joined(separator: "\n")
  }

  // MARK: - 围栏与块级前缀辅助

  struct FenceMarker {
    let marker: Character
    let count: Int
  }

  private struct BlockPrefix {
    let quotePrefix: String
    let quoteDepth: Int
    let listMarker: String
    let contentStart: String.Index
  }

  private struct SingleLineDollarBlock {
    let quotePrefix: String
    let listMarker: String
    let body: String
  }

  private struct BracketBlockMatch {
    let bodyLines: [String]
    let endIndex: Int
  }

  static func indentWidth(_ line: String) -> Int {
    var width = 0
    for ch in line {
      if ch == " " {
        width += 1
      } else if ch == "\t" {
        width += 4 - (width % 4)
      } else {
        break
      }
    }
    return width
  }

  private static func hasQuotePrefix(_ line: String) -> Bool {
    for ch in line {
      if ch == " " || ch == "\t" { continue }
      return ch == ">"
    }
    return false
  }

  /// 跳过行首可选的引用标记 `(?:[ \t]*>)*[ \t]*`，返回前缀区间与引用层数。
  private static func parseQuotePrefix(_ line: String) -> (end: String.Index, depth: Int) {
    var i = line.startIndex
    var depth = 0
    while i < line.endIndex {
      let save = i
      while i < line.endIndex && (line[i] == " " || line[i] == "\t") {
        i = line.index(after: i)
      }
      if i < line.endIndex && line[i] == ">" {
        depth += 1
        i = line.index(after: i)
        continue
      }
      i = save
      break
    }
    while i < line.endIndex && (line[i] == " " || line[i] == "\t") {
      i = line.index(after: i)
    }
    return (i, depth)
  }

  /// 去除多行块内续行对应的引用前缀（最多剥离 `count` 层 `>`）。
  private static func stripQuotePrefix(_ line: String, count: Int) -> String {
    guard count > 0 else { return line }
    var i = line.startIndex
    var remaining = count
    while remaining > 0 && i < line.endIndex {
      let save = i
      while i < line.endIndex && (line[i] == " " || line[i] == "\t") {
        i = line.index(after: i)
      }
      if i < line.endIndex && line[i] == ">" {
        i = line.index(after: i)
        if i < line.endIndex && line[i] == " " {
          i = line.index(after: i)
        }
        remaining -= 1
      } else {
        i = save
        break
      }
    }
    return String(line[i...])
  }

  /// 识别 CommonMark 围栏代码块开标签（支持引用前缀、可选列表前缀与最多 3 空格缩进）。
  static func openingFence(
    _ line: String, allowListPrefix: Bool = false, inList: Bool = false
  ) -> FenceMarker? {
    let start: String.Index
    if allowListPrefix {
      let prefix = parseLeadingPrefix(line)
      if prefix.quoteDepth == 0 && prefix.listMarker.isEmpty && !inList && indentWidth(line) >= 4 {
        return nil
      }
      start = prefix.contentStart
    } else {
      let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
      if quoteDepth == 0 && indentWidth(line) >= 4 { return nil }
      start = quoteEnd
    }
    guard start < line.endIndex else { return nil }
    let marker = line[start]
    guard marker == "`" || marker == "~" else { return nil }
    var i = start
    var count = 0
    while i < line.endIndex && line[i] == marker {
      count += 1
      i = line.index(after: i)
    }
    guard count >= 3 else { return nil }
    if marker == "`" && line[i...].contains("`") { return nil }
    return FenceMarker(marker: marker, count: count)
  }

  /// 判断行是否为匹配的围栏代码块闭合行。
  static func closesFence(_ line: String, opening: FenceMarker) -> Bool {
    let (quoteEnd, _) = parseQuotePrefix(line)
    guard quoteEnd < line.endIndex, line[quoteEnd] == opening.marker else { return false }
    var i = quoteEnd
    var count = 0
    while i < line.endIndex && line[i] == opening.marker {
      count += 1
      i = line.index(after: i)
    }
    guard count >= opening.count else { return false }
    return line[i...].trimmingCharacters(in: .whitespaces).isEmpty
  }

  /// 判断行首（可选引用后）是否为有序/无序列表项标记，返回标记结束位置。
  private static func parseListMarkerEnd(_ line: String, from start: String.Index) -> String.Index? {
    guard start < line.endIndex else { return nil }
    let ch = line[start]
    if ch == "-" || ch == "*" || ch == "+" {
      let next = line.index(after: start)
      if next < line.endIndex && (line[next] == " " || line[next] == "\t") {
        var after = next
        while after < line.endIndex && (line[after] == " " || line[after] == "\t") {
          after = line.index(after: after)
        }
        return after
      }
      return nil
    }
    if ch.isASCII && ch.isNumber {
      var i = start
      var digits = 0
      while i < line.endIndex && digits < 9 && line[i].isASCII && line[i].isNumber {
        digits += 1
        i = line.index(after: i)
      }
      guard digits >= 1, i < line.endIndex, line[i] == "." || line[i] == ")" else { return nil }
      let next = line.index(after: i)
      if next < line.endIndex && (line[next] == " " || line[next] == "\t") {
        var after = next
        while after < line.endIndex && (line[after] == " " || line[after] == "\t") {
          after = line.index(after: after)
        }
        return after
      }
    }
    return nil
  }

  static func isListItem(_ line: String) -> Bool {
    let (quoteEnd, _) = parseQuotePrefix(line)
    guard quoteEnd < line.endIndex else { return false }
    if parseListMarkerEnd(line, from: quoteEnd) != nil { return true }
    // 空列表项（如仅 `-` 或 `1.`）也视作处于列表上下文中。
    let rest = line[quoteEnd...]
    if rest == "-" || rest == "*" || rest == "+" { return true }
    var i = quoteEnd
    var digits = 0
    while i < line.endIndex && digits < 9 && line[i].isASCII && line[i].isNumber {
      digits += 1
      i = line.index(after: i)
    }
    return digits >= 1 && i < line.endIndex && (line[i] == "." || line[i] == ")")
      && line.index(after: i) == line.endIndex
  }

  private static func parseLeadingPrefix(_ line: String) -> BlockPrefix {
    let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
    if let listEnd = parseListMarkerEnd(line, from: quoteEnd) {
      return BlockPrefix(
        quotePrefix: String(line[..<quoteEnd]),
        quoteDepth: quoteDepth,
        listMarker: String(line[quoteEnd..<listEnd]),
        contentStart: listEnd
      )
    }
    return BlockPrefix(
      quotePrefix: String(line[..<quoteEnd]),
      quoteDepth: quoteDepth,
      listMarker: "",
      contentStart: quoteEnd
    )
  }

  /// 匹配独占一行的 `$$` 块起始行。
  private static func parseBlockDollarOpen(_ line: String) -> BlockPrefix? {
    let prefix = parseLeadingPrefix(line)
    let rest = line[prefix.contentStart...].trimmingCharacters(in: .whitespaces)
    guard rest == "$$" else { return nil }
    return prefix
  }

  /// 向上下文后方查找匹配的 `$$` 闭合行。
  private static func findClosingDollarLine(
    in lines: [String], from start: Int, quotePrefix: String
  ) -> Int? {
    let expectedDepth = parseQuotePrefix(quotePrefix).depth
    for j in start..<lines.count {
      let (qEnd, depth) = parseQuotePrefix(lines[j])
      if depth != expectedDepth { continue }
      if lines[j][qEnd...].trimmingCharacters(in: .whitespaces) == "$$" {
        return j
      }
    }
    return nil
  }

  /// 匹配独占一行的单行块级 `$$...$$`（排除同行包含多个公式或夹杂正文的情况）。
  private static func parseSingleLineDollarBlock(_ line: String) -> SingleLineDollarBlock? {
    let prefix = parseLeadingPrefix(line)
    let trimmed = line[prefix.contentStart...].trimmingCharacters(in: .whitespaces)
    guard trimmed.count > 4, trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$") else { return nil }
    // 确保结尾 `$$` 未被反斜杠转义。
    let chars = Array(trimmed)
    if isEscaped(chars, at: chars.count - 2) { return nil }
    let inner = String(chars[2..<(chars.count - 2)])
    guard !inner.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    // 内部如果还存在未转义的 `$$`，说明同行有多个行内公式（如 `$$x^2$$ and $$y^2$$`），应交给行内解析。
    if findClosingDoubleDollar(Array(inner), from: 0) != nil { return nil }
    return SingleLineDollarBlock(
      quotePrefix: prefix.quotePrefix,
      listMarker: prefix.listMarker,
      body: inner.trimmingCharacters(in: .whitespaces)
    )
  }

  /// 匹配以 `\[` 开头的块级公式起始行（对齐桌面端 `OPEN` 正则）。
  private static func parseBracketBlockOpen(_ line: String) -> BlockPrefix? {
    let prefix = parseLeadingPrefix(line)
    let rest = line[prefix.contentStart...]
    guard rest.hasPrefix("\\[") else { return nil }
    let afterOpen = line.index(prefix.contentStart, offsetBy: 2)
    return BlockPrefix(
      quotePrefix: prefix.quotePrefix,
      quoteDepth: prefix.quoteDepth,
      listMarker: prefix.listMarker,
      contentStart: afterOpen
    )
  }

  private enum BracketBlockResult {
    case matched(BracketBlockMatch)
    case trailingText
    case unclosedEOF
  }

  /// 扫描 `\[...\]` 块级公式：仅当第一个未转义 `\]` 之后行尾无非空白字符时成立。
  private static func matchBracketBlock(
    in lines: [String], start: Int, open: BlockPrefix
  ) -> BracketBlockResult {
    var bodyLines: [String] = []
    for j in start..<lines.count {
      let segment: String
      if j == start {
        segment = String(lines[j][open.contentStart...])
      } else {
        segment = stripQuotePrefix(lines[j], count: open.quoteDepth)
      }

      if let closeRange = findUnescapedBracketClose(in: segment) {
        // 如果 `\]` 后还有正文（如 `\[a\] and \[b\]`），则不是块级公式，回退给行内解析。
        if !segment[closeRange.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty {
          return .trailingText
        }
        let before = String(segment[..<closeRange.lowerBound])
        if j == start {
          let trimmed = before.trimmingCharacters(in: .whitespaces)
          if !trimmed.isEmpty { bodyLines.append(trimmed) }
        } else if !before.trimmingCharacters(in: .whitespaces).isEmpty {
          bodyLines.append(before)
        }
        return .matched(BracketBlockMatch(bodyLines: bodyLines, endIndex: j))
      }

      if j > start || !segment.trimmingCharacters(in: .whitespaces).isEmpty {
        bodyLines.append(segment)
      }
    }
    // 未闭合（例如流式输出中）时保持原文不动。
    return .unclosedEOF
  }

  /// 在单行片段内查找第一个未转义且不在行内反引号内的 `\]`。
  private static func findUnescapedBracketClose(in text: String) -> Range<String.Index>? {
    var i = text.startIndex
    while i < text.endIndex {
      let ch = text[i]
      if ch == "`" {
        return nil
      }
      if ch == "\\" {
        let next = text.index(after: i)
        guard next < text.endIndex else { return nil }
        if text[next] == "]" {
          return i..<text.index(after: next)
        }
        // 消耗 `\` 及其后的单个转义字符（如 `\\` 后紧跟 `]` 不是闭合符）。
        i = text.index(after: next)
        continue
      }
      i = text.index(after: i)
    }
    return nil
  }

  /// Escapes `\[` and `\]` on raw empty bracket-block lines so CommonMark keeps the literal backslashes.
  private static func escapeEmptyBracketLine(_ line: String, isStart: Bool, isEnd: Bool) -> String {
    var out = line
    if isStart {
      let prefix = parseLeadingPrefix(out)
      if out[prefix.contentStart...].hasPrefix("\\[") {
        out.insert("\\", at: prefix.contentStart)
      }
    }
    if isEnd, let closeRange = findUnescapedBracketClose(in: out) {
      out.insert("\\", at: closeRange.lowerBound)
    }
    return out
  }

  /// 将块级公式输出为 ```` ```math ```` 围栏块，并保留原有引用前缀与列表缩进。
  private static func appendMathFence(
    to out: inout [String],
    bodyLines: [String],
    quotePrefix: String,
    listMarker: String
  ) {
    let contPrefix = quotePrefix + String(repeating: " ", count: listMarker.count)
    out.append("\(quotePrefix)\(listMarker)```math")
    for bodyLine in bodyLines {
      if contPrefix.isEmpty {
        out.append(bodyLine)
      } else {
        out.append(contPrefix + bodyLine)
      }
    }
    out.append("\(contPrefix)```")
  }

  // MARK: - 行内公式词法扫描

  /// 扫描单行文本，将代码段之外的行内公式改写为带哨兵字符的行内代码。
  /// 使用失败边界水位缓存，避免未闭合反引号、`\(`、`\[`、`$$` 退化为 O(N^2)。
  private static func rewriteInline(_ line: String) -> String {
    guard line.contains("$") || line.contains("\\(") || line.contains("\\[") else { return line }
    let chars = Array(line)
    let count = chars.count
    var out = ""
    out.reserveCapacity(line.count + 8)
    var i = 0
    var unmatchedBacktickLengths: Set<Int> = []
    var failedParenReach = -1
    var failedBracketReach = -1
    var failedDoubleDollarReach = -1

    while i < count {
      let ch = chars[i]

      // 1. CommonMark 行内代码保护：完整保留反引号包裹的内容。
      if ch == "`" {
        var tickEnd = i
        while tickEnd < count && chars[tickEnd] == "`" { tickEnd += 1 }
        let tickLen = tickEnd - i
        if !unmatchedBacktickLengths.contains(tickLen),
          let closeEnd = findMatchingBackticks(chars, from: tickEnd, length: tickLen)
        {
          out.append(contentsOf: chars[i..<closeEnd])
          i = closeEnd
        } else {
          unmatchedBacktickLengths.insert(tickLen)
          out.append(contentsOf: chars[i..<tickEnd])
          i = tickEnd
        }
        continue
      }

      // 2. 反斜杠：优先处理 `\(...\)`、`\[...\]`，以及 `\\`、`\$` 转义保护。
      if ch == "\\" && i + 1 < count {
        let next = chars[i + 1]
        if next == "(" || next == "[" {
          let isParen = next == "("
          let closer: Character = isParen ? ")" : "]"
          let failedReach = isParen ? failedParenReach : failedBracketReach
          if i + 2 >= failedReach {
            let result = findClosingBackslashMath(chars, from: i + 2, closer: closer)
            if let closeIndex = result.closeIndex {
              let raw = String(chars[(i + 2)..<closeIndex])
              let trimmed = raw.trimmingCharacters(in: .whitespaces)
              if !trimmed.isEmpty {
                out.append(wrapInlineMath(trimmed))
              } else {
                // Keep empty `\( \)` / `\[ \]` verbatim by escaping the backslashes for CommonMark.
                out.append("\\\\")
                out.append(next)
                out.append(raw)
                out.append("\\\\")
                out.append(closer)
              }
              i = closeIndex + 2
              continue
            } else {
              if isParen {
                failedParenReach = max(failedParenReach, result.stopIndex)
              } else {
                failedBracketReach = max(failedBracketReach, result.stopIndex)
              }
            }
          }
          // Unclosed `\(` or `\[` stays verbatim instead of CommonMark stripping the backslash.
          out.append("\\\\")
          out.append(next)
          i += 2
          continue
        }
        if next == "\\" || next == "$" {
          // 整体保留转义对，防止 `\\(` 触发公式或 `\$` 触发单美元公式，同时允许 `\\$x$` 正常识别 `$x$`。
          out.append(ch)
          out.append(next)
          i += 2
          continue
        }
        out.append(ch)
        i += 1
        continue
      }

      // 3. 行内双美元 `$$...$$`
      if ch == "$" && i + 1 < count && chars[i + 1] == "$" {
        if i + 2 >= failedDoubleDollarReach {
          let result = findClosingDoubleDollarWithReach(chars, from: i + 2)
          if let closeIndex = result.closeIndex {
            let raw = String(chars[(i + 2)..<closeIndex])
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
              out.append(wrapInlineMath(trimmed))
            } else {
              out.append(contentsOf: chars[i..<(closeIndex + 2)])
            }
            i = closeIndex + 2
            continue
          }
          failedDoubleDollarReach = max(failedDoubleDollarReach, result.stopIndex)
        }
        // 未闭合的 `$$` 原样保留，绝不退化成单 `$`。
        out.append("$$")
        i += 2
        continue
      }

      // 4. 行内单美元 `$...$`（Pandoc 货币安全规则，对齐桌面端 `singleDollar`）
      if ch == "$" {
        if let closeIndex = findClosingSingleDollar(chars, openIndex: i) {
          let raw = String(chars[(i + 1)..<closeIndex])
          out.append(wrapInlineMath(raw))
          i = closeIndex + 1
          continue
        }
        out.append(ch)
        i += 1
        continue
      }

      out.append(ch)
      i += 1
    }

    return out
  }

  /// 查找 CommonMark 同长度反引号闭合位置，返回闭合后的下一个索引。
  private static func findMatchingBackticks(
    _ chars: [Character], from start: Int, length: Int
  ) -> Int? {
    var j = start
    let count = chars.count
    while j < count {
      if chars[j] == "`" {
        var run = 0
        while j + run < count && chars[j + run] == "`" { run += 1 }
        if run == length {
          return j + run
        }
        j += run
      } else {
        j += 1
      }
    }
    return nil
  }

  /// 查找未转义且不穿透反引号的 `\)` 或 `\]`，返回闭合反斜杠的索引及失败终止位置。
  private static func findClosingBackslashMath(
    _ chars: [Character], from start: Int, closer: Character
  ) -> (closeIndex: Int?, stopIndex: Int) {
    var j = start
    let count = chars.count
    while j < count {
      let c = chars[j]
      if c == "`" { return (nil, j) }
      if c == "\\" && j + 1 < count {
        let next = chars[j + 1]
        if next == closer {
          return (j, j)
        }
        if next == "`" { return (nil, j + 1) }
        j += 2
        continue
      }
      j += 1
    }
    return (nil, count)
  }

  /// 查找同一行内未转义且不穿透反引号的 `$$`，返回第一个 `$` 的索引。
  private static func findClosingDoubleDollar(_ chars: [Character], from start: Int) -> Int? {
    findClosingDoubleDollarWithReach(chars, from: start).closeIndex
  }

  private static func findClosingDoubleDollarWithReach(
    _ chars: [Character], from start: Int
  ) -> (closeIndex: Int?, stopIndex: Int) {
    var j = start
    let count = chars.count
    while j + 1 < count {
      let c = chars[j]
      if c == "`" { return (nil, j) }
      if c == "\\" {
        if j + 1 < count && chars[j + 1] == "`" { return (nil, j + 1) }
        j += 2
        continue
      }
      if c == "$" && chars[j + 1] == "$" {
        return (j, j)
      }
      j += 1
    }
    return (nil, count)
  }

  /// 按 Pandoc 货币安全规则查找单 `$` 闭合位置：
  /// 起始 `$` 后不能是空白、`$`、反引号；闭合 `$` 前不能是空白、不能跨越反引号、后不能紧跟数字或 `$`。
  private static func findClosingSingleDollar(_ chars: [Character], openIndex: Int) -> Int? {
    let count = chars.count
    guard openIndex + 1 < count else { return nil }
    let first = chars[openIndex + 1]
    if first.isWhitespace || first == "$" || first == "`" { return nil }

    var j = openIndex + 1
    while j < count {
      let c = chars[j]
      if c == "`" { return nil }
      if c == "\\" && j + 1 < count {
        if chars[j + 1] == "`" { return nil }
        j += 2
        continue
      }
      if c == "$" {
        if chars[j - 1].isWhitespace { return nil }
        if j + 1 < count {
          let after = chars[j + 1]
          if after == "$" || (after.isASCII && after.isNumber) { return nil }
        }
        return j
      }
      j += 1
    }
    return nil
  }

  private static func isEscaped(_ chars: [Character], at index: Int) -> Bool {
    var backslashes = 0
    var pos = index - 1
    while pos >= 0 && chars[pos] == "\\" {
      backslashes += 1
      pos -= 1
    }
    return backslashes % 2 == 1
  }

  /// 使用安全数量的反引号包裹行内公式与哨兵字符，防止公式内含反引号或末尾空格时被 CommonMark 截断。
  private static func wrapInlineMath(_ tex: String) -> String {
    var maxTicks = 0
    var currentTicks = 0
    for ch in tex {
      if ch == "`" {
        currentTicks += 1
        if currentTicks > maxTicks { maxTicks = currentTicks }
      } else {
        currentTicks = 0
      }
    }
    let ticks = String(repeating: "`", count: maxTicks + 1)
    let payload = String(inlineMark) + tex
    if tex.hasSuffix("`") || tex.hasSuffix(" ") {
      // CommonMark 在 code span 首尾均为单个空格且非全空格时，会对称剥离首尾各一个空格，保留原始 payload。
      return "\(ticks) \(payload) \(ticks)"
    }
    return "\(ticks)\(payload)\(ticks)"
  }
}
