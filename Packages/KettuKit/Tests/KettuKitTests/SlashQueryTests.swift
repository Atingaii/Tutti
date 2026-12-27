import Foundation
import KettuKit
import Testing

@Suite struct SlashQueryTests {
  private static let compact = SlashCommand(name: "compact", description: "Compact context", kind: .command)
  private static let cs = SlashCommand(name: "cs", description: "Run code stability skill", kind: .skill)
  private static let csPlan = SlashCommand(name: "cs-plan", description: "Plan code stability task", kind: .skill)
  private static let codeReview = SlashCommand(name: "code-review", description: "Review changes", kind: .skill)
  private static let pluginShip = SlashCommand(
    name: "release-kit:ship", description: "Ship release",
    source: .plugin(id: "p1", name: "release-kit", title: "Release kit"))
  private static let unannotatedSkill = SlashCommand(name: "deploy-check", description: "Check deploy")

  private static let commands: [SlashCommand] = [
    compact, cs, csPlan, codeReview, pluginShip, unannotatedSkill,
  ]

  // MARK: - Trigger & Word Boundary Detection

  @Test func triggersAtLeadingAndMidSentenceWordBoundaries() {
    #expect(SlashQuery.at("/", caret: 1) == SlashQuery(start: 0, query: ""))
    #expect(SlashQuery.at("/rev", caret: 4) == SlashQuery(start: 0, query: "rev"))
    #expect(SlashQuery.at("please /code", caret: 12) == SlashQuery(start: 7, query: "code"))
    #expect(SlashQuery.at("please /", caret: 8) == SlashQuery(start: 7, query: ""))
    #expect(SlashQuery.at("line 1\n/cs", caret: 10) == SlashQuery(start: 7, query: "cs"))
    #expect(SlashQuery.at("tab\t/comp", caret: 9) == SlashQuery(start: 4, query: "comp"))
    #expect(SlashQuery.at("/cs /code", caret: 9) == SlashQuery(start: 4, query: "code"))
    #expect(SlashQuery.at("use /release-kit:sh", caret: 19) == SlashQuery(start: 4, query: "release-kit:sh"))
  }

  @Test func triggersAfterNonAsciiAndSurrogateBoundaries() {
    // CJK character immediately before `/` (no ASCII space required).
    let cjk = "请帮我用/code"
    #expect(SlashQuery.at(cjk, caret: (cjk as NSString).length) == SlashQuery(start: 4, query: "code"))

    // CJK punctuation before `/`.
    let cjkPunct = "好的，/cs"
    #expect(SlashQuery.at(cjkPunct, caret: (cjkPunct as NSString).length) == SlashQuery(start: 3, query: "cs"))

    // Emoji (2 UTF-16 code units) immediately before `/`.
    let emoji = "🎉/rev"
    #expect(SlashQuery.at(emoji, caret: (emoji as NSString).length) == SlashQuery(start: 2, query: "rev"))

    // Editing before existing trailing CJK text stops the forward scan before the CJK characters.
    let beforeCjk = "请用/rev看看"
    #expect(SlashQuery.at(beforeCjk, caret: 6) == SlashQuery(start: 2, query: "rev"))
  }

  @Test func preservesPathsUrlsAndOrdinarySlashes() {
    let cases: [(String, Int?)] = [
      ("a/b", nil),
      ("a/b", 2),
      ("src/main.swift", nil),
      ("src/main.swift", 4),
      ("https://github.com/KettuAI/ios", nil),
      ("https://github.com/KettuAI/ios", 8),
      ("./scripts/build.sh", nil),
      ("../README.md", nil),
      ("~/Documents/notes.md", nil),
      ("1/2", nil),
      ("2026/12/19", nil),
      ("yes/no", nil),
      ("// comment", 2),
      ("//foo", 1),
      ("/usr/local/bin", nil),
      ("/usr/local/bin", 3),
      ("open /usr/local/bin", nil),
      ("open /usr/local/bin", 9),
      ("请查看/usr/local/bin", nil),
      ("(/review)", 8),
      ("use / ", nil),
      ("", 0),
    ]
    for (text, explicitCaret) in cases {
      let caret = explicitCaret ?? (text as NSString).length
      #expect(SlashQuery.at(text, caret: caret) == nil, "Expected nil for \(text.debugDescription) @ \(caret)")
    }
  }

