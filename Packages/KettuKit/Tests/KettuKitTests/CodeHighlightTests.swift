import KettuHighlight
import Testing

@Suite("Syntax highlighting language resolution")
struct CodeHighlightTests {
  @Test("Resolves ArkTS (.ets, .d.ets) paths and fence aliases to TypeScript")
  func arkTSLanguageResolution() {
    #expect(CodeLanguage(path: "entry/src/main/ets/pages/Index.ets") == .typescript)
    #expect(CodeLanguage(path: "entry/src/main/ets/types/api.d.ets") == .typescript)
    #expect(CodeLanguage(path: "entry/src/main/ets/pages/INDEX.ETS") == .typescript)
    #expect(CodeLanguage(path: "entry/src/main/ets/types/API.D.ETS") == .typescript)
    #expect(CodeLanguage(path: ".ets") == nil)
    #expect(CodeLanguage(path: "ets") == nil)
    #expect(CodeLanguage(path: "Index.ets.bak") == nil)
    #expect(CodeLanguage(path: "Index.arkts") == nil)

    #expect(CodeLanguage(fenceLanguage: "ets") == .typescript)
    #expect(CodeLanguage(fenceLanguage: "ETS") == .typescript)
    #expect(CodeLanguage(fenceLanguage: ".ets") == .typescript)
    #expect(CodeLanguage(fenceLanguage: "arkts") == .typescript)
    #expect(CodeLanguage(fenceLanguage: "ArkTS") == .typescript)
    #expect(CodeLanguage(fenceLanguage: "  arkts  ") == .typescript)
    #expect(CodeLanguage(fenceLanguage: ".arkts") == nil)
  }

  @Test("Highlights ArkTS source with the TypeScript grammar")
  func arkTSHighlightSpans() {
    let source = """
      @Entry
      @Component
      struct Index {
        @State private count: number = 0
      }
      """
    let spans = SyntaxHighlighter.shared.spans(in: source, language: .typescript)
    #expect(!spans.isEmpty)
  }
}
