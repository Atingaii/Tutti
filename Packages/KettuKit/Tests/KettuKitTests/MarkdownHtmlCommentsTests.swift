import Foundation
import Testing

@testable import KettuKit

@Suite("MarkdownHtmlComments")
struct MarkdownHtmlCommentsTests {
  @Test func stripsLeakedKettuNextMarkersAndTrailingTextVariants() {
    let withTrailingToken = """
      Done reviewing the gallery.

      <!--kettu-next: 继续等待 ... 完成后看最终 55 帧画廊 v3-->tracer
      """
    #expect(MarkdownHtmlComments.strip(withTrailingToken) == "Done reviewing the gallery.\n\ntracer")

    let standaloneAtEnd = "All checks passed.\n\n<!--kettu-next: run release checklist-->"
    #expect(MarkdownHtmlComments.strip(standaloneAtEnd) == "All checks passed.")

    let inlineAfterProse = "Completed<!--kettu-next: run `swift test` now-->tracer"
    #expect(MarkdownHtmlComments.strip(inlineAfterProse) == "Completedtracer")

    let withBackticksOnOwnLine = "Finished.\n<!--kettu-next: run `swift test` on `dev`-->\n"
    #expect(MarkdownHtmlComments.strip(withBackticksOnOwnLine) == "Finished.")

    let crlfInput = "Line 1\r\n<!--kettu-next: next step-->\r\nLine 2"
    #expect(MarkdownHtmlComments.strip(crlfInput) == "Line 1\nLine 2")

    let commentOnly = "<!--kettu-next: only marker-->"
    #expect(MarkdownHtmlComments.strip(commentOnly) == "")
  }

  @Test func stripsOrdinaryBlockInlineAndMultilineHtmlComments() {
    #expect(MarkdownHtmlComments.strip("Hello <!-- note --> world") == "Hello  world")

    let betweenLines = """
      Line 1
      <!-- hidden -->
      Line 2
      """
    #expect(MarkdownHtmlComments.strip(betweenLines) == "Line 1\nLine 2")

    let betweenParagraphs = """
      Para 1

      <!-- hidden -->

      Para 2
      """
    #expect(MarkdownHtmlComments.strip(betweenParagraphs) == "Para 1\n\nPara 2")

    let multilineBlockWithBlankAndFence = """
      Before
      <!--
      commented paragraph 1

      ```swift
      let hidden = true
      ```
      -->
      After
      """
    #expect(MarkdownHtmlComments.strip(multilineBlockWithBlankAndFence) == "Before\nAfter")

    let multilineBlockWithTrailingText = "Before\n<!--\nhidden\n-->After"
    #expect(MarkdownHtmlComments.strip(multilineBlockWithTrailingText) == "Before\nAfter")

    let multilineInline = "Hello <!-- line 1\nline 2 --> world"
    #expect(MarkdownHtmlComments.strip(multilineInline) == "Hello  world")

    let consecutiveOnSameLine = "<!-- a -->   <!-- b -->\nVisible"
    #expect(MarkdownHtmlComments.strip(consecutiveOnSameLine) == "Visible")

    let consecutiveAcrossLines = "<!-- a --><!--\nb\n-->\nVisible"
    #expect(MarkdownHtmlComments.strip(consecutiveAcrossLines) == "Visible")

    let inListAndQuote = """
      - item 1
          <!-- hidden in list continuation -->
      - item 2

      > Quoted 1
      > <!-- hidden in quote -->
      > Quoted 2
      """
    #expect(
      MarkdownHtmlComments.strip(inListAndQuote) == """
        - item 1
        - item 2

        > Quoted 1
        > Quoted 2
        """)

