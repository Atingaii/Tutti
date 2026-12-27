import Foundation

/// GitHub Alert 语义类型，与桌面端 `github-alerts.ts` 保持 1:1 对齐。
public enum MarkdownAlertKind: String, CaseIterable, Equatable, Hashable, Sendable {
  case note
  case tip
  case important
  case warning
  case caution
}

/// GitHub Alerts（`> [!NOTE]` / `[!TIP]` / `[!IMPORTANT]` / `[!WARNING]` / `[!CAUTION]`）标记解析工具。
public enum MarkdownAlerts {
  /// 精确匹配首行独立的 `[!KIND]` 标记（大小写不敏感，仅允许尾随水平空白后接换行或结尾）。
  public static func parseMarker(from text: String) -> (kind: MarkdownAlertKind, remainder: String)? {
    guard text.hasPrefix("[!") else { return nil }
    guard let closeBracket = text.firstIndex(of: "]") else { return nil }
    let kindStart = text.index(text.startIndex, offsetBy: 2)
    guard kindStart < closeBracket else { return nil }
    let rawKind = text[kindStart..<closeBracket].lowercased()
    guard let kind = MarkdownAlertKind(rawValue: rawKind) else { return nil }

    var cursor = text.index(after: closeBracket)
    while cursor < text.endIndex && (text[cursor] == " " || text[cursor] == "\t") {
      cursor = text.index(after: cursor)
    }

    if cursor == text.endIndex {
      return (kind, "")
    }
    let nextChar = text[cursor]
    if nextChar == "\r\n" || nextChar == "\n" || nextChar == "\r" {
      cursor = text.index(after: cursor)
      return (kind, String(text[cursor...]))
    }
    // 同行标记后紧跟正文（如 `[!NOTE] hello`）不构成 GitHub Alert，与桌面端保持一致。
    return nil
  }

  /// 从 Foundation 解析出的引用段 `AttributedString` 中剥离首行 `[!KIND]` 标记，完整保留后续富文本样式。
  public static func parseMarker(from attributed: AttributedString) -> (
    kind: MarkdownAlertKind, body: AttributedString
  )? {
    guard attributed.characters.first == "[" else { return nil }
    let raw = String(attributed.characters)
    guard let parsed = parseMarker(from: raw) else { return nil }
    let prefixLen = raw.count - parsed.remainder.count
    let cutIndex = attributed.characters.index(attributed.startIndex, offsetBy: prefixLen)
    return (parsed.kind, AttributedString(attributed[cutIndex...]))
  }
}

/// 正文中裸 `<svg>...</svg>` 元素预处理，与桌面端 `inline-svg.ts` 保持 1:1 对齐：
/// - 处于代码围栏或 4 空格以上缩进内的 `<svg>` 保持原文；
/// - 顶层（最多 3 空格缩进）以 `<svg` 开头的元素按嵌套深度匹配闭合 `</svg>`（含自闭合 `<svg ... />`），
///   改写为 ```` ```svg ```` 围栏块交由既有 SVG 渲染器绘制；
/// - 流式输出（`streaming == true`）期间未闭合的 `<svg` 转为开放围栏块以展示流式占位，
///   已完成消息中未闭合的 `<svg` 保持原文避免吞掉后续正文。
public enum InlineSvgMarkup {
  /// 将正文中的顶层裸 `<svg>...</svg>` 改写为安全长度的 ```` ```svg ```` 代码块。
  public static func prepare(_ markdown: String, streaming: Bool = false) -> String {
    guard markdown.range(of: "<svg", options: .caseInsensitive) != nil else {
      return markdown
    }
    let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

    var out: [String] = []
    out.reserveCapacity(lines.count)
    var fence: FenceMarker?
    var index = 0

    while index < lines.count {
      let line = lines[index]

      if let open = fence {
        out.append(line)
        if closesFence(line, opening: open) {
          fence = nil
        }
        index += 1
        continue
      }

      if let open = openingFence(line) {
        fence = open
        out.append(line)
        index += 1
        continue
      }

      guard startsInlineSvg(line) else {
        out.append(line)
        index += 1
        continue
      }

      var depth = 0
      var collected: [String] = []
      var trailing = ""
      var closed = false
      var j = index

      while j < lines.count && !closed {
        let current = lines[j]
        if let endIndex = svgElementEnd(in: current, depth: &depth) {
          collected.append(String(current[..<endIndex]))
          trailing = String(current[endIndex...])
          closed = true
        } else {
          collected.append(current)
          j += 1
        }
      }

      let element = collected.joined(separator: "\n")
      if !closed {
        if !streaming {
          out.append(line)
          index += 1
          continue
        }
        let ticks = String(repeating: "`", count: max(3, longestBacktickRun(in: element) + 1))
        out.append("\(ticks)svg")
        out.append(contentsOf: collected)
        break
      }

      let ticks = String(repeating: "`", count: max(3, longestBacktickRun(in: element) + 1))
      out.append("\(ticks)svg")
      out.append(contentsOf: collected)
      out.append(ticks)
      let trimmedTrailing = trailing.drop(while: { $0 == " " || $0 == "\t" })
      if !trimmedTrailing.isEmpty {
        out.append(String(trimmedTrailing))
      }
      index = j + 1
    }

    return out.joined(separator: "\n")
  }

