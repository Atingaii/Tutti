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
