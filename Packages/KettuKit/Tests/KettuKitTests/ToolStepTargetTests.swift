import Foundation
import Testing

@testable import KettuKit

@Suite struct ToolStepTargetTests {
  private func makeTool(
    kind: ToolEntry.Kind,
    title: String = "",
    rawInput: String? = nil,
    locations: [ToolEntry.Location] = [],
    label: String? = nil
  ) -> ToolEntry {
    ToolEntry(
      id: "t:1",
      title: title,
      toolKind: kind,
      status: .completed,
      content: [],
      locations: locations,
      permission: nil,
      permissionResult: nil,
      rawInput: rawInput,
      rawInputDigest: nil,
      description: nil,
      label: label,
      question: nil,
      planVersion: nil,
      structured: nil,
      elicitation: nil
    )
  }

  @Test func searchDecodesHostPayloadAndExtractsQueryInsteadOfRawJSON() {
    let entry = ThreadEntry(json: [
      "kind": "tool",
      "id": "t:search-1",
      "toolKind": "search",
      "status": "completed",
      "title": "\"swift 6 concurrency\" on Web",
      "rawInput": "{\"query\":\"swift 6 concurrency\"}",
      "content": [],
      "locations": [],
    ])
    guard case .tool(let tool) = entry else {
      Issue.record("expected tool entry")
      return
    }
    #expect(tool.stepTarget(verb: "Search") == "swift 6 concurrency")
    #expect(tool.semanticSubject == "swift 6 concurrency")
  }

  @Test func searchParsesPrettyPrintedAndMultilineJSONInputs() {
    let pretty = makeTool(
      kind: .search,
      title: "\"actor isolation\" on Web",
      rawInput: "{\n  \"query\": \"actor isolation\"\n}"
    )
    #expect(pretty.stepTarget() == "actor isolation")

    let multilineValue = makeTool(
      kind: .search,
      title: "Web Search",
      rawInput: #"{"query":"first line\n  second line"}"#
    )
    #expect(multilineValue.stepTarget() == "first line second line")
  }

