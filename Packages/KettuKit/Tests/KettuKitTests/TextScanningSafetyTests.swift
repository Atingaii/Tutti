import Foundation
import Testing

@testable import KettuKit

@Suite("Pathological text, parser & stack-safety stress suite (#313, #314)")
struct TextScanningSafetyTests {
  /// Recursive tree node used to verify balanced binary reduction keeps tree depth O(log N)
  /// so dropping/traversing 10,000+ nodes never overflows a 512 KB stack.
  private final class TreeNode: @unchecked Sendable {
    let left: TreeNode?
    let right: TreeNode?
    let depth: Int

    init(leaf: Int) {
      self.left = nil
      self.right = nil
      self.depth = 1
      _ = leaf
    }

    init(_ lhs: TreeNode, _ rhs: TreeNode) {
      self.left = lhs
      self.right = rhs
      self.depth = max(lhs.depth, rhs.depth) + 1
    }
  }

  // MARK: - Balanced tree reduction (#313 stack overflow)

  @Test("BalancedReduce builds O(log N) tree and survives 10,000 items on a 512 KB stack")
  func balancedReduceAvoidsStackOverflow() {
    var depth = 0
    let ms = ScanTime.fastestMs {
      depth = LargeStackWorker.runSync(stackSize: 512 * 1024, name: "test.balanced-reduce") {
        let leaves = (0..<10_000).map(TreeNode.init(leaf:))
        // The tree deallocates recursively at scope exit on this 512 KB stack.
        return BalancedReduce.reduce(leaves) { TreeNode($0, $1) }?.depth ?? 0
      }
    }
    // ceil(log2(10_000)) + 1 == 15
    #expect(depth <= 16)
    #expect(ms < ScanTime.limitMs)
  }

  // MARK: - SentChipScanner functional parity & stress

  @Test("SentChipScanner matches normal URLs, mentions, and slash commands accurately")
  func sentChipScannerNormalCases() {
    let text = "Check https://github.com/KettuAI/ios/pull/310, @README.md, and (https://kettu.sh/docs)!"
    let tokens = SentChipScanner.tokens(in: text)
    #expect(
      tokens.map { String(text[$0.range]) } == [
        "https://github.com/KettuAI/ios/pull/310",
        "@README.md",
        "https://kettu.sh/docs",
      ])
    #expect(tokens.map(\.isMention) == [false, true, false])

    #expect(SentChipScanner.stripHTTPPrefix("https://kettu.sh") == "kettu.sh")
    #expect(SentChipScanner.stripHTTPPrefix("http://example.com") == "example.com")
    #expect(SentChipScanner.stripHTTPPrefix("ftp://example.com") == "ftp://example.com")

