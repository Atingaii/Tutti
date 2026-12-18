import CoreGraphics
import CoreText
import Foundation

/// Attaches the bundled Symbols Nerd Font Mono (`SymbolsNFM`) to a terminal font's CoreText
/// cascade list without altering the primary font's metrics or standard script fallbacks.
public enum TerminalFontFallback: Sendable {
  /// Verified PostScript name of `SymbolsNerdFontMono-Regular.ttf` (Nerd Fonts v3.5.1).
  public static let nerdFontPostScriptName = "SymbolsNFM"

  /// Unicode ranges routed to Symbols Nerd Font Mono: Nerd Font Private Use Area blocks
  /// (BMP PUA + Supplementary PUA-A) plus IEC Power Symbols and Powerline angle ornaments.
  /// Scoping the cascade descriptor avoids intercepting Emoji or standard symbols such as
  /// U+26A1 or U+2665 when italic/bold variants fall back.
  public static let nerdFontCharacterSet: CharacterSet = {
    var set = CharacterSet()
    if let start = Unicode.Scalar(0x23FB), let end = Unicode.Scalar(0x23FE) {
      set.insert(charactersIn: start...end)
    }
    if let start = Unicode.Scalar(0x276C), let end = Unicode.Scalar(0x2771) {
      set.insert(charactersIn: start...end)
    }
    if let scalar = Unicode.Scalar(0x2B58) {
      set.insert(scalar)
    }
    if let start = Unicode.Scalar(0xE000), let end = Unicode.Scalar(0xF8FF) {
      set.insert(charactersIn: start...end)
    }
    if let start = Unicode.Scalar(0xF0000), let end = Unicode.Scalar(0xF1FFF) {
      set.insert(charactersIn: start...end)
    }
    return set
  }()

  /// Returns a `CTFont` backed by the same `CGFont` and metrics as `font`, with `postScriptName`
  /// placed ahead of the default cascade list for `nerdFontCharacterSet`.
  ///
  /// Wrapping through `CTFontCopyGraphicsFont` avoids Apple's system-UI font PUA restriction
  /// (`.AppleSystemUIFontMonospaced-*` otherwise resolves BMP PUA codepoints to `LastResort`
  /// instead of consulting custom cascade lists) while keeping primary metrics identical.
  /// Returns `font` unchanged if `postScriptName` is not registered in the current process.
  public static func addingNerdFontFallback(
    to font: CTFont,
    postScriptName: String = nerdFontPostScriptName
  ) -> CTFont {
    let probe = CTFontDescriptorCreateWithNameAndSize(postScriptName as CFString, 0)
    let mandatory = NSSet(object: kCTFontNameAttribute) as CFSet
    guard CTFontDescriptorCreateMatchingFontDescriptor(probe, mandatory) != nil else {
      return font
    }

    let nerdDescriptor = CTFontDescriptorCreateWithAttributes(
      [
        kCTFontNameAttribute: postScriptName,
        kCTFontCharacterSetAttribute: nerdFontCharacterSet as CFCharacterSet,
      ] as CFDictionary)
    let defaultCascade = (CTFontCopyDefaultCascadeListForLanguages(font, nil) as? [CTFontDescriptor]) ?? []
    let cascadeDescriptor = CTFontDescriptorCreateWithAttributes(
      [
        kCTFontCascadeListAttribute: [nerdDescriptor] + defaultCascade
      ] as CFDictionary)

    let cgFont = CTFontCopyGraphicsFont(font, nil)
    var matrix = CTFontGetMatrix(font)
    return CTFontCreateWithGraphicsFont(cgFont, CTFontGetSize(font), &matrix, cascadeDescriptor)
  }
}