  /// 判断单行是否以最多 3 空格缩进 + `<svg`（后接空白、`>` 或 `/`）开头。
  public static func startsInlineSvg(_ line: String) -> Bool {
    var spaces = 0
    var idx = line.startIndex
    while idx < line.endIndex && line[idx] == " " {
      spaces += 1
      if spaces > 3 { return false }
      idx = line.index(after: idx)
    }
    let rest = line[idx...]
    guard rest.count >= 5 else { return false }
    let prefixEnd = rest.index(rest.startIndex, offsetBy: 4)
    guard rest[..<prefixEnd].lowercased() == "<svg" else { return false }
    let boundary = rest[prefixEnd]
    return boundary.isWhitespace || boundary == ">" || boundary == "/"
  }

  /// 更新单行对 `<svg>` 嵌套深度的影响（供长文本分段器保护多行裸 `<svg>` 块）。
  public static func updateSvgDepth(in line: String, depth: inout Int) {
    _ = svgElementEnd(in: line, depth: &depth)
    if depth < 0 { depth = 0 }
  }

  // MARK: - 内部扫描辅助

  private struct FenceMarker {
    let marker: Character
    let count: Int
  }

  private static func openingFence(_ line: String) -> FenceMarker? {
    var spaces = 0
    var idx = line.startIndex
    while idx < line.endIndex && line[idx] == " " {
      spaces += 1
      if spaces > 3 { return nil }
      idx = line.index(after: idx)
    }
    guard idx < line.endIndex else { return nil }
    let marker = line[idx]
    guard marker == "`" || marker == "~" else { return nil }
    var count = 0
    var cursor = idx
    while cursor < line.endIndex && line[cursor] == marker {
      count += 1
      cursor = line.index(after: cursor)
    }
    guard count >= 3 else { return nil }
    if marker == "`" && line[cursor...].contains("`") { return nil }
    return FenceMarker(marker: marker, count: count)
  }

  private static func closesFence(_ line: String, opening: FenceMarker) -> Bool {
    var spaces = 0
    var idx = line.startIndex
    while idx < line.endIndex && line[idx] == " " {
      spaces += 1
      if spaces > 3 { return false }
      idx = line.index(after: idx)
    }
    guard idx < line.endIndex, line[idx] == opening.marker else { return false }
    var count = 0
    var cursor = idx
    while cursor < line.endIndex && line[cursor] == opening.marker {
      count += 1
      cursor = line.index(after: cursor)
    }
    guard count >= opening.count else { return false }
    return line[cursor...].trimmingCharacters(in: .whitespaces).isEmpty
  }