    let cmd = "/review_pr:123 extra args"
    let cmdRange = SentChipScanner.leadingSlashCommand(in: cmd)
    #expect(cmdRange.map { String(cmd[$0]) } == "/review_pr:123")
    #expect(SentChipScanner.leadingSlashCommand(in: "/ space") == nil)
    #expect(SentChipScanner.leadingSlashCommand(in: "plain") == nil)
  }

  @Test("SentChipScanner stays fast on 100 KB cookies, logs, and punctuation storms")
  func sentChipScannerPathologicalInputs() {
    let bigCookie = String(
      repeating: "session_id=abc123; _ga=GA1.2.456; auth=foo@bar.com; next=https://example.com/a/b?x=1;",
      count: 1_200
    )
    let dotStorm = "@" + String(repeating: ".", count: 80_000)
    let httpDotStorm = "https://" + String(repeating: ".", count: 80_000)
    let hugeSingleBlob = "https://example.com/" + String(repeating: "a", count: 80_000)

    let ms = ScanTime.fastestMs {
      let cookieTokens = SentChipScanner.tokens(in: bigCookie)
      #expect(cookieTokens.count <= SentChipScanner.defaultMaxTokenCount)
      #expect(SentChipScanner.tokens(in: dotStorm).isEmpty)
      #expect(SentChipScanner.tokens(in: httpDotStorm).isEmpty)
      // Over-sized unbroken URL blob stays plain text instead of becoming an unbreakable chip.
      #expect(SentChipScanner.tokens(in: hugeSingleBlob).isEmpty)
      _ = SentChipScanner.webURLRanges(in: bigCookie)
    }
    #expect(ms < ScanTime.limitMs)
  }

  // MARK: - Composer links & chips stress (#313, #314)

  @Test("PlainTextStylePlanner and ComposerChipSpec stay fast on 60 KB+ pastes, parens, and 500 URLs")
  func composerLinkAndChipStress() {
    let parens = "https://example.com/path" + String(repeating: ")", count: 60_000)
    let manyUrls = (0..<500).map {
      "entry_\($0) https://api.example.com/v1/items/\($0)?token=abcdef0123456789 "
    }.joined()
    let hugeGithubLike = "https://github.com/" + String(repeating: "a", count: 60_000)

    let ms = ScanTime.fastestMs {
      let trimmed = PlainTextStylePlanner.links(in: parens)
      #expect(trimmed == ["https://example.com/path"])

      let spans = PlainTextStylePlanner.desiredSpans(
        in: manyUrls, references: [], chips: [], includeLinks: true, chipTitles: [:], tinted: nil
      )
      #expect(spans.chips.count == PlainTextStylePlanner.maxLinkChips)

      #expect(ComposerChipSpec.parse(hugeGithubLike)?.kind == .webLink)
      #expect(ComposerChipSpec.parse("https://github.com/KettuAI/ios/pull/310")?.kind == .githubPull)
      #expect(
        ComposerChipSpec.parse("https://www.github.com/KettuAI/ios/issues/313#issuecomment-1")?.kind == .githubIssue)
    }
    #expect(ms < ScanTime.limitMs)
  }

  // MARK: - Markdown / Media / Math / Swarm stress (#314)

  @Test("MediaReferences.prepareMarkdown avoids O(N^2) backtracking on 60 KB unclosed brackets")
  func mediaReferencesBracketStress() {
    let payload = String(repeating: "[", count: 30_000) + "](" + String(repeating: "a ", count: 15_000)
    let ms = ScanTime.fastestMs {
      let out = MediaReferences.prepareMarkdown(payload)
      #expect(out == payload)
    }
    #expect(ms < ScanTime.limitMs)
  }

  @Test("MathMarkup.prepare stays fast on 60 KB unclosed delimiters and backticks")
  func mathMarkupPathologicalStress() {
    let unclosedParens = String(repeating: "\\(a ", count: 15_000)
    let unclosedBrackets = String(repeating: "\\[a\n", count: 5_000)
    let mismatchedTicks = String(repeating: "` `` ``` ", count: 6_000) + "$x$"

    let ms = ScanTime.fastestMs {
      _ = MathMarkup.prepare(unclosedParens)
      _ = MathMarkup.prepare(unclosedBrackets)
      _ = MathMarkup.prepare(mismatchedTicks)
    }
    #expect(ms < ScanTime.limitMs)
  }

  @Test("SwarmDerivation title stripping avoids O(N^2) backtracking on 60 KB repetitive Markdown tokens")
  func swarmDerivationMarkdownStress() {
    let underscores = String(repeating: "_a ", count: 20_000)
    let brackets = String(repeating: "[[a](", count: 12_000)
    let stars = String(repeating: "**a ", count: 15_000)

    let ms = ScanTime.fastestMs {
      _ = stripSwarmPostTitle(underscores)
      _ = stripSwarmPostTitle(brackets)
      _ = stripSwarmPostTitle(stars)
    }
    #expect(ms < ScanTime.limitMs)
  }

  // MARK: - Linear parser replacements (#314)

  @Test("SafeTextParsers preserve exact behavior and stay fast on pathological inputs")
  func safeTextParsersParityAndStress() {
    // Email parity
    #expect(SafeTextParsers.isValidEmail("user@example.com"))
    #expect(SafeTextParsers.isValidEmail("a.b+c@sub.example.co"))
    #expect(!SafeTextParsers.isValidEmail("invalid"))
    #expect(!SafeTextParsers.isValidEmail("a@b"))
    #expect(!SafeTextParsers.isValidEmail("a@.com"))
    #expect(!SafeTextParsers.isValidEmail("a@b."))
    #expect(!SafeTextParsers.isValidEmail("a@b@c.com"))
    #expect(!SafeTextParsers.isValidEmail("a b@c.com"))

    // HTML doctype parity
    let normalHTML = "  <!-- comment 1 -->\n<!-- comment 2 --> <!DOCTYPE html><html></html>"
    let afterDoctype = SafeTextParsers.htmlDoctypeEndIndex(in: normalHTML)
    #expect(String(normalHTML[afterDoctype...]) == "<html></html>")

    // Newline collapsing parity
    #expect(SafeTextParsers.collapseNewlines("hello  \n\t  world\nnext") == "hello world next")
    #expect(SafeTextParsers.collapseNewlines("single   line") == "single   line")

    // ANSI stripping parity
    #expect(SafeTextParsers.stripANSIEscapes("\u{1B}[31merr\u{1B}[0m \u{1B}]0;title\u{07}ok") == "err ok")

    // Leading bold parity
    #expect(SafeTextParsers.leadingBoldText(in: "**Heading** rest") == "Heading")
    #expect(SafeTextParsers.leadingBoldText(in: "__Sub__ rest") == "Sub")
    #expect(SafeTextParsers.leadingBoldText(in: "plain text") == nil)

    // MCP & workflow tool parsing parity
    let claude = SafeTextParsers.parseMcpToolTitle("mcp__kettu__read_file")
    #expect(claude?.server == "kettu" && claude?.tool == "read_file" && claude?.direct == true)
    let colon = SafeTextParsers.parseMcpToolTitle("kettu： set_plan")
    #expect(colon?.server == "kettu" && colon?.tool == "set_plan" && colon?.direct == true)
    let dot = SafeTextParsers.parseMcpToolTitle("kettu.list_sessions")
    #expect(dot?.server == "kettu" && dot?.tool == "list_sessions" && dot?.direct == false)
    #expect(SafeTextParsers.parseWorkflowToolName("mcp__kettu__suggest_workflow") == "suggest_workflow")
    #expect(SafeTextParsers.parseWorkflowToolName("kettu: create_workflow") == "create_workflow")

    // Stress every parser with 50 KB–100 KB adversarial strings that previously hung for seconds.
    let badEmail = "a@" + String(repeating: "a.", count: 25_000) + "@"
    let badHTML = String(repeating: "<!-- c --> ", count: 5_000) + "<html>"
    let badSpaces = String(repeating: " ", count: 80_000)
    let badANSI = String(repeating: "\u{1B}]" + String(repeating: "a", count: 50), count: 1_500)
    let badBold = "**" + String(repeating: "a", count: 80_000)
    let badMcp = "mcp__" + String(repeating: "a__", count: 20_000) + " tail"
    let badPath = String(repeating: "a:123:", count: 10_000) + "x"
    let badFence = "swift " + String(repeating: "a/b.", count: 15_000) + "!"

    var emailOK = true
    #expect(ScanTime.fastestMs { emailOK = SafeTextParsers.isValidEmail(badEmail) } < ScanTime.limitMs)
    #expect(!emailOK)

    var doctypeIdx = badHTML.endIndex
    #expect(ScanTime.fastestMs { doctypeIdx = SafeTextParsers.htmlDoctypeEndIndex(in: badHTML) } < ScanTime.limitMs)
    #expect(doctypeIdx == badHTML.startIndex)

    var collapsed = ""
    #expect(ScanTime.fastestMs { collapsed = SafeTextParsers.collapseNewlines(badSpaces) } < ScanTime.limitMs)
    #expect(collapsed == badSpaces)

    #expect(ScanTime.fastestMs { _ = SafeTextParsers.stripANSIEscapes(badANSI) } < ScanTime.limitMs)

    var bold: Substring? = "x"
    #expect(ScanTime.fastestMs { bold = SafeTextParsers.leadingBoldText(in: badBold) } < ScanTime.limitMs)
    #expect(bold == nil)

    var mcp: (server: String, tool: String, direct: Bool)? = ("a", "b", true)
    #expect(ScanTime.fastestMs { mcp = SafeTextParsers.parseMcpToolTitle(badMcp) } < ScanTime.limitMs)
    #expect(mcp == nil)

    var lineNo: Int? = 1
    #expect(ScanTime.fastestMs { lineNo = LocalFileLink.splitLineSuffix(badPath).line } < ScanTime.limitMs)
    #expect(lineNo == nil)

    #expect(ScanTime.fastestMs { _ = CodeFence(info: badFence) } < ScanTime.limitMs)

    // PlanDiff.plain on normal markdown and 80 KB unclosed delimiter runs.
    #expect(PlanDiff.plain("## **Step 1**: run `swift test` and __verify__") == ["Step 1: run swift test and verify"])
    let badPlan = "## **" + String(repeating: "a", count: 80_000) + "\n`" + String(repeating: "b", count: 40_000)
    #expect(ScanTime.fastestMs { _ = PlanDiff.plain(badPlan) } < ScanTime.limitMs)

    // GitHubReference.mentions on 80 KB adversarial hashes/slashes.
    let badRefs = String(repeating: "owner/repo#notnum a/b/c# ", count: 3_200) + "KettuAI/ios#314"
    var refs: [(range: Range<String.Index>, reference: GitHubReference)] = []
    #expect(ScanTime.fastestMs { refs = GitHubReference.mentions(in: badRefs, repository: nil) } < ScanTime.limitMs)
    #expect(refs.count == 1 && refs[0].reference.number == 314)
  }
}