  @Test func editsMidWordAndBeforeClosingPunctuation() {
    // Caret in the middle of an existing `/word` scans to the word's end so replacing leaves no tail.
    let mid = "please /cod-review this"
    #expect(SlashQuery.at(mid, caret: 11) == SlashQuery(start: 7, query: "cod-review"))

    // Caret right before clause punctuation stops the query before the comma.
    let punct = "use /rev, then ship"
    #expect(SlashQuery.at(punct, caret: 8) == SlashQuery(start: 4, query: "rev"))

    // Caret after clause punctuation closes the slash query.
    #expect(SlashQuery.at(punct, caret: 9) == nil)
  }

  // MARK: - Filtering & Precise In-Place Replacement

  @Test func ordersPrefixMatchesBeforeSubstringMatches() {
    let matches = SlashQuery.matching(Self.commands, query: "cs")
    #expect(matches.map(\.name) == ["cs", "cs-plan"])

    let caseInsensitive = SlashQuery.matching(Self.commands, query: "CODE")
    #expect(caseInsensitive.map(\.name) == ["code-review"])

    let empty = SlashQuery.matching(Self.commands, query: "")
    #expect(empty.map(\.name) == Self.commands.map(\.name))

    let substring = SlashQuery.matching(Self.commands, query: "review")
    #expect(substring.map(\.name) == ["code-review"])
  }

  @Test func replacesOnlyActiveSlashTokenInPlace() throws {
    // Leading token.
    let q0 = try #require(SlashQuery.at("/com", caret: 4))
    let r0 = q0.replaced(in: "/com", with: "compact")
    #expect(r0.text == "/compact ")
    #expect(r0.caret == 9)

    // Mid-sentence token without touching surrounding text or adding duplicate spaces.
    let midText = "please /cod check this"
    let q1 = try #require(SlashQuery.at(midText, caret: 11))
    let r1 = q1.replaced(in: midText, with: "code-review")
    #expect(r1.text == "please /code-review check this")
    #expect(r1.caret == 20)

    // Mid-word edit replaces the whole slash word without leaving fragments.
    let midWord = "please /cod-rev check"
    let q2 = try #require(SlashQuery.at(midWord, caret: 11))
    let r2 = q2.replaced(in: midWord, with: "code-review")
    #expect(r2.text == "please /code-review check")
    #expect(r2.caret == 20)

    // Stacking multiple skills keeps earlier skills intact even when unannotated (`kind == nil`).
    let stacked = "/cs /dep"
    let q3 = try #require(SlashQuery.at(stacked, caret: 8))
    let r3 = q3.replaced(in: stacked, with: "deploy-check")
    #expect(r3.text == "/cs /deploy-check ")
    #expect(r3.caret == 18)

    // CJK before and after.
    let cjk = "请用/rev看看"
    let q4 = try #require(SlashQuery.at(cjk, caret: 6))
    let r4 = q4.replaced(in: cjk, with: "code-review")
    #expect(r4.text == "请用/code-review 看看")
    #expect(r4.caret == 15)

    // Emoji UTF-16 offset preservation.
    let emoji = "🎉/rev"
    let q5 = try #require(SlashQuery.at(emoji, caret: (emoji as NSString).length))
    let r5 = q5.replaced(in: emoji, with: "code-review")
    #expect(r5.text == "🎉/code-review ")
    #expect(r5.caret == 15)
  }

  // MARK: - + Menu Commands Insertion