  /// 扫描单行内所有 `<svg` / `</svg` 标签并更新深度；当深度归零时返回对应 `>` 之后的索引。
  private static func svgElementEnd(in line: String, depth: inout Int) -> String.Index? {
    var searchStart = line.startIndex
    while searchStart < line.endIndex {
      guard let lt = line[searchStart...].firstIndex(of: "<") else { break }
      let afterLt = line.index(after: lt)
      guard afterLt < line.endIndex else { break }

      let isClosing = line[afterLt] == "/"
      let nameStart = isClosing ? line.index(after: afterLt) : afterLt
      guard let nameEnd = line.index(nameStart, offsetBy: 3, limitedBy: line.endIndex),
        matchesAsciiSvg(line[nameStart..<nameEnd])
      else {
        searchStart = afterLt
        continue
      }
      // 标签名后必须为边界字符（空白、`>` 或 `/`），避免误匹配 `<svgfoo>`。
      if nameEnd < line.endIndex {
        let ch = line[nameEnd]
        if !(ch.isWhitespace || ch == ">" || ch == "/") {
          searchStart = nameEnd
          continue
        }
      }

      let gt = line[nameEnd...].firstIndex(of: ">")
      if isClosing {
        depth -= 1
      } else {
        let selfClosing: Bool
        if let gt, gt > nameStart {
          let beforeGt = line.index(before: gt)
          selfClosing = line[beforeGt] == "/"
        } else {
          selfClosing = false
        }
        if !selfClosing {
          depth += 1
        }
      }

      if depth <= 0, let gt {
        return line.index(after: gt)
      }
      searchStart = gt.map { line.index(after: $0) } ?? line.endIndex
    }
    return nil
  }

  private static func matchesAsciiSvg(_ slice: Substring) -> Bool {
    var it = slice.makeIterator()
    guard let c0 = it.next(), let c1 = it.next(), let c2 = it.next(), it.next() == nil else {
      return false
    }
    return (c0 == "s" || c0 == "S") && (c1 == "v" || c1 == "V") && (c2 == "g" || c2 == "G")
  }

  private static func longestBacktickRun(in text: String) -> Int {
    var best = 0
    var current = 0
    for ch in text {
      if ch == "`" {
        current += 1
        if current > best { best = current }
      } else {
        current = 0
      }
    }
    return best
  }
}