@Suite("A head start goes before everything a delivered page brings")
struct LeadingHeadStartTests {
  private static let meta = "<meta policy>"

  @Test(
    "It follows a leading doctype, so the page keeps its mode, and comes first without one",
    arguments: [
      ("<!doctype html><html></html>", "<!doctype html>|<html></html>"),
      (" \n<!-- a --> <!DOCTYPE html>\n<p>", " \n<!-- a --> <!DOCTYPE html>|\n<p>"),
      ("\u{FEFF}<!doctype html><p>", "<!doctype html>|<p>"),
      ("\u{FEFF}<p>", "|<p>"),
      ("<?xml version=\"1.0\"?>\n<!DOCTYPE html><p>", "<?xml version=\"1.0\"?>\n<!DOCTYPE html>|<p>"),
      ("<!-- <head> --><p>", "|<!-- <head> --><p>"),
      ("<script>x()</script><head></head>", "|<script>x()</script><head></head>"),
      // Comments the parser has already closed must not hide a tag from the scan.
      ("<!--><link a><!-- --><!doctype html>", "|<!--><link a><!-- --><!doctype html>"),
      ("<!---><link a><!-- --><!doctype html>", "|<!---><link a><!-- --><!doctype html>"),
      ("<!-- a --!><link a><!-- --><!doctype html>", "|<!-- a --!><link a><!-- --><!doctype html>"),
      // A vertical tab is text to the parser, so a doctype after it comes too late.
      ("\u{0B}<!doctype html><p>", "|\u{0B}<!doctype html><p>"),
    ])
  func placement(html: String, expected: String) {
    #expect(Artifacts.withLeadingHeadStart(html, Self.meta) == expected.replacingOccurrences(of: "|", with: Self.meta))
  }
}
