import CoreText
import Foundation
import KettuKit
import Testing

#if canImport(AppKit)
  import AppKit
#endif

@Suite("TerminalFontFallback")
struct TerminalFontFallbackTests {
  private static func bundledNerdFontURL() -> URL {
    // Packages/KettuKit/Tests/KettuKitTests/TerminalFontFallbackTests.swift -> repo root
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Kettu/Resources/Fonts/SymbolsNerdFontMono-Regular.ttf")
  }

  private static func registerBundledNerdFont() throws -> URL {
    let url = bundledNerdFontURL()
    #expect(FileManager.default.fileExists(atPath: url.path))
    CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    return url
  }

  private static func resolvedPostScriptNames(for text: String, font: CTFont) -> [(String, String)] {
    let attr = NSAttributedString(
      string: text,
      attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    let line = CTLineCreateWithAttributedString(attr)
    let runs = (CTLineGetGlyphRuns(line) as? [CTRun]) ?? []
    return runs.map { run in
      let attrs = CTRunGetAttributes(run) as NSDictionary
      let runFont = attrs[kCTFontAttributeName as NSString] as! CTFont
      let range = CTRunGetStringRange(run)
      let substring = (text as NSString).substring(with: NSRange(location: range.location, length: range.length))
      return (substring, CTFontCopyPostScriptName(runFont) as String)
    }
  }

  @Test func bundledFontMatchesExpectedPostScriptNameAndCascadesNerdFontGlyphs() throws {
    let url = try Self.registerBundledNerdFont()
    let descriptors = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
    #expect(descriptors.count == 1)
    let loaded = CTFontCreateWithFontDescriptor(descriptors[0], 12, nil)
    #expect((CTFontCopyPostScriptName(loaded) as String) == TerminalFontFallback.nerdFontPostScriptName)

    #if canImport(AppKit)
      let base = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) as CTFont
      let bold = NSFont(descriptor: (base as NSFont).fontDescriptor.withSymbolicTraits(.bold), size: 0)! as CTFont
      let italic = NSFont(descriptor: (base as NSFont).fontDescriptor.withSymbolicTraits(.italic), size: 0)! as CTFont

      for variant in [base, bold, italic] {
        let cascaded = TerminalFontFallback.addingNerdFontFallback(to: variant)

        // Primary monospace metrics must stay identical to avoid terminal grid drift.
        #expect(CTFontGetAscent(cascaded) == CTFontGetAscent(variant))
        #expect(CTFontGetDescent(cascaded) == CTFontGetDescent(variant))
        #expect(CTFontGetLeading(cascaded) == CTFontGetLeading(variant))

        var wChar: UniChar = 0x57
        var gOrig: CGGlyph = 0
        var gCasc: CGGlyph = 0
        #expect(CTFontGetGlyphsForCharacters(variant, &wChar, &gOrig, 1))
        #expect(CTFontGetGlyphsForCharacters(cascaded, &wChar, &gCasc, 1))
        var advOrig = CGSize.zero
        var advCasc = CGSize.zero
        CTFontGetAdvancesForGlyphs(variant, .horizontal, &gOrig, &advOrig, 1)
        CTFontGetAdvancesForGlyphs(cascaded, .horizontal, &gCasc, &advCasc, 1)
        #expect(advCasc.width == advOrig.width)

        // All Nerd Font blocks (BMP PUA, Powerline, Material Design supplementary PUA-A, IEC power)
        // must resolve to SymbolsNFM rather than LastResort or STIXTwoMath.
        let nerdSamples = [
          "\u{E000}", "\u{E0A0}", "\u{E0B0}", "\u{E200}", "\u{E300}",
          "\u{E62B}", "\u{E725}", "\u{EA85}", "\u{ED00}", "\u{F07B}",
          "\u{F09B}", "\u{F302}", "\u{F489}", "\u{F024B}", "\u{23FB}",
        ]
        for sample in nerdSamples {
          let runs = Self.resolvedPostScriptNames(for: sample, font: cascaded)
          #expect(runs.count == 1)
          #expect(runs[0].1 == TerminalFontFallback.nerdFontPostScriptName)
        }

        // Standard ASCII, CJK, and Emoji must not be hijacked by SymbolsNFM.
        for standardSample in ["A", "中", "🚀", "⚡", "♥"] {
          let runs = Self.resolvedPostScriptNames(for: standardSample, font: cascaded)
          #expect(!runs.isEmpty)
          #expect(runs.allSatisfy { $0.1 != TerminalFontFallback.nerdFontPostScriptName })
        }
      }
    #endif
  }

  @Test func missingFallbackFontReturnsOriginalFontUnchanged() {
    #if canImport(AppKit)
      let base = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) as CTFont
      let result = TerminalFontFallback.addingNerdFontFallback(to: base, postScriptName: "NonExistentNerdFont")
      #expect((CTFontCopyPostScriptName(result) as String) == (CTFontCopyPostScriptName(base) as String))
      #expect(CTFontGetSize(result) == CTFontGetSize(base))
    #endif
  }
}