/// Strips HTML comments (`<!-- ... -->`, including leaked `<!--kettu-next: ...-->` markers)
/// outside fenced code blocks, indented code blocks, and CommonMark inline code spans.
///
/// Scanning is strictly linear O(N) with watermark caches so unclosed `<!--` tokens or unmatched
/// backticks never degrade into quadratic backtracking.
public enum MarkdownHtmlComments {
  /// Removes closed HTML comments outside code blocks and inline code spans.
  public static func strip(_ markdown: String) -> String {
    guard markdown.contains("<!--") else { return markdown }
    let normalized =
      markdown.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

    var out: [String] = []
    out.reserveCapacity(lines.count)
    var fence: FenceMarker?
    var inList = false
    var blankBefore = true
    var inIndentedCode = false
    var justDroppedCommentLine = false
    var noMoreCloseComment = false
    var failedQuoteCloseReach: [Int: Int] = [:]
    var cachedParaEnd = 0
    var index = 0

    while index < lines.count {
      let line = lines[index]

      // 1. Inside an open fenced code block: preserve verbatim until matching closing fence.
      if let open = fence {
        out.append(line)
        if closesFence(line, opening: open) {
          fence = nil
        }
        justDroppedCommentLine = false
        index += 1
        continue
      }

      // 2. Opening fenced code block (supports blockquote prefixes and up to 3 leading spaces).
      if let open = openingFence(line) {
        fence = open
        inIndentedCode = false
        blankBefore = false
        justDroppedCommentLine = false
        out.append(line)
        index += 1
        continue
      }

      // 3. Blank line.
      if isBlank(line) {
        blankBefore = true
        if justDroppedCommentLine && (out.isEmpty || isBlank(out[out.count - 1]) || index == lines.count - 1) {
          index += 1
          continue
        }
        justDroppedCommentLine = false
        out.append(line)
        index += 1
        continue
      }

      // 4. Indented code block (4+ columns or tab after a blank line, outside lists/blockquotes).
      if (inIndentedCode || blankBefore) && !inList && !hasQuotePrefix(line) && indentWidth(line) >= 4 {
        inIndentedCode = true
        blankBefore = false
        justDroppedCommentLine = false
        out.append(line)
        index += 1
        continue
      }

      inIndentedCode = false
      let wasBlankBefore = blankBefore

      // 5. Block-start HTML comment (`<!--` after optional blockquote prefix and spaces).
      let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
      if startsWithHTMLCommentOpen(line.utf8, at: quoteEnd),
        !noMoreCloseComment,
        quoteDepth == 0 || index >= (failedQuoteCloseReach[quoteDepth] ?? -1)
      {
        if let consumed = consumeLeadingBlockComments(
          in: lines, startLine: index, startOffset: quoteEnd, quoteDepth: quoteDepth,
          noMoreCloseComment: &noMoreCloseComment, failedQuoteCloseReach: &failedQuoteCloseReach)
        {
          if consumed.droppedWholeLines {
            // Preserve `blankBefore` and `inList` from before the hidden comment line(s).
            justDroppedCommentLine = true
            index = consumed.nextLineIndex
            continue
          }
          let prefix = String(line[..<quoteEnd])
          let remainder = String(consumed.remainder.drop(while: { $0 == " " || $0 == "\t" }))
          let firstLine = prefix + remainder
          if isListItem(firstLine) {
            inList = true
          } else if indentWidth(firstLine) == 0 && wasBlankBefore {
            inList = false
          }
          blankBefore = false
          justDroppedCommentLine = false

          let tailStart = consumed.endLine + 1
          if tailStart > cachedParaEnd {
            cachedParaEnd = findParagraphEnd(in: lines, from: tailStart)
          }
          let result = stripInlineInParagraph(
            firstLine: firstLine,
            lines: lines,
            tailRange: tailStart..<cachedParaEnd,
            noMoreCloseComment: &noMoreCloseComment
          )
          for tailIndex in tailStart..<(consumed.endLine + result.consumedLineCount) where isListItem(lines[tailIndex])
          {
            inList = true
          }
          out.append(contentsOf: result.emittedLines)
          index = consumed.endLine + result.consumedLineCount
          continue
        }
      }

      // 6. Regular prose paragraph: update list state and strip inline comments outside code spans.
      if isListItem(line) {
        inList = true
      } else if indentWidth(line) == 0 && wasBlankBefore {
        inList = false
      }
      blankBefore = false
      justDroppedCommentLine = false

      if index >= cachedParaEnd {
        cachedParaEnd = findParagraphEnd(in: lines, from: index)
      }
      let result = stripInlineInParagraph(
        firstLine: nil,
        lines: lines,
        tailRange: index..<cachedParaEnd,
        noMoreCloseComment: &noMoreCloseComment
      )
      for k in (index + 1)..<(index + result.consumedLineCount) where isListItem(lines[k]) {
        inList = true
      }
      out.append(contentsOf: result.emittedLines)
      index += result.consumedLineCount
    }

    if justDroppedCommentLine {
      while let last = out.last, isBlank(last) {
        out.removeLast()
      }
    }

    return out.joined(separator: "\n")
  }

  /// Returns true when `line` opens a block-start HTML comment that does not close on the same line,
  /// so the chunk splitter avoids cutting across blank lines inside a multi-line comment.
  public static func opensMultilineBlockComment(_ line: String) -> Bool {
    guard line.contains("<!--") else { return false }
    let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
    if quoteDepth == 0 && indentWidth(line) >= 4 { return false }
    let utf8 = line.utf8
    guard startsWithHTMLCommentOpen(utf8, at: quoteEnd) else { return false }
    var cursor = quoteEnd
    while startsWithHTMLCommentOpen(utf8, at: cursor) {
      let afterOpen = utf8.index(cursor, offsetBy: 4)
      guard let closeEnd = findCommentCloseSameLine(in: utf8, afterOpen: afterOpen) else {
        return true
      }
      cursor = skipHorizontalWhitespace(in: utf8, from: closeEnd)
    }
    return false
  }

  /// Updates multi-line block comment state across subsequent lines for the chunk splitter.
  public static func updateBlockCommentState(in line: String, inComment: inout Bool) {
    guard inComment else { return }
    let utf8 = line.utf8
    guard let closeEnd = findDoubleDashClose(in: utf8, from: utf8.startIndex) else { return }
    inComment = false
    var cursor = skipHorizontalWhitespace(in: utf8, from: closeEnd)
    while startsWithHTMLCommentOpen(utf8, at: cursor) {
      let afterOpen = utf8.index(cursor, offsetBy: 4)
      guard let nextClose = findCommentCloseSameLine(in: utf8, afterOpen: afterOpen) else {
        inComment = true
        return
      }
      cursor = skipHorizontalWhitespace(in: utf8, from: nextClose)
    }
  }