  @Test func insertsSlashOnCleanWordBoundary() {
    // Empty draft.
    let empty = SlashQuery.insert(in: "", at: 0)
    #expect(empty.text == "/")
    #expect(empty.caret == 1)
    #expect(SlashQuery.at(empty.text, caret: empty.caret) == SlashQuery(start: 0, query: ""))

    // Caret at 0 before existing text adds a separating space so the existing word is not swallowed.
    let leading = SlashQuery.insert(in: "hello", at: 0)
    #expect(leading.text == "/ hello")
    #expect(leading.caret == 1)
    let leadingQuery = SlashQuery.at(leading.text, caret: leading.caret)
    #expect(leadingQuery == SlashQuery(start: 0, query: ""))
    #expect(leadingQuery?.replaced(in: leading.text, with: "compact").text == "/compact hello")

    // Caret at end of word adds a leading space.
    let afterWord = SlashQuery.insert(in: "please check", at: 12)
    #expect(afterWord.text == "please check /")
    #expect(afterWord.caret == 14)

    // Caret after space inserts `/` directly.
    let afterSpace = SlashQuery.insert(in: "please ", at: 7)
    #expect(afterSpace.text == "please /")
    #expect(afterSpace.caret == 8)

    // Caret already inside an active slash word is a no-op.
    let already = SlashQuery.insert(in: "please /cs", at: 10)
    #expect(already.text == "please /cs")
    #expect(already.caret == 10)

    // Caret splitting a UTF-16 surrogate pair snaps safely past the emoji.
    let emoji = SlashQuery.insert(in: "🎉test", at: 1)
    #expect(emoji.text == "🎉 / test")
    #expect(emoji.caret == 4)
  }

  @Test func insertsDirectCommandAtCaret() {
    let inserted = SlashQuery.insertCommand("code-review", in: "please check", at: 12)
    #expect(inserted.text == "please check /code-review ")
    #expect(inserted.caret == 26)

    let leading = SlashQuery.insertCommand("compact", in: "hello", at: 0)
    #expect(leading.text == "/compact hello")
    #expect(leading.caret == 9)
  }

  // MARK: - Popover State & Completed Suppression (Desktop #6165 Parity)

