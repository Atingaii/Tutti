import Foundation
import Testing

@testable import KettuKit

/// What a request shows as the thing it asks to do, and where it may be allowed.
struct AskedSubjectTests {
  private func json(
    title: String = "Run the login tests", kind: String = "execute", raw: String?, description: String? = nil,
    reason: String? = nil, paths: [String] = [], digest: JSONValue? = nil, risk: String = "safe"
  ) -> JSONObject {
    var permission: JSONObject = [
      "requestId": "req", "risk": .string(risk),
      "options": [
        ["id": "once", "name": "Allow once", "kind": "allow_once"],
        ["id": "deny", "name": "Deny", "kind": "reject_once"],
      ],
    ]
    if let reason { permission["reason"] = .string(reason) }
    var entry: JSONObject = [
      "kind": "tool", "id": "t", "title": .string(title), "toolKind": .string(kind), "status": "pending",
      "content": [], "locations": .array(paths.map { ["path": .string($0)] }), "permission": .object(permission),
      "permissionResult": nil,
    ]
    if let raw { entry["rawInput"] = .string(raw) }
    if let description { entry["description"] = .string(description) }
    if let digest { entry["rawInputDigest"] = digest }
    return entry
  }

  private func tool(_ json: JSONObject) throws -> ToolEntry {
    guard case .tool(let tool) = ThreadEntry(json: json) else { throw CancellationError() }
    return tool
  }

  private func pendingApproval(_ json: JSONObject) -> SwarmPendingApproval? {
    SwarmPendingApproval(
      entry: ThreadEntry(json: json), memberName: "verifier", sessionId: "s", requestedAt: 1, fallbackTitle: "Approval")
  }

  @Test(
    arguments: [
      (nil, nil), ("Runs the login tests", nil), (nil, "It needs the network"),
      ("Runs the login tests", "It needs the network"),
    ] as [(String?, String?)])
  func theCommandIsShownWhateverIsSaidAboutIt(description: String?, reason: String?) throws {
    let entry = json(raw: "rm -rf .cache", description: description, reason: reason, paths: ["/p/login.test.ts"])
    let subject = AskedSubject(try tool(entry))
    #expect(subject.text == "rm -rf .cache")
    #expect(subject.line == "rm -rf .cache")
    #expect(subject.agentWords == [description].compactMap { $0 })
    #expect(subject.reason == reason)

    let approval = try #require(pendingApproval(entry))
    #expect(approval.title == "rm -rf .cache")
    #expect(approval.subject?.text == "rm -rf .cache")
    #expect(approval.approveOptionId == "once")
  }

  @Test func aCutIsAlwaysMarked() throws {
    let several = AskedSubject(command: "npm test\nnode scripts/reset.mjs")
    #expect(several.text == "npm test\nnode scripts/reset.mjs")
    #expect(several.preview == "npm test …")
    #expect(several.name == "npm test …")
    #expect(!several.isWholeInLine)

    let commented = AskedSubject(command: "\n# Run the tests\n\nnode scripts/reset.mjs --all")
    #expect(commented.preview == "… node scripts/reset.mjs --all")
    #expect(commented.name == "node …")
    #expect(!commented.isWholeInLine)

    let long = AskedSubject(command: "echo " + String(repeating: "a", count: 400))
    #expect(long.preview?.hasSuffix(" …") == true)
    #expect(long.name?.hasSuffix(" …") == true)
    #expect(!long.isWholeInLine)

    let short = AskedSubject(command: "npm test")
    #expect(short.preview == "npm test" && short.name == "npm test" && short.isWholeInLine)
    #expect(AskedSubject(command: "npm test -- login").name == "npm test …")
    #expect(AskedSubject(command: "ls").name == "ls")
  }

  @Test func aLineAllowsOnlyWhatItShows() {
    let line = String(repeating: "a", count: AskedSubject.lineLength)
    #expect(AskedSubject(command: line).isWholeInLine)
    #expect(!AskedSubject(command: line + "a").isWholeInLine)
    for command in ["a && b", "a || b", "a; b", "a | b", "a\nb", "a\rb", "a\u{202E}b", "a\u{200B}b", "  \n "] {
      #expect(!AskedSubject(command: command).isWholeInLine, "\(command.debugDescription)")
    }
  }