  // MARK: - Block comment consumption

  private struct BlockCommentConsumption {
    let droppedWholeLines: Bool
    let endLine: Int
    let nextLineIndex: Int
    let remainder: Substring
  }

  private static func consumeLeadingBlockComments(
    in lines: [String],
    startLine: Int,
    startOffset: String.UTF8View.Index,
    quoteDepth: Int,
    noMoreCloseComment: inout Bool,
    failedQuoteCloseReach: inout [Int: Int]
  ) -> BlockCommentConsumption? {
    var curLine = startLine
    var curPos = startOffset
    var strippedAny = false

    while true {
      let utf8 = lines[curLine].utf8
      let afterOpen = utf8.index(curPos, offsetBy: 4)
      guard
        let closed = findBlockCommentClose(
          in: lines,
          startLine: curLine,
          afterOpen: afterOpen,
          quoteDepth: quoteDepth,
          noMoreCloseComment: &noMoreCloseComment,
          failedQuoteCloseReach: &failedQuoteCloseReach
        )
      else {
        guard strippedAny else { return nil }
        return BlockCommentConsumption(
          droppedWholeLines: false,
          endLine: curLine,
          nextLineIndex: curLine + 1,
          remainder: lines[curLine][curPos...]
        )
      }

      strippedAny = true
      curLine = closed.line
      curPos = closed.byteEnd
      let closeUTF8 = lines[curLine].utf8
      let nextNonSpace = skipHorizontalWhitespace(in: closeUTF8, from: curPos)
      if nextNonSpace == closeUTF8.endIndex {
        return BlockCommentConsumption(
          droppedWholeLines: true,
          endLine: curLine,
          nextLineIndex: curLine + 1,
          remainder: ""
        )
      }
      if startsWithHTMLCommentOpen(closeUTF8, at: nextNonSpace),
        !noMoreCloseComment,
        quoteDepth == 0 || curLine >= (failedQuoteCloseReach[quoteDepth] ?? -1)
      {
        curPos = nextNonSpace
        continue
      }
      return BlockCommentConsumption(
        droppedWholeLines: false,
        endLine: curLine,
        nextLineIndex: curLine + 1,
        remainder: lines[curLine][curPos...]
      )
    }
  }

  private static func findBlockCommentClose(
    in lines: [String],
    startLine: Int,
    afterOpen: String.UTF8View.Index,
    quoteDepth: Int,
    noMoreCloseComment: inout Bool,
    failedQuoteCloseReach: inout [Int: Int]
  ) -> (line: Int, byteEnd: String.UTF8View.Index)? {
    if let sameLine = findCommentCloseSameLine(in: lines[startLine].utf8, afterOpen: afterOpen) {
      return (startLine, sameLine)
    }
    var j = startLine + 1
    while j < lines.count {
      if quoteDepth > 0 && parseQuotePrefix(lines[j]).depth < quoteDepth {
        failedQuoteCloseReach[quoteDepth] = max(failedQuoteCloseReach[quoteDepth] ?? -1, j)
        return nil
      }
      let utf8 = lines[j].utf8
      if let closeEnd = findDoubleDashClose(in: utf8, from: utf8.startIndex) {
        return (j, closeEnd)
      }
      j += 1
    }
    noMoreCloseComment = true
    return nil
  }

  // MARK: - Inline paragraph scanning

  private struct ParagraphScanResult {
    let emittedLines: [String]
    let consumedLineCount: Int
  }