  @Test func searchExtractsSemanticKeysWithPriorityAndCaseInsensitivity() {
    let grepPattern = makeTool(
      kind: .search,
      title: "Search for formatRow",
      rawInput: #"{"pattern":"formatRow","path":"src"}"#
    )
    #expect(grepPattern.stepTarget() == "formatRow")

    // `pattern` must win over `glob` in grep-like inputs.
    let patternOverGlob = makeTool(
      kind: .search,
      title: "Grep",
      rawInput: #"{"glob":"*.swift","pattern":"rawInput","path":"ios"}"#
    )
    #expect(patternOverGlob.stepTarget() == "rawInput")

    let globOnly = makeTool(
      kind: .search,
      title: "Find files",
      rawInput: #"{"glob":"**/*.swift","path":"ios"}"#
    )
    #expect(globOnly.stepTarget() == "**/*.swift")

    let capitalizedKey = makeTool(
      kind: .search,
      title: "Search ToolEntry",
      rawInput: #"{"Query":"ToolEntry","SearchPath":"ios"}"#
    )
    #expect(capitalizedKey.stepTarget() == "ToolEntry")

    let snakeAndCamel = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"search_term":"StepLine"}"#
    )
    #expect(snakeAndCamel.stepTarget() == "StepLine")

    let searchQuery = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"searchQuery":"Kettu iOS"}"#
    )
    #expect(searchQuery.stepTarget() == "Kettu iOS")

    let keywordsArray = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"keywords":["SwiftUI","lineLimit"]}"#
    )
    #expect(keywordsArray.stepTarget() == "SwiftUI, lineLimit")

    let skipBlankPrimary = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"query":"   ","pattern":"ToolStepTarget"}"#
    )
    #expect(skipBlankPrimary.stepTarget() == "ToolStepTarget")

    let unicodeAndEscapes = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"query":"中文搜索 \"quoted\" \\ path"}"#
    )
    #expect(unicodeAndEscapes.stepTarget() == #"中文搜索 "quoted" \ path"#)

    // Literal JSON text searched inside a valid `pattern` field stays verbatim.
    let literalBracesPattern = makeTool(
      kind: .search,
      title: "Search",
      rawInput: #"{"pattern":"{\"nested\":1}"}"#
    )
    #expect(literalBracesPattern.stepTarget() == #"{"nested":1}"#)
  }

  @Test func searchFallsBackToReadableTitleWhenRawInputMissingOrEmpty() {
    let nilInput = makeTool(kind: .search, title: "\"swift testing\" on Web", rawInput: nil)
    #expect(nilInput.stepTarget() == "\"swift testing\" on Web")

    let emptyInput = makeTool(kind: .search, title: "Search formatRow", rawInput: "")
    #expect(emptyInput.stepTarget() == "Search formatRow")

    let whitespaceInput = makeTool(kind: .search, title: "  Search\n  formatRow  ", rawInput: " \n\t ")
    #expect(whitespaceInput.stepTarget() == "Search formatRow")
  }

  @Test func searchFallsBackToTitleOnEmptyUnknownMalformedOrArrayJSON() {
    let title = "\"swift concurrency\" on Web"
    let jsonFallbacks = [
      "{}",
      "  {  }  ",
      #"{"path":"src","limit":20}"#,
      #"{"query":""}"#,
      #"{"query":"   \n  "}"#,
      #"{"query":null}"#,
      #"{"query":true}"#,
      #"{"query":{"nested":"x"}}"#,
      #"{"keywords":[123,true]}"#,
      "{invalid json",
      #"{"query":"unclosed"#,
      "{\n  \"query\": \"big\",\n  \"extra\": \"truncated\n\u{2026}",
      "{",
      "[]",
      #"["swift","concurrency"]"#,
      #"[{"query":"truncated"#,
      "[\n  \"truncated",
    ]
    for raw in jsonFallbacks {
      let tool = makeTool(kind: .search, title: title, rawInput: raw)
      #expect(tool.stepTarget() == title, "Failed fallback for rawInput: \(raw)")
    }

    // When both rawInput and title carry no readable text, return empty string instead of `{...`.
    let emptyAll = makeTool(kind: .search, title: "", rawInput: "{}")
    #expect(emptyAll.stepTarget() == "")

    let jsonTitle = makeTool(kind: .search, title: #"{"query":"swift"}"#, rawInput: nil)
    #expect(jsonTitle.stepTarget() == "swift")

    let emptyJsonTitle = makeTool(kind: .search, title: "{}", rawInput: nil)
    #expect(emptyJsonTitle.stepTarget() == "")

    let truncatedJsonTitle = makeTool(kind: .search, title: #"{"query":"cut"#, rawInput: nil)
    #expect(truncatedJsonTitle.stepTarget() == "")
  }

  @Test func searchPreservesValidNonJSONRawInput() {
    let plain = makeTool(kind: .search, title: "Search for formatRow", rawInput: "formatRow")
    #expect(plain.stepTarget() == "formatRow")

    let regexBracket = makeTool(kind: .search, title: "Search", rawInput: #"[a-z]+\d+"#)
    #expect(regexBracket.stepTarget() == #"[a-z]+\d+"#)

    let quoteClass = makeTool(kind: .search, title: "Search", rawInput: #"["']"#)
    #expect(quoteClass.stepTarget() == #"["']"#)

    let logTag = makeTool(kind: .search, title: "Search", rawInput: "[Error] timeout")
    #expect(logTag.stepTarget() == "[Error] timeout")

    let literalNull = makeTool(kind: .search, title: "Search", rawInput: "null")
    #expect(literalNull.stepTarget() == "null")
  }

  @Test func fetchAndThinkParseJSONAndFallbackCleanly() {
    let fetchJSON = makeTool(
      kind: .fetch,
      title: "Fetch docs",
      rawInput: #"{"url":"https://docs.swift.org/swift-book","prompt":"Summarize actors"}"#
    )
    #expect(fetchJSON.stepTarget() == "https://docs.swift.org/swift-book")
    #expect(fetchJSON.semanticSubject == "https://docs.swift.org/swift-book")

    let fetchPretty = makeTool(
      kind: .fetch,
      title: "Fetch docs",
      rawInput: "{\n  \"URL\": \"https://example.com/a?x=1\"\n}"
    )
    #expect(fetchPretty.stepTarget() == "https://example.com/a?x=1")

    let fetchPlain = makeTool(
      kind: .fetch,
      title: "Fetch",
      rawInput: "https://example.com/plain"
    )
    #expect(fetchPlain.stepTarget() == "https://example.com/plain")

    let fetchEmptyJSON = makeTool(kind: .fetch, title: "Fetch example.com", rawInput: "{}")
    #expect(fetchEmptyJSON.stepTarget() == "Fetch example.com")

    let fetchMalformed = makeTool(kind: .fetch, title: "Fetch example.com", rawInput: #"{"url":"https://"#)
    #expect(fetchMalformed.stepTarget() == "Fetch example.com")

    let thinkJSON = makeTool(
      kind: .think,
      title: "Think",
      rawInput: #"{"thought":"Check retry backoff"}"#
    )
    #expect(thinkJSON.stepTarget() == "Check retry backoff")

    let thinkMalformed = makeTool(kind: .think, title: "Analyze options", rawInput: "{bad")
    #expect(thinkMalformed.stepTarget() == "Analyze options")
  }

  @Test func executePreservesCommandsAndHandlesJSONOrTitleFallback() {
    let plain = makeTool(kind: .execute, title: "Run pnpm test", rawInput: "pnpm test --filter report")
    #expect(plain.stepTarget() == "pnpm test --filter report")

    let multiline = makeTool(kind: .execute, title: "Run", rawInput: "git status\n  git diff")
    #expect(multiline.stepTarget() == "git status git diff")

    let innerSpaces = makeTool(kind: .execute, title: "Run", rawInput: "echo a  b")
    #expect(innerSpaces.stepTarget() == "echo a  b")

    let inlineJSON = makeTool(kind: .execute, title: "Run", rawInput: #"echo '{"a":1}'"#)
    #expect(inlineJSON.stepTarget() == #"echo '{"a":1}'"#)

    let braceGroup = makeTool(kind: .execute, title: "Run", rawInput: "{ echo a; echo b; }")
    #expect(braceGroup.stepTarget() == "{ echo a; echo b; }")

    let jsonCommand = makeTool(kind: .execute, title: "Run", rawInput: #"{"command":"pnpm test"}"#)
    #expect(jsonCommand.stepTarget() == "pnpm test")

    let jsonCmd = makeTool(kind: .execute, title: "Run", rawInput: #"{"cmd":"ls -la"}"#)
    #expect(jsonCmd.stepTarget() == "ls -la")

    let jsonCommandArray = makeTool(kind: .execute, title: "Run", rawInput: #"{"command":["git","status","-s"]}"#)
    #expect(jsonCommandArray.stepTarget() == "git status -s")

    let emptyJSON = makeTool(kind: .execute, title: "Run pnpm test", rawInput: "{}")
    #expect(emptyJSON.stepTarget() == "pnpm test")

    let nilInput = makeTool(kind: .execute, title: "run   git status", rawInput: nil)
    #expect(nilInput.stepTarget() == "git status")

    let runningTitle = makeTool(kind: .execute, title: "Running tests", rawInput: nil)
    #expect(runningTitle.stepTarget() == "Running tests")
  }

  @Test func fileAndOtherKindsRemainUnaffected() {
    let readWithPath = makeTool(
      kind: .read,
      title: "Read ToolNames.swift",
      rawInput: #"{"file_path":"/other/ignored.swift"}"#,
      locations: [ToolEntry.Location(path: "/workspace/ios/Kettu/Session/ToolNames.swift", line: nil)]
    )
    #expect(readWithPath.stepTarget(verb: "Read") == "ToolNames.swift")

    let readRedundantTitle = makeTool(kind: .read, title: "Read File", rawInput: #"{"path":"a.swift"}"#)
    #expect(readRedundantTitle.stepTarget(verb: "Read") == "")

    let editDescriptiveTitle = makeTool(kind: .edit, title: "package.json", rawInput: #"{"path":"package.json"}"#)
    #expect(editDescriptiveTitle.stepTarget(verb: "Edit") == "package.json")

    let otherWithJSON = makeTool(kind: .other, title: "Inspect graph", rawInput: #"{"depth":3}"#)
    #expect(otherWithJSON.stepTarget() == "")
    #expect(otherWithJSON.semanticSubject == "Inspect graph")

    let switchMode = makeTool(kind: .switchMode, title: "Plan", rawInput: #"{"mode":"plan"}"#)
    #expect(switchMode.stepTarget() == "")
  }
}