  @Test(arguments: ["\u{6C49}", "\u{304B}", "\u{D55C}", "\u{FF0C}", "\u{1112}\u{1161}\u{11AB}", "👍🏽", "🇫🇮", "☀️", "1️⃣"])
  func aFullWidthCharacterTakesTwoColumns(_ character: String) {
    #expect(AskedSubject(command: String(repeating: character, count: 30)).isWholeInLine)
    #expect(!AskedSubject(command: String(repeating: character, count: 31)).isWholeInLine)
    #expect(AskedSubject(command: String(repeating: character, count: 29) + "ab").isWholeInLine)
    #expect(!AskedSubject(command: String(repeating: character, count: 29) + "abc").isWholeInLine)
  }

  @Test func aMarkOnACharacterTakesNoColumn() {
    #expect(AskedSubject(command: String(repeating: "e\u{301}", count: 60)).isWholeInLine)
    #expect(!AskedSubject(command: String(repeating: "e\u{301}", count: 61)).isWholeInLine)
    #expect(AskedSubject.fitsLine(String(repeating: "👩‍👩‍👧", count: 30)))
    #expect(!AskedSubject.fitsLine(String(repeating: "👩‍👩‍👧", count: 31)))
  }

  /// Drawn many columns wide, these would push the end of the command out of the line.
  @Test(arguments: [("\u{2E3B}", 22), ("\u{FDFD}", 12), ("\u{1242B}", 20)])
  func aVeryWideCharacterTakesTheRoomItIsDrawnIn(_ character: String, _ count: Int) {
    let command = String(repeating: character, count: count) + "& rm -rf old"
    #expect(command.count <= AskedSubject.lineLength)
    #expect(!AskedSubject(command: command).isWholeInLine)
    #expect(!AskedSubject.fitsLine(command))
  }

  @Test(arguments: ["é", "ж", "λ", "—", "…", "“", "→", "\u{FF76}"])
  func anOrdinaryCharacterStillTakesOneColumn(_ character: String) {
    #expect(AskedSubject(command: String(repeating: character, count: 60)).isWholeInLine)
  }

  @Test(arguments: [
    ("git sta\u{200D}tus", "git sta⟨U+200D⟩tus"),
    ("git status\u{200B}", "git status⟨U+200B⟩"),
    ("\u{2060}git status", "⟨U+2060⟩git status"),
    ("git sta\u{202E}tus --short", "git sta⟨U+202E⟩tus …"),
  ])
  func aLineMarksWhatDrawsNothing(sent: String, name: String) {
    let subject = AskedSubject(command: sent)
    #expect(subject.name == name)
    #expect(subject.preview == VisibleText.marked(sent))
    #expect(subject.text == sent)
    #expect(!subject.isWholeInLine)
    #expect(!subject.allowsInOneStep(lineFits: true, cardShown: false))
  }

  @Test func aCommandThatWasNotSentIsSaidToBeMissing() throws {
    for raw in [nil, "", " \n"] as [String?] {
      let entry = json(raw: raw, description: "Runs them all")
      let subject = AskedSubject(try tool(entry))
      #expect(subject.isMissing && subject.preview == nil && subject.name == nil && !subject.isWholeInLine)
      #expect(subject.line == subject.missingWords)
      #expect(!subject.line.contains("login"))
      #expect(subject.agentWords == ["Run the login tests", "Runs them all"])
      let approval = try #require(pendingApproval(entry))
      #expect(approval.title == subject.missingWords)
      #expect(approval.approveOptionId == nil && approval.rejectOptionId == "deny")
    }
    let sized = AskedSubject(try tool(json(raw: nil, digest: ["size": 48_000, "lines": 900])))
    #expect(sized.isMissing && sized.digest?.size == 48_000)
    #expect(sized.missingWords != AskedSubject(try tool(json(raw: nil))).missingWords)
  }

  @Test func everyChangeIsUnderItsOwnFile() throws {
    var entry = json(title: "Tidy up", kind: "edit", raw: nil)
    func diff(_ path: String, _ text: String) -> JSONValue {
      ["type": "diff", "path": .string(path), "oldText": "old", "newText": .string(text)]
    }
    entry["content"] = [
      diff("/p/src/a.swift", "one"), diff("/q/b.swift", "two"), diff("/private/p/src/a.swift", "three"),
    ]
    let files = try tool(entry).fileDiffs(folder: "/p")
    #expect(files.map(\.name) == ["src/a.swift", "/q/b.swift"])
    #expect(files.map { $0.segments.map(\.newText) } == [["one", "three"], ["two"]])
    #expect(AskedSubject(try tool(entry), folder: "/p").text == files.map(\.name).joined(separator: "\n"))
  }