  /// Scans consecutive prose lines, stripping closed HTML comments outside CommonMark inline code
  /// spans and backslash escapes. Stops before any subsequent line (`relativeLine > 0`) that begins
  /// a block-start HTML comment outside an open code span so the outer loop can handle multi-line
  /// block comments across blank lines.
  private static func stripInlineInParagraph(
    firstLine: String?,
    lines: [String],
    tailRange: Range<Int>,
    noMoreCloseComment: inout Bool
  ) -> ParagraphScanResult {
    let hasFirst = firstLine != nil
    let totalCount = (hasFirst ? 1 : 0) + tailRange.count
    @inline(__always)
    func lineAt(_ rel: Int) -> String {
      if hasFirst {
        return rel == 0 ? firstLine! : lines[tailRange.lowerBound + rel - 1]
      }
      return lines[tailRange.lowerBound + rel]
    }

    var emitted: [String] = []
    var unmatchedBacktickLengths: Set<Int> = []
    var failedInlineComment = false
    var curLine = 0

    while curLine < totalCount {
      let line = lineAt(curLine)

      // Hand off a block-start HTML comment on a subsequent line to the outer block loop.
      if curLine > 0 {
        let (quoteEnd, _) = parseQuotePrefix(line)
        if startsWithHTMLCommentOpen(line.utf8, at: quoteEnd) {
          return ParagraphScanResult(emittedLines: emitted, consumedLineCount: curLine)
        }
      }

      // Fast path: a prose line with neither backticks nor `<!--` cannot start a code span or comment.
      if !line.contains("<!--") && !line.contains("`") {
        emitted.append(line)
        curLine += 1
        continue
      }

      var curUTF8 = line.utf8
      var pos = curUTF8.startIndex
      var outBytes: [UInt8] = []
      outBytes.reserveCapacity(curUTF8.count)

      while pos < curUTF8.endIndex {
        let byte = curUTF8[pos]

        // 1. Backslash escapes (`\\`, `` \` ``, `\<`) stay literal outside code spans.
        if byte == 0x5C {
          let next = curUTF8.index(after: pos)
          if next < curUTF8.endIndex {
            let escaped = curUTF8[next]
            if escaped == 0x5C || escaped == 0x60 || escaped == 0x3C {
              outBytes.append(byte)
              outBytes.append(escaped)
              pos = curUTF8.index(after: next)
              continue
            }
          }
          outBytes.append(byte)
          pos = next
          continue
        }

        // 2. CommonMark inline code span (exact backtick count, may span lines within paragraph).
        if byte == 0x60 {
          var tickEnd = pos
          var tickLen = 0
          while tickEnd < curUTF8.endIndex && curUTF8[tickEnd] == 0x60 {
            tickLen += 1
            tickEnd = curUTF8.index(after: tickEnd)
          }
          if !unmatchedBacktickLengths.contains(tickLen),
            let close = findMatchingBackticks(
              totalCount: totalCount,
              lineAt: lineAt,
              startLine: curLine,
              startPos: tickEnd,
              length: tickLen
            )
          {
            if close.line == curLine {
              outBytes.append(contentsOf: curUTF8[pos..<close.pos])
              pos = close.pos
            } else {
              // Emit remaining part of opening line, any full middle lines, then continue on close.line.
              outBytes.append(contentsOf: curUTF8[pos..<curUTF8.endIndex])
              emitted.append(String(decoding: outBytes, as: UTF8.self))
              outBytes.removeAll(keepingCapacity: true)
              for mid in (curLine + 1)..<close.line {
                emitted.append(lineAt(mid))
              }
              curLine = close.line
              curUTF8 = lineAt(curLine).utf8
              outBytes.append(contentsOf: curUTF8[curUTF8.startIndex..<close.pos])
              pos = close.pos
            }
          } else {
            unmatchedBacktickLengths.insert(tickLen)
            outBytes.append(contentsOf: curUTF8[pos..<tickEnd])
            pos = tickEnd
          }
          continue
        }

        // 3. Inline HTML comment (`<!-- ... -->`, scoped to this paragraph).
        if byte == 0x3C && startsWithHTMLCommentOpen(curUTF8, at: pos) {
          if !noMoreCloseComment && !failedInlineComment {
            let afterOpen = curUTF8.index(pos, offsetBy: 4)
            if let close = findInlineCommentClose(
              totalCount: totalCount,
              lineAt: lineAt,
              startLine: curLine,
              afterOpen: afterOpen
            ) {
              if close.line == curLine {
                pos = close.pos
              } else {
                curLine = close.line
                curUTF8 = lineAt(curLine).utf8
                pos = close.pos
              }
              continue
            }
            failedInlineComment = true
          }
          outBytes.append(contentsOf: [0x3C, 0x21, 0x2D, 0x2D])
          pos = curUTF8.index(pos, offsetBy: 4)
          continue
        }

        outBytes.append(byte)
        pos = curUTF8.index(after: pos)
      }

      emitted.append(String(decoding: outBytes, as: UTF8.self))
      curLine += 1
    }

    return ParagraphScanResult(emittedLines: emitted, consumedLineCount: totalCount)
  }

