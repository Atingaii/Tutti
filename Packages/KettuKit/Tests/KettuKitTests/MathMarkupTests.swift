import Foundation
import Testing

@testable import KettuKit

@Suite("MathMarkup")
struct MathMarkupTests {
  /// Extracts all inline formulas and fenced math blocks produced by Foundation's Markdown parser.
  private static func parse(_ markdown: String) throws -> (
    inlineFormulas: [String], blockFormulas: [String], plainText: String
  ) {
    let prepared = MathMarkup.prepare(markdown)
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full,
      failurePolicy: .returnPartiallyParsedIfPossible
    )
    let parsed = try AttributedString(markdown: prepared, options: options)
    var inlineFormulas: [String] = []
    var blockFormulas: [String] = []

    for run in parsed.runs {
      let text = String(parsed[run.range].characters)
      if let intent = run.presentationIntent,
        intent.components.contains(where: {
          if case .codeBlock(let lang) = $0.kind { lang?.lowercased() == "math" } else { false }
        })
      {
        blockFormulas.append(text.trimmingCharacters(in: .newlines))
      } else if run.inlinePresentationIntent?.contains(.code) == true,
        let tex = MathMarkup.tex(text)
      {
        inlineFormulas.append(tex)
      }
    }

    return (inlineFormulas, blockFormulas, String(parsed.characters))
  }

  @Test("Issue #10994 verbatim examples parse all inline formulas including duplicates")
  func issueExamplesParseAllFormulas() throws {
    let markdown = #"""
      - 答案：$(n-1)!/2$
      - 固定起点：剩下 $n-1$ 个城市全排列，有 $(n-1)!$ 种；
      - 无向图：顺时针（$A\to B\to C\to D\to A$）和逆时针（$A\to D\to C\to B\to A$）是同一条回路，除以 2 得 $(n-1)!/2$。

      1. $T(n) = 4T(n/2) + n$ 的时间复杂度是多少？
      2. $T(n) = 2T(n/2) + n/3$ 的时间复杂度是多少？
      """#

    let result = try Self.parse(markdown)
    #expect(
      result.inlineFormulas == [
        "(n-1)!/2",
        "n-1",
        "(n-1)!",
        #"A\to B\to C\to D\to A"#,
        #"A\to D\to C\to B\to A"#,
        "(n-1)!/2",
        "T(n) = 4T(n/2) + n",
        "T(n) = 2T(n/2) + n/3",
      ]
    )
    #expect(result.blockFormulas.isEmpty)
  }

  @Test("Paragraph with 6+ distinct inline formulas and repeated formula parses cleanly")
  func multiFormulaParagraphWithDuplicates() throws {
    let markdown = #"""
      设图有 $n$ 个顶点、$m$ 条边，权重 $w(u,v) \ge 0$，二叉堆 $O((n+m)\log n)$，斐波那契堆 $O(m + n\log n)$，BFS $O(n+m)$，重复 $O((n+m)\log n)$ 与比率 $\alpha = m/n$。
      """#

    let result = try Self.parse(markdown)
    #expect(
      result.inlineFormulas == [
        "n",
        "m",
        #"w(u,v) \ge 0"#,
        #"O((n+m)\log n)"#,
        #"O(m + n\log n)"#,
        "O(n+m)",
        #"O((n+m)\log n)"#,
        #"\alpha = m/n"#,
      ]
    )
  }

  @Test("Block $$ and \\[...\\], inline \\(...\\), tables, lists, and quotes parse as math")
  func blockAndContainerFormulas() throws {
    let markdown = #"""
      $$
      \sum_{k=1}^{n} k^2 = \frac{n(n+1)(2n+1)}{6}
      $$

      \[
      \int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}
      \]

      行内 \(a^2 + b^2 = c^2\) 与价格 $5 and $10。

      | 算法 | 复杂度 |
      | --- | --- |
      | 归并 | $O(n \log n)$ |

      > 引用 $\nabla \cdot \mathbf{E} = 0$
      """#

    let result = try Self.parse(markdown)
    #expect(result.blockFormulas.count == 2)
    #expect(result.blockFormulas[0] == #"\sum_{k=1}^{n} k^2 = \frac{n(n+1)(2n+1)}{6}"#)
    #expect(result.blockFormulas[1] == #"\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}"#)
    #expect(result.inlineFormulas == ["a^2 + b^2 = c^2", #"O(n \log n)"#, #"\nabla \cdot \mathbf{E} = 0"#])
    #expect(result.plainText.contains("$5 and $10"))
  }

  @Test("Empty and unclosed math delimiters stay verbatim source without losing backslashes or blanking")
  func emptyAndUnclosedDelimitersStayVerbatim() throws {
    let emptyInline = try Self.parse(#"空公式：$$ $$ 与 $$$$ 与 \( \) 与 \[ \] 结束。"#)
    #expect(emptyInline.inlineFormulas.isEmpty)
    #expect(emptyInline.blockFormulas.isEmpty)
    #expect(emptyInline.plainText.contains("$$ $$"))
    #expect(emptyInline.plainText.contains("$$$$"))
    #expect(emptyInline.plainText.contains(#"\( \)"#))
    #expect(emptyInline.plainText.contains(#"\[ \]"#))

    let emptyBlock = try Self.parse("$$\n   \n$$\n\n\\[\n   \n\\]")
    #expect(emptyBlock.inlineFormulas.isEmpty)
    #expect(emptyBlock.blockFormulas.isEmpty)
    #expect(emptyBlock.plainText.contains("$$"))
    #expect(emptyBlock.plainText.contains(#"\["#))
    #expect(emptyBlock.plainText.contains(#"\]"#))

    let unclosedStreaming = try Self.parse(#"流式中：\(a + b 与 \[c + d"#)
    #expect(unclosedStreaming.inlineFormulas.isEmpty)
    #expect(unclosedStreaming.blockFormulas.isEmpty)
    #expect(unclosedStreaming.plainText.contains(#"\(a + b"#))
    #expect(unclosedStreaming.plainText.contains(#"\[c + d"#))

    let emptyFollowedByReal = try Self.parse(#"空 \( \) 后跟 \(x + 1\) 和 $$ $$ 后跟 $$y + 2$$"#)
    #expect(emptyFollowedByReal.inlineFormulas == ["x + 1", "y + 2"])
    #expect(emptyFollowedByReal.plainText.contains(#"\( \)"#))
    #expect(emptyFollowedByReal.plainText.contains("$$ $$"))
  }

  @Test("hasOpenCodeFence distinguishes streaming unclosed math fences from closed display blocks")
  func openCodeFenceDetection() {
    #expect(!MathMarkup.hasOpenCodeFence("$$\nT(n) = 4T(n/2) + n\n$$"))
    #expect(!MathMarkup.hasOpenCodeFence(#"\[S_n = \sum_{i=1}^n i\]"#))
    #expect(!MathMarkup.hasOpenCodeFence("```math\nE = mc^2\n```"))
    #expect(MathMarkup.hasOpenCodeFence("```math\nE = mc^2"))
    #expect(MathMarkup.hasOpenCodeFence("> ```math\n> E = mc^2"))
    #expect(!MathMarkup.hasOpenCodeFence("> ```math\n> E = mc^2\n> ```"))
    #expect(!MathMarkup.hasOpenCodeFence("- ```math\n  x^2 + y^2 = z^2\n  ```"))
  }

  @Test("keepingLineBreaks keeps quote- and list-prefixed math fences balanced")
  func keepingLineBreaksWithPrefixedMathFences() {
    let listMath = MathMarkup.prepare(
      """
      - $$x^2 + y^2 = z^2$$

      First line
      Second line
      """)
    let listKept = MathMarkup.keepingLineBreaks(listMath)
    #expect(listKept.contains("First line  \nSecond line"))
    #expect(!listKept.contains("x^2 + y^2 = z^2  "))

    let quotedMath = MathMarkup.prepare(
      """
      > $$
      > a = 1
      > b = 2
      > $$

      Line A
      Line B
      """)
    let quotedKept = MathMarkup.keepingLineBreaks(quotedMath)
    #expect(quotedKept.contains("> a = 1\n> b = 2"))
    #expect(quotedKept.contains("Line A  \nLine B"))
  }

  @Test("BlockRenderCacheIndex protects active formulas across 64+ off-screen formulas")
  func cacheIndexProtectsActiveKeys() {
    var index = BlockRenderCacheIndex<String>(maxKept: 64, maxBytes: 64 * 1024 * 1024)
    index.retain("pinned-a")
    _ = index.record("pinned-a", bytes: 1024)

    for i in 0..<80 {
      let key = "offscreen-\(i)"
      let evicted = index.record(key, bytes: 1024)
      #expect(!evicted.contains("pinned-a"))
    }
    #expect(index.order.contains("pinned-a"))
    #expect(index.order.count == 64)

    _ = index.release("pinned-a")
    let evictedAfterRelease = index.record("offscreen-next", bytes: 1024)
    #expect(evictedAfterRelease.contains("pinned-a"))
  }
}