  @Test func otherKindsShowTheirOwnSubject() throws {
    let edit = AskedSubject(
      try tool(json(title: "Tidy up", kind: "edit", raw: nil, paths: ["/p/a.swift", "/p/a.swift"])), folder: "/p")
    #expect(edit.text == "a.swift" && edit.isWholeInLine && edit.agentTitle == "Tidy up")
    let two = AskedSubject(
      try tool(json(title: "Tidy up", kind: "edit", raw: nil, paths: ["/p/a.swift", "/q/b.swift"])), folder: "/p")
    #expect(two.text == "a.swift\n/q/b.swift" && two.preview == "a.swift …" && !two.isWholeInLine)
    #expect(AskedSubject(try tool(json(title: "Tidy up", kind: "edit", raw: nil))).isMissing)

    let fetch = AskedSubject(
      try tool(json(title: "Read the docs", kind: "fetch", raw: #"{"url":"https://example.com/a","prompt":"Sum up"}"#)))
    #expect(fetch.text == "https://example.com/a")
    #expect(AskedSubject(try tool(json(title: "Read the docs", kind: "fetch", raw: nil))).isMissing)

    let call = AskedSubject(try tool(json(title: "tracker: close", kind: "other", raw: "{\n  \"id\": 4\n}")))
    #expect(call.text == "{\n  \"id\": 4\n}" && call.preview == "{ \"id\": 4 }" && call.agentTitle == "tracker: close")
  }

  @Test func aBotsWorkRequestKeepsItsCommandBesideTheReason() throws {
    let entry: JSONObject = [
      "kind": "bot_work_request", "id": "w", "workSessionId": "s2", "toolTitle": "Run the tests", "toolKind": "execute",
      "rawInput": "npm test\nnode scripts/reset.mjs", "reason": "Runs the tests",
      "permission": [
        "requestId": "r", "options": [["id": "once", "name": "Allow once", "kind": "allow_once"]],
      ],
    ]
    let approval = try #require(pendingApproval(entry))
    #expect(approval.entryId == "w" && approval.title == "npm test …" && approval.approveOptionId == nil)
    #expect(approval.subject?.text == "npm test\nnode scripts/reset.mjs")
    #expect(approval.subject?.reason == "Runs the tests" && approval.subject?.agentWords == [])
  }

  @Test func listsAndBatchesFollowTheSameRule() throws {
    func row(_ raw: String?) throws -> InboxRequestRow {
      try #require(
        InboxRequestRow.rows(
          entries: [ThreadEntry(json: json(raw: raw))], askedAt: nil, suggestions: nil, fallbackAskedAt: 1
        ).first)
    }
    #expect(try row("npm test").commandTitle == "npm test")
    #expect(try row("npm test").isBatchEligible)
    #expect(try row("npm test\nnode scripts/reset.mjs").commandTitle == "npm test …")
    #expect(try !row("npm test\nnode scripts/reset.mjs").isBatchEligible)
    #expect(try row(nil).commandTitle == AskedSubject(tool(json(raw: nil))).missingWords)
    #expect(try !row(nil).isBatchEligible)
  }

  @Test func aToolWithoutInputIsToldByItsName() throws {
    let entry = json(title: "tracker: list", kind: "other", raw: nil)
    let subject = AskedSubject(try tool(entry))
    #expect(!subject.isMissing && subject.text == nil)
    #expect(subject.line == "tracker: list" && subject.isWholeInLine)
    #expect(!subject.agentWords.contains("tracker: list"))
    #expect(pendingApproval(entry)?.approveOptionId == "once")
    for kind in ["execute", "edit", "fetch"] {
      #expect(AskedSubject(try tool(json(title: "tracker: list", kind: kind, raw: nil))).isMissing)
    }
  }

  @Test func manySpacesDoNotHideWhatFollows() {
    let command = "npm test" + String(repeating: " ", count: 40) + "node b.mjs"
    let subject = AskedSubject(command: command)
    #expect(command.count <= AskedSubject.lineLength)
    #expect(subject.preview == "npm test …" && subject.name == "npm test …")
    #expect(!subject.isWholeInLine)
    // A card draws all of it.
    #expect(subject.text.map(VisibleText.marked) == command)
    #expect(AskedSubject(command: "ls  -l").preview == "ls  -l")
  }

  @Test func allowIsOneStepOnlyWhenWhatItAllowsShows() throws {
    let short = AskedSubject(command: "npm test")
    #expect(short.allowsInOneStep(lineFits: true, cardShown: false))
    #expect(short.allowsInOneStep(lineFits: true, cardShown: nil))
    // Large type or a narrow screen cuts it all the same.
    #expect(!short.allowsInOneStep(lineFits: false, cardShown: false))
    #expect(!short.allowsInOneStep(lineFits: false, cardShown: nil))
    // The line names the first by its start alone, and cannot show the others.
    let long = "npm " + String(repeating: "a", count: AskedSubject.lineLength)
    for command in ["git push --force", "npm test\nnode b.mjs", long, "npm  \u{200B}test", "npm te\u{3164}st"] {
      let subject = AskedSubject(command: command)
      #expect(!subject.allowsInOneStep(lineFits: true, cardShown: false), "\(command.debugDescription)")
      #expect(!subject.allowsInOneStep(lineFits: true, cardShown: nil), "\(command.debugDescription)")
      #expect(subject.allowsInOneStep(lineFits: false, cardShown: true), "\(command.debugDescription)")
    }
    // A tool that takes no input has nothing more to show than its name.
    let bare = AskedSubject(try tool(json(title: "tracker: list", kind: "other", raw: nil)))
    #expect(bare.allowsInOneStep(lineFits: false, cardShown: nil))
  }

  @Test func aCardShowsWhenMostOfItsTextDoes() {
    func shown(_ top: Double, _ bottom: Double, room: Double = 600) -> Bool? {
      AskedSubject.isMostlyShown(top: top, bottom: bottom, roomTop: 100, roomBottom: room)
    }
    #expect(shown(200, 300) == true)
    // Its end under the dock, then its start under the bar.
    #expect(shown(540, 640) == true)
    #expect(shown(550, 650) == false)
    #expect(shown(60, 160) == true)
    #expect(shown(40, 140) == false)
    #expect(shown(700, 800) == false)
    // Not laid out yet.
    #expect(shown(200, 200) == nil)
    #expect(shown(200, 300, room: 100) == nil)
    #expect(shown(.nan, 300) == nil)
  }

  @Test(arguments: [
    ("Always allow `rm \u{202E}txt.sh`", "Always allow rm ⟨U+202E⟩txt.sh"),
    ("Always allow rm \u{202E}txt.sh", "Always allow rm ⟨U+202E⟩txt.sh"),
    // Markdown can spell the character out.
    ("Always allow `ls` &#x202E;txt", "Always allow ls ⟨U+202E⟩txt"),
    ("Always allow `npm test`", "Always allow npm test"),
    ("Always allow `git\u{200D} push`", "Always allow git⟨U+200D⟩ push"),
    ("Always allow `git\u{200B} push`", "Always allow git⟨U+200B⟩ push"),
    ("Al\u{200B}low all\u{200D}", "Al⟨U+200B⟩low all⟨U+200D⟩"),
    // The joiners of a family are part of how it is drawn.
    (
      "Always allow `echo \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}`",
      "Always allow echo \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
    ),
    (
      "Allow \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}",
      "Allow \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
    ),
  ])
  func anAnswersNameIsMarkedLikeTheCard(sent: String, drawn: String) {
    let words = VisibleText.markedName(sent)
    #expect(String(words.characters) == drawn)
    #expect(words.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true } == sent.contains("`"))
  }

  private static let marks: [(String, String)] = [
    ("a\u{202E}b\u{202C}", "a⟨U+202E⟩b⟨U+202C⟩"),
    ("a\u{2066}b\u{2069}", "a⟨U+2066⟩b⟨U+2069⟩"),
    ("a\u{200B}b", "a⟨U+200B⟩b"),
    ("a\u{200D}b", "a⟨U+200D⟩b"),
    ("a\u{2028}b", "a⟨U+2028⟩b"),
    ("a\u{3164}b\u{2800}", "a⟨U+3164⟩b⟨U+2800⟩"),
    ("a\u{E0041}b", "a⟨U+E0041⟩b"),
    ("a\u{FE0F}b", "a⟨U+FE0F⟩b"),
    ("a\u{1B}[8mb", "a⟨U+001B⟩[8mb"),
  ]

  @Test(arguments: marks)
  func whatDrawsNothingIsMarked(sent: String, drawn: String) {
    #expect(VisibleText.marked(sent) == drawn)
    // The text that is copied stays as it was sent.
    #expect(AskedSubject(command: sent).text == sent)
  }

  @Test(arguments: [
    "npm test\n\tnode b.mjs\r\n",
    "git commit -m '\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} \u{2764}\u{FE0F}\u{200D}\u{1F525}'",
    "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308} 1\u{FE0F}\u{20E3} \u{1F44D}\u{1F3FD}",
    "echo \u{0645}\u{0631}\u{062D}\u{0628}\u{0627}",
    "echo \u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}",
    "echo \u{05E9}\u{05B8}\u{05DC}\u{05D5}\u{05B9}\u{05DD}", "echo \u{4E2D}\u{6587}\u{3000}caf\u{E9}",
  ])
  func ordinaryTextIsLeftAsItIs(text: String) {
    #expect(VisibleText.marked(text) == text)
  }

  @Test func cardCommandFitKeepsCommandsReadableAndUsesTwoLinesWhenRoomAllows() {
    #expect(AskedSubject.CardCommandFit.minFontSize >= 11)
    let width = AskedSubject.CardCommandFit.expandedIslandWidth

    // Short commands fit on one line at full size.
    let short = AskedSubject.cardCommandFit("npm test", maxLines: 2, availableWidth: width)
    #expect(short.fitsWhole && short.lines == 1)

    let push = AskedSubject.cardCommandFit("git push -u origin fix/streak-reset", maxLines: 1, availableWidth: width)
    #expect(push.fitsWhole && push.lines == 1)

    // A 45-character command still fits on one line above the readable floor.
    let medium = AskedSubject.cardCommandFit(
      "git commit -m \"fix: handle empty list safely\"", maxLines: 1, availableWidth: width)
    #expect(medium.fitsWhole && medium.lines == 1)

    // A 60-character ASCII command cannot fit on one line at a readable size, so one-line slots
    // fall back to Open instead of shrinking to ~8pt; two-line slots show it whole across two lines.
    let sixtyAscii = "cp -R build/web ../shop-live/public --remove-destination -v2"
    let sixtyOneLine = AskedSubject.cardCommandFit(sixtyAscii, maxLines: 1, availableWidth: width)
    #expect(!sixtyOneLine.fitsWhole)
    let sixtyTwoLines = AskedSubject.cardCommandFit(sixtyAscii, maxLines: 2, availableWidth: width)
    #expect(sixtyTwoLines.fitsWhole && sixtyTwoLines.lines == 2)

    // A 30-CJK command (60 columns) behaves the same: Open on one line, whole across two lines.
    let thirtyCjk = "备份今天的数据并把旧的报告移到归档目录然后通知值班的同事们查"
    #expect(!AskedSubject.cardCommandFit(thirtyCjk, maxLines: 1, availableWidth: width).fitsWhole)
    let cjkTwoLines = AskedSubject.cardCommandFit(thirtyCjk, maxLines: 2, availableWidth: width)
    #expect(cjkTwoLines.fitsWhole && cjkTwoLines.lines == 2)

    // Over 60 columns never allows directly even with two lines.
    let thirtyOneCjk = "备份今天的数据并把旧的报告移到归档目录然后通知值班的同事们查看"
    #expect(!AskedSubject.cardCommandFit(thirtyOneCjk, maxLines: 2, availableWidth: width).fitsWhole)

    // Narrow available width rejects commands that would truncate.
    #expect(
      !AskedSubject.cardCommandFit("git push -u origin fix/streak-reset", maxLines: 1, availableWidth: 140).fitsWhole)
  }

  @Test func cardCommandFitRejectsIncompleteOrUnsafeInputs() {
    let width = AskedSubject.CardCommandFit.expandedIslandWidth
    let rejected = [
      "",
      "   ",
      "npm test\nnode reset.mjs",
      "npm test && node reset.mjs",
      "npm test || node reset.mjs",
      "npm test; node reset.mjs",
      "npm test | cat",
      "npm te\u{200B}st",
      "rm \u{202E}txt.sh",
      "ls\u{1B}[8m",
      "npm test" + String(repeating: " ", count: 16) + "x",
      String(repeating: "\u{2E3B}", count: 22) + "x",
    ]
    for command in rejected {
      #expect(
        !AskedSubject.cardCommandFit(command, maxLines: 2, availableWidth: width).fitsWhole,
        "\(command.debugDescription)")
    }
    // Non-command file paths still respect readable width, newlines, and invisible characters.
    #expect(
      AskedSubject.cardCommandFit("Sources/App/Main.swift", maxLines: 1, availableWidth: width, isCommand: false)
        .fitsWhole)
    #expect(
      !AskedSubject.cardCommandFit("a.swift\nb.swift", maxLines: 2, availableWidth: width, isCommand: false).fitsWhole)
    #expect(
      !AskedSubject.cardCommandFit("a\u{200B}.swift", maxLines: 2, availableWidth: width, isCommand: false).fitsWhole)
  }
}