  private static func findMatchingBackticks(
    totalCount: Int,
    lineAt: (Int) -> String,
    startLine: Int,
    startPos: String.UTF8View.Index,
    length: Int
  ) -> (line: Int, pos: String.UTF8View.Index)? {
    for lineIndex in startLine..<totalCount {
      let utf8 = lineAt(lineIndex).utf8
      var i = (lineIndex == startLine) ? startPos : utf8.startIndex
      while i < utf8.endIndex {
        if utf8[i] == 0x60 {
          var run = 0
          var j = i
          while j < utf8.endIndex && utf8[j] == 0x60 {
            run += 1
            j = utf8.index(after: j)
          }
          if run == length {
            return (lineIndex, j)
          }
          i = j
        } else {
          i = utf8.index(after: i)
        }
      }
    }
    return nil
  }

  private static func findInlineCommentClose(
    totalCount: Int,
    lineAt: (Int) -> String,
    startLine: Int,
    afterOpen: String.UTF8View.Index
  ) -> (line: Int, pos: String.UTF8View.Index)? {
    if let sameLine = findCommentCloseSameLine(in: lineAt(startLine).utf8, afterOpen: afterOpen) {
      return (startLine, sameLine)
    }
    for lineIndex in (startLine + 1)..<totalCount {
      let utf8 = lineAt(lineIndex).utf8
      if let closeEnd = findDoubleDashClose(in: utf8, from: utf8.startIndex) {
        return (lineIndex, closeEnd)
      }
    }
    return nil
  }

  // MARK: - Low-level line & UTF-8 helpers

  private struct FenceMarker {
    let marker: Character
    let count: Int
  }

  private static func findParagraphEnd(in lines: [String], from start: Int) -> Int {
    var k = start
    while k < lines.count {
      let line = lines[k]
      if isBlank(line) || openingFence(line) != nil {
        break
      }
      k += 1
    }
    return k
  }

  private static func isBlank(_ line: String) -> Bool {
    for b in line.utf8 {
      if b != 0x20 && b != 0x09 { return false }
    }
    return true
  }

  private static func indentWidth(_ line: String) -> Int {
    var width = 0
    for b in line.utf8 {
      if b == 0x20 {
        width += 1
      } else if b == 0x09 {
        width += 4 - (width % 4)
      } else {
        break
      }
    }
    return width
  }

  private static func hasQuotePrefix(_ line: String) -> Bool {
    for b in line.utf8 {
      if b == 0x20 || b == 0x09 { continue }
      return b == 0x3E
    }
    return false
  }

  private static func parseQuotePrefix(_ line: String) -> (end: String.UTF8View.Index, depth: Int) {
    let utf8 = line.utf8
    var i = utf8.startIndex
    var depth = 0
    while i < utf8.endIndex {
      let save = i
      while i < utf8.endIndex && (utf8[i] == 0x20 || utf8[i] == 0x09) {
        i = utf8.index(after: i)
      }
      if i < utf8.endIndex && utf8[i] == 0x3E {
        depth += 1
        i = utf8.index(after: i)
        continue
      }
      i = save
      break
    }
    while i < utf8.endIndex && (utf8[i] == 0x20 || utf8[i] == 0x09) {
      i = utf8.index(after: i)
    }
    return (i, depth)
  }

  private static func openingFence(_ line: String) -> FenceMarker? {
    let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
    if quoteDepth == 0 && indentWidth(line) >= 4 { return nil }
    let utf8 = line.utf8
    guard quoteEnd < utf8.endIndex else { return nil }
    let firstByte = utf8[quoteEnd]
    guard firstByte == 0x60 || firstByte == 0x7E else { return nil }
    var i = quoteEnd
    var count = 0
    while i < utf8.endIndex && utf8[i] == firstByte {
      count += 1
      i = utf8.index(after: i)
    }
    guard count >= 3 else { return nil }
    if firstByte == 0x60 && utf8[i...].contains(0x60) { return nil }
    return FenceMarker(marker: firstByte == 0x60 ? "`" : "~", count: count)
  }