    #expect(MarkdownHtmlComments.strip("a<!-->b<!--->c<!---->d") == "abcd")
  }

  @Test func preservesFencedIndentedAndInlineCodeAndEscapes() {
    let fencedBackticks = """
      Example:

      ```html
      <!--kettu-next: keep me-->
      <!-- keep normal comment -->
      ```
      """
    #expect(MarkdownHtmlComments.strip(fencedBackticks) == fencedBackticks)

    let fencedTildesAndNested = """
      ~~~~markdown
      ~~~
      <!-- keep inside longer fence -->
      ~~~
      ~~~~
      """
    #expect(MarkdownHtmlComments.strip(fencedTildesAndNested) == fencedTildesAndNested)

    let fencedInBlockquote = """
      > ```html
      > <!-- keep inside quoted fence -->
      > ```
      """
    #expect(MarkdownHtmlComments.strip(fencedInBlockquote) == fencedInBlockquote)

    let indentedCode = """
      Indented example:

          <!-- keep indented line 1 -->
          <!-- keep indented line 2 -->

          <!-- keep indented line 3 -->
      """
    #expect(MarkdownHtmlComments.strip(indentedCode) == indentedCode)

    let inlineCode = "Use `<!--kettu-next: foo-->` and `` `<!-- bar -->` `` literally."
    #expect(MarkdownHtmlComments.strip(inlineCode) == inlineCode)

    let multilineInlineCode = """
      Show `start
      <!-- keep inside multiline code span -->
      end` and <!-- strip outside --> done.
      """
    #expect(
      MarkdownHtmlComments.strip(multilineInlineCode) == """
        Show `start
        <!-- keep inside multiline code span -->
        end` and  done.
        """)

    #expect(MarkdownHtmlComments.strip(#"Literal \<!-- keep --> here"#) == #"Literal \<!-- keep --> here"#)
    #expect(MarkdownHtmlComments.strip(#"Escaped slash \\<!-- hidden --> here"#) == #"Escaped slash \\ here"#)
    #expect(MarkdownHtmlComments.strip(#"Escaped tick \` <!-- hidden --> \` end"#) == #"Escaped tick \`  \` end"#)
  }

  @Test func unclosedCommentsNeverSwallowFollowingParagraphsOrCodeBlocks() {
    let inlineBeforeFence = """
      HTML comments start with <!-- in markup.

      ```html
      <!-- example -->
      ```
      """
    #expect(MarkdownHtmlComments.strip(inlineBeforeFence) == inlineBeforeFence)

    let unclosedAtEnd = "Note:\n<!-- never closed\nstill visible"
    #expect(MarkdownHtmlComments.strip(unclosedAtEnd) == unclosedAtEnd)

    let unclosedInQuote = """
      > <!-- unclosed quote comment
      > still inside quote

      Outside text --> stays visible.
      """
    #expect(MarkdownHtmlComments.strip(unclosedInQuote) == unclosedInQuote)
  }

  @Test func tracksMultilineBlockCommentStateForChunkSplitting() {
    #expect(MarkdownHtmlComments.opensMultilineBlockComment("<!--"))
    #expect(MarkdownHtmlComments.opensMultilineBlockComment("  <!-- start"))
    #expect(MarkdownHtmlComments.opensMultilineBlockComment("<!-- a --> <!-- b"))
    #expect(!MarkdownHtmlComments.opensMultilineBlockComment("<!-- closed -->"))
    #expect(!MarkdownHtmlComments.opensMultilineBlockComment("    <!-- indented code"))
    #expect(!MarkdownHtmlComments.opensMultilineBlockComment("prose <!-- inline"))

    var inComment = true
    MarkdownHtmlComments.updateBlockCommentState(in: "still inside", inComment: &inComment)
    #expect(inComment)
    MarkdownHtmlComments.updateBlockCommentState(in: "done --> <!-- next", inComment: &inComment)
    #expect(inComment)
    MarkdownHtmlComments.updateBlockCommentState(in: "closed -->", inComment: &inComment)
    #expect(!inComment)
  }

  @Test func mediaReferencesIgnoreCommentedOutImages() {
    let markdown = """
      <!--kettu-next: inspect ![hidden](/Users/alice/secret.png) and `phantom.jpg`-->
      Visible: ![real](/Users/alice/real.png)
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(refs == [MediaReference(path: "/Users/alice/real.png", origin: .image)])
  }

  @Test func stripsPathologicalUnclosedDelimitersInLinearTime() {
    let unclosedBlocks = String(repeating: "<!-- unclosed\n", count: 8_000)
    let alternating = String(repeating: "line\n<!-- x -->\n", count: 5_000)
    let badTicks = String(repeating: "` `` ``` ", count: 5_000) + "<!-- hidden -->"

    let ms = ScanTime.fastestMs {
      #expect(MarkdownHtmlComments.strip(unclosedBlocks) == unclosedBlocks)
      let strippedAlt = MarkdownHtmlComments.strip(alternating)
      #expect(!strippedAlt.contains("<!--"))
      let strippedTicks = MarkdownHtmlComments.strip(badTicks)
      #expect(!strippedTicks.contains("<!-- hidden -->"))
    }
    #expect(ms < ScanTime.limitMs)
  }
}