  @Test func tracksActiveTypingAndSuppressesCommittedTokenReopen() {
    let existing = " review doc.md"
    var state = SlashPopoverState(text: existing, caret: 0, activeStart: nil)

    // Actively typing `/`, `/c`, `/cs` right before existing whitespace keeps the menu open.
    let s1 = SlashQuery.nextPopoverState(from: state, text: "/\(existing)", caret: 1, commands: Self.commands)
    #expect(s1.slash == SlashQuery(start: 0, query: ""))
    state = s1.state

    let s2 = SlashQuery.nextPopoverState(from: state, text: "/c\(existing)", caret: 2, commands: Self.commands)
    #expect(s2.slash == SlashQuery(start: 0, query: "c"))
    state = s2.state

    let s3 = SlashQuery.nextPopoverState(from: state, text: "/cs\(existing)", caret: 3, commands: Self.commands)
    #expect(s3.slash == SlashQuery(start: 0, query: "cs"))
    state = s3.state

    // Moving past the space closes the menu.
    let s4 = SlashQuery.nextPopoverState(from: state, text: "/cs\(existing)", caret: 4, commands: Self.commands)
    #expect(s4.slash == nil)
    state = s4.state

    // Moving the caret back onto `/cs| review doc.md` does NOT reopen the menu.
    let s5 = SlashQuery.nextPopoverState(from: state, text: "/cs\(existing)", caret: 3, commands: Self.commands)
    #expect(s5.slash == nil)

    // Suppression of a just-picked command clears as soon as a second `/` is typed.
    let completed = CompletedSlash(start: 0, name: "code-review")
    #expect(
      SlashQuery.popoverAt("/code-review", caret: 12, commands: Self.commands, completed: completed, activeTyping: true)
        == nil
    )
    let second = "/code-review /cs"
    let rawSecond = SlashQuery.at(second, caret: second.count)
    #expect(!SlashQuery.keepsCompleted(second, completed: completed, raw: rawSecond))
    #expect(
      SlashQuery.popoverAt(second, caret: second.count, commands: Self.commands, completed: nil)
        == SlashQuery(start: 13, query: "cs")
    )
  }

  // MARK: - Committed Tokens, Bot Empty Commands & Protocol Decoding

  @Test func highlightsCommittedSlashTokensWithoutAffectingActiveEdit() {
    let text = "/compact please /code-review /cs"
    let active = SlashQuery.at(text, caret: text.count)
    let tokens = SlashQuery.committedTokens(in: text, commands: Self.commands, active: active)
    #expect(tokens == ["/compact", "/code-review"])

    // When the same command name is currently active as a second token, suppress whole-token
    // reference deletion while typing so Backspace deletes one character at a time.
    let duplicate = "/cs /cs"
    let dupActive = SlashQuery.at(duplicate, caret: duplicate.count)
    #expect(SlashQuery.committedTokens(in: duplicate, commands: Self.commands, active: dupActive).isEmpty)

    // Paths are never returned as committed command tokens.
    #expect(SlashQuery.committedTokens(in: "/compact/foo bar ", commands: Self.commands).isEmpty)
  }

  @Test func buildsBotEmptyCommandsAndDeduplicatesAgentEntries() throws {
    let rawKettu: JSONValue = [
      ["name": "ship", "description": "Run checklist", "origin": ["kind": "user"]]
    ]
    let kettu: [KettuCommand] = try rawKettu.decode()
    let agent = [
      SlashCommand(name: "code-review", description: "Review", kind: .skill),
      SlashCommand(name: "code-review", description: "Duplicate", kind: .skill),
      SlashCommand(name: "btw", description: "Side chat", source: .kettu),
    ]
    let list = SlashQuery.botEmptyCommands(agentCommands: agent, kettuCommands: kettu)
    #expect(list.map(\.name) == ["ship", "code-review"])

    // A bare Kettu `btw` command is also hidden on an empty chat, while a clash-qualified `user:btw` stays.
    let rawWithBtw: JSONValue = [
      ["name": "ship", "description": "Run checklist", "origin": ["kind": "user"]],
      ["name": "btw", "description": "My btw", "origin": ["kind": "user"]],
    ]
    let kettuWithBtw: [KettuCommand] = try rawWithBtw.decode()
    #expect(SlashQuery.botEmptyCommands(agentCommands: [], kettuCommands: kettuWithBtw).map(\.name) == ["ship"])
    #expect(
      SlashQuery.botEmptyCommands(agentCommands: agent, kettuCommands: kettuWithBtw).map(\.name)
        == ["ship", "user:btw", "code-review"]
    )
  }

  @Test func decodesSlashCommandKindResiliently() throws {
    let skillJSON: JSONValue = ["name": "code-review", "description": "Review", "kind": "skill"]
    let skill: SlashCommand = try skillJSON.decode()
    #expect(skill.kind == .skill)
    #expect(skill.isSkill)

    let commandJSON: JSONValue = ["name": "compact", "description": "Compact", "kind": "command"]
    let command: SlashCommand = try commandJSON.decode()
    #expect(command.kind == .command)
    #expect(!command.isSkill)

    let legacyJSON: JSONValue = ["name": "init", "description": "Init"]
    let legacy: SlashCommand = try legacyJSON.decode()
    #expect(legacy.kind == nil)
    #expect(!legacy.isSkill)

    let futureJSON: JSONValue = ["name": "future", "description": "Future", "kind": "workflow"]
    let futureKind: SlashCommand = try futureJSON.decode()
    #expect(futureKind.kind == nil)
  }

  @Test func boundsBackwardScanOnHugeSingleLinePaste() {
    let huge = "/" + String(repeating: "a", count: 50_000)
    #expect(SlashQuery.at(huge, caret: huge.count) == nil)
  }
}