  private static func closesFence(_ line: String, opening: FenceMarker) -> Bool {
    let (quoteEnd, quoteDepth) = parseQuotePrefix(line)
    if quoteDepth == 0 && indentWidth(line) >= 4 { return false }
    let utf8 = line.utf8
    let target: UInt8 = opening.marker == "`" ? 0x60 : 0x7E
    guard quoteEnd < utf8.endIndex, utf8[quoteEnd] == target else { return false }
    var i = quoteEnd
    var count = 0
    while i < utf8.endIndex && utf8[i] == target {
      count += 1
      i = utf8.index(after: i)
    }
    guard count >= opening.count else { return false }
    while i < utf8.endIndex {
      if utf8[i] != 0x20 && utf8[i] != 0x09 { return false }
      i = utf8.index(after: i)
    }
    return true
  }

  private static func isListItem(_ line: String) -> Bool {
    let (quoteEnd, _) = parseQuotePrefix(line)
    let utf8 = line.utf8
    guard quoteEnd < utf8.endIndex else { return false }
    let first = utf8[quoteEnd]
    if first == 0x2D || first == 0x2A || first == 0x2B {
      let next = utf8.index(after: quoteEnd)
      return next == utf8.endIndex || utf8[next] == 0x20 || utf8[next] == 0x09
    }
    if first >= 0x30 && first <= 0x39 {
      var i = quoteEnd
      var digits = 0
      while i < utf8.endIndex && digits < 9 && utf8[i] >= 0x30 && utf8[i] <= 0x39 {
        digits += 1
        i = utf8.index(after: i)
      }
      guard digits >= 1, i < utf8.endIndex, utf8[i] == 0x2E || utf8[i] == 0x29 else { return false }
      let next = utf8.index(after: i)
      return next == utf8.endIndex || utf8[next] == 0x20 || utf8[next] == 0x09
    }
    return false
  }

  private static func skipHorizontalWhitespace(
    in utf8: String.UTF8View, from start: String.UTF8View.Index
  ) -> String.UTF8View.Index {
    var i = start
    while i < utf8.endIndex && (utf8[i] == 0x20 || utf8[i] == 0x09) {
      i = utf8.index(after: i)
    }
    return i
  }

  private static func startsWithHTMLCommentOpen(
    _ utf8: String.UTF8View, at start: String.UTF8View.Index
  ) -> Bool {
    guard start < utf8.endIndex, utf8[start] == 0x3C else { return false }
    let i1 = utf8.index(after: start)
    guard i1 < utf8.endIndex, utf8[i1] == 0x21 else { return false }
    let i2 = utf8.index(after: i1)
    guard i2 < utf8.endIndex, utf8[i2] == 0x2D else { return false }
    let i3 = utf8.index(after: i2)
    guard i3 < utf8.endIndex, utf8[i3] == 0x2D else { return false }
    return true
  }

  /// Matches CommonMark/HTML5 comment close on the opening line: abrupt `<!-->` / `<!--->` or `-->`.
  private static func findCommentCloseSameLine(
    in utf8: String.UTF8View, afterOpen start: String.UTF8View.Index
  ) -> String.UTF8View.Index? {
    guard start < utf8.endIndex else { return nil }
    if utf8[start] == 0x3E {
      return utf8.index(after: start)
    }
    if utf8[start] == 0x2D {
      let next = utf8.index(after: start)
      if next < utf8.endIndex && utf8[next] == 0x3E {
        return utf8.index(after: next)
      }
    }
    return findDoubleDashClose(in: utf8, from: start)
  }

  /// Finds the index immediately after the first `-->` starting at `start`.
  private static func findDoubleDashClose(
    in utf8: String.UTF8View, from start: String.UTF8View.Index
  ) -> String.UTF8View.Index? {
    var i = start
    while i < utf8.endIndex {
      if utf8[i] == 0x2D {
        let i1 = utf8.index(after: i)
        guard i1 < utf8.endIndex else { return nil }
        if utf8[i1] == 0x2D {
          let i2 = utf8.index(after: i1)
          guard i2 < utf8.endIndex else { return nil }
          if utf8[i2] == 0x3E {
            return utf8.index(after: i2)
          }
          // Step by one so `--->` still matches `-->` starting at `i1`.
          i = i1
          continue
        }
        i = i1
        continue
      }
      i = utf8.index(after: i)
    }
    return nil
  }
}
