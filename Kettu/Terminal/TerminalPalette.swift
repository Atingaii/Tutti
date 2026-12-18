import KettuTerminal
import SwiftUI
import UIKit

/// The terminal's colors: resolves active theme terminal and ANSI tokens when present,
/// falling back to Kettu's built-in dark ANSI palette on a near-black ground.
enum TerminalPalette {
  /// Black, red, green, yellow, blue, magenta, cyan, white, then their bright forms.
  private static let darkANSI: [UInt32] = [
    0x3A3A3A, 0xF07167, 0x5BB98A, 0xD9A441, 0x7FA8E8, 0xD88BD0, 0x6CC0D2, 0xD4D4D4,
    0x6B6B6B, 0xF4948C, 0x7FCCA4, 0xE5BD6A, 0x9FBFF0, 0xE3A9DD, 0x90D2E0, 0xECECEC,
  ]

  private static let ansiTokens: [String] = [
    "ansi-black", "ansi-red", "ansi-green", "ansi-yellow",
    "ansi-blue", "ansi-magenta", "ansi-cyan", "ansi-white",
    "ansi-bright-black", "ansi-bright-red", "ansi-bright-green", "ansi-bright-yellow",
    "ansi-bright-blue", "ansi-bright-magenta", "ansi-bright-cyan", "ansi-bright-white",
  ]

  /// The selection: theme terminal-selection or info blue, see-through.
  static let selection = Color(themeTokens: ["terminal-selection"], light: 0x7FA8E8, dark: 0x7FA8E8)
  static let selectionOpacity = 0.28

  /// The terminal's page and its text.
  static let ground = Color(themeTokens: ["terminal-background"], light: 0x111214, dark: 0x111214)
  static let text = Color(themeTokens: ["terminal-foreground"], light: 0xD7DAE0, dark: 0xD7DAE0)
  /// Over the output while the terminal is locked.
  static let lockVeil = Color(light: 0xFFFFFF, 0.30, dark: 0x000000, 0.30)

  /// Puts the active theme's terminal colors on a terminal for its current appearance.
  static func apply(to view: TerminalView) {
    let isDark = view.traitCollection.userInterfaceStyle == .dark
    let protected = view.traitCollection[KettuProtectedSurfaceTrait.self]

    let ansi: [SwiftTerm.Color] = zip(ansiTokens, darkANSI).map { token, fallbackHex in
      if !protected, let rgba = PaletteThemeOverrides.shared.override(for: [token], dark: isDark) {
        return terminalColor(rgba)
      }
      return terminalColor(fallbackHex)
    }
    view.installColors(ansi)

    let background: UIColor
    if !protected, let rgba = PaletteThemeOverrides.shared.override(for: ["terminal-background"], dark: isDark) {
      background = rgba.uiColor
    } else {
      background = UIColor(hex: 0x111214)
    }
    let foreground: UIColor
    if !protected, let rgba = PaletteThemeOverrides.shared.override(for: ["terminal-foreground"], dark: isDark) {
      foreground = rgba.uiColor
    } else {
      foreground = UIColor(hex: 0xD7DAE0)
    }
    let cursor: UIColor
    if !protected, let rgba = PaletteThemeOverrides.shared.override(for: ["terminal-cursor"], dark: isDark) {
      cursor = rgba.uiColor
    } else {
      cursor = UIColor(Palette.fox)
    }
    let sel: UIColor
    if !protected, let rgba = PaletteThemeOverrides.shared.override(for: ["terminal-selection"], dark: isDark) {
      sel = rgba.a < 0.99 ? rgba.uiColor : rgba.withAlpha(selectionOpacity)
    } else {
      sel = UIColor(hex: 0x7FA8E8).withAlphaComponent(selectionOpacity)
    }

    view.nativeBackgroundColor = background
    view.backgroundColor = background
    view.nativeForegroundColor = foreground
    view.caretColor = cursor
    view.caretTextColor = .white
    view.selectedTextBackgroundColor = sel
  }

  private static func terminalColor(_ hex: UInt32) -> SwiftTerm.Color {
    // SwiftTerm takes 16-bit channels.
    SwiftTerm.Color(
      red: UInt16((hex >> 16) & 0xFF) * 257,
      green: UInt16((hex >> 8) & 0xFF) * 257,
      blue: UInt16(hex & 0xFF) * 257)
  }

  private static func terminalColor(_ rgba: PaletteThemeOverrides.RGBA) -> SwiftTerm.Color {
    SwiftTerm.Color(
      red: UInt16((min(1, max(0, rgba.r)) * 65535.0).rounded()),
      green: UInt16((min(1, max(0, rgba.g)) * 65535.0).rounded()),
      blue: UInt16((min(1, max(0, rgba.b)) * 65535.0).rounded()))
  }
}
