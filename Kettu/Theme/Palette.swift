import Foundation
import SwiftUI
import UIKit

/// Custom trait bumped whenever the active iOS color theme changes so UIKit and SwiftUI resolve
/// every dynamic `Palette` color again without restarting the app.
nonisolated struct KettuThemeGenerationTrait: UITraitDefinition {
  static let defaultValue = 0
}

/// Custom trait marking trust and security surfaces (pairing, sign-in, destructive recovery)
/// so they always render with the built-in Kettu palette following color mode only.
nonisolated struct KettuProtectedSurfaceTrait: UITraitDefinition {
  static let defaultValue = false
}

private struct KettuProtectedSurfaceKey: UITraitBridgedEnvironmentKey {
  static let defaultValue = false

  static func read(from traitCollection: UITraitCollection) -> Bool {
    traitCollection[KettuProtectedSurfaceTrait.self]
  }

  static func write(to mutableTraits: inout UIMutableTraits, value: Bool) {
    mutableTraits[KettuProtectedSurfaceTrait.self] = value
  }
}

extension EnvironmentValues {
  var kettuProtectedSurface: Bool {
    get { self[KettuProtectedSurfaceKey.self] }
    set { self[KettuProtectedSurfaceKey.self] = newValue }
  }
}

extension View {
  /// Marks a trust or security surface so theme colors, radii, and backgrounds are bypassed.
  func kettuProtectedSurface(_ active: Bool = true) -> some View {
    environment(\.kettuProtectedSurface, active)
  }
}

/// Thread-safe storage for active theme color and radius overrides loaded from `UserDefaults.standard`.
/// Kept inside `Palette.swift` with zero app-only dependencies so extension targets
/// (`KettuWidgets`, `KettuShare`, `KettuNotifications`) compile cleanly alongside the main app.
nonisolated final class PaletteThemeOverrides: @unchecked Sendable {
  struct RGBA: Codable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    var uiColor: UIColor {
      UIColor(red: r, green: g, blue: b, alpha: a)
    }

    func withAlpha(_ alpha: Double) -> UIColor {
      UIColor(red: r, green: g, blue: b, alpha: alpha)
    }
  }

  struct Radii: Codable, Hashable, Sendable {
    static let builtIn = Radii(
      hasCustomRadius: false,
      card: 18,
      banner: 14,
      control: 12,
      pill: 7,
      codeBlock: 12,
      composerCard: 18,
      composerTray: 26,
      messageUser: 18,
      tile: 11,
      modal: 18)

    var hasCustomRadius: Bool
    var card: CGFloat
    var banner: CGFloat
    var control: CGFloat
    var pill: CGFloat
    var codeBlock: CGFloat
    var composerCard: CGFloat
    var composerTray: CGFloat
    var messageUser: CGFloat
    var tile: CGFloat
    var modal: CGFloat
  }

  private struct Persisted: Codable {
    var light: [String: RGBA]
    var dark: [String: RGBA]
    var lightRadii: Radii?
    var darkRadii: Radii?
  }

  static let storageKey = "kettu.theme.paletteOverrides.v1"
  static let shared = PaletteThemeOverrides()

  private let lock = NSLock()
  private var light: [String: RGBA] = [:]
  private var dark: [String: RGBA] = [:]
  private var lightRadii: Radii = .builtIn
  private var darkRadii: Radii = .builtIn

  private init() {
    if let data = UserDefaults.standard.data(forKey: Self.storageKey),
      let persisted = try? JSONDecoder().decode(Persisted.self, from: data)
    {
      light = persisted.light
      dark = persisted.dark
      lightRadii = persisted.lightRadii ?? .builtIn
      darkRadii = persisted.darkRadii ?? .builtIn
    }
  }

  func set(
    light: [String: RGBA],
    dark: [String: RGBA],
    lightRadii: Radii = .builtIn,
    darkRadii: Radii = .builtIn
  ) {
    lock.lock()
    self.light = light
    self.dark = dark
    self.lightRadii = lightRadii
    self.darkRadii = darkRadii
    lock.unlock()
    if light.isEmpty && dark.isEmpty && !lightRadii.hasCustomRadius && !darkRadii.hasCustomRadius {
      UserDefaults.standard.removeObject(forKey: Self.storageKey)
    } else if let data = try? JSONEncoder().encode(
      Persisted(light: light, dark: dark, lightRadii: lightRadii, darkRadii: darkRadii))
    {
      UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
  }

  func clear() {
    set(light: [:], dark: [:], lightRadii: .builtIn, darkRadii: .builtIn)
  }

  func override(for keys: [String], dark isDark: Bool) -> RGBA? {
    lock.lock()
    defer { lock.unlock() }
    let map = isDark ? dark : light
    guard !map.isEmpty else { return nil }
    for key in keys {
      if let hit = map[key] { return hit }
    }
    return nil
  }

  func radii(dark isDark: Bool) -> Radii {
    lock.lock()
    defer { lock.unlock() }
    return isDark ? darkRadii : lightRadii
  }
}

/// Kettu's colors, light and dark: the desktop renderer's tokens, as the 2026-11 hi-fi kit
/// (`kit.css`) lists them. Each name says which token it is; nothing else in the app defines a
/// color the kit has a token for. Colors carry meaning: fox orange is an agent working or waiting,
/// blue the controls and the primary action, green done, amber the user's own step and limits at
/// 70%, red failures and destruction, violet Auto; everything else is ink and gray.
/// When a non-default theme is active on this iPhone, each token dynamically resolves its theme
/// override first and falls back to the exact built-in Kettu light/dark value.
enum Palette {
  nonisolated static func applyThemeOverrides(
    light: [String: PaletteThemeOverrides.RGBA],
    dark: [String: PaletteThemeOverrides.RGBA],
    lightRadii: PaletteThemeOverrides.Radii = .builtIn,
    darkRadii: PaletteThemeOverrides.Radii = .builtIn
  ) {
    PaletteThemeOverrides.shared.set(
      light: light, dark: dark, lightRadii: lightRadii, darkRadii: darkRadii)
  }

  nonisolated static func clearThemeOverrides() {
    PaletteThemeOverrides.shared.clear()
  }

  nonisolated static func radii(dark: Bool = false, protected: Bool = false) -> PaletteThemeOverrides.Radii {
    protected ? .builtIn : PaletteThemeOverrides.shared.radii(dark: dark)
  }

  // MARK: Grounds

  /// `--bg-app`: the neutral white page of Home, a session and every list.
  static let app = Color(token: "bg-app", light: 0xFFFFFF, dark: 0x141416)
  /// `--bg-desk`: the gray page behind white groups, such as Settings.
  static let desk = Color(tokens: ["bg-sidebar", "bg-subtle"], light: 0xF6F6F7, dark: 0x0E0E10)
  /// `--bg-surface`: cards, groups, menus' rows and the composer's field.
  static let card = Color(token: "bg-surface", light: 0xFFFFFF, dark: 0x212124)
  /// `--bg-subtle`: the sunk ground of a chip, a segmented track or a quiet button.
  static let subtle = Color(token: "bg-subtle", light: 0xF4F4F5, dark: 0x2A2A2D)
  /// `--bg-raised`: what lifts off a sunk ground, such as the chosen segment.
  static let raised = Color(tokens: ["bg-raised", "bg-surface"], light: 0xFFFFFF, dark: 0x333336)
  /// `--bg-hover`: a row while it is pressed.
  static let hover = Color(token: "bg-hover", light: 0x000000, 0.04, dark: 0xFFFFFF, 0.06)
  /// `--bg-selected`: a chosen row or tab.
  static let selected = Color(token: "bg-selected", light: 0x000000, 0.06, dark: 0xFFFFFF, 0.09)
  /// `--bg-code-block`: a code block, command bar, and sunken summary container.
  static let codeBlock = Color(token: "bg-code-block", light: 0xF5F5F7, dark: 0x1B1B1F)
  /// Subtle inner ring for sunken code blocks in dark mode; clear in light mode.
  static let codeBlockRing = Color(light: 0x000000, 0.0, dark: 0xFFFFFF, 0.05)
  /// Soft light paper backdrop for dark-ink SVGs in dark mode; clear in light mode.
  static let svgPaper = Color(light: 0x000000, 0.0, dark: 0xECECEF, 1.0)
  /// Muted control icon color on top of `svgPaper`.
  static let svgPaperMuted = Color(light: 0x000000, 0.52, dark: 0x5C5C63, 1.0)
  /// `--paper`: a plan or a document under review.
  static let planPaper = Color(token: "bg-surface", light: 0xFBFAF7, dark: 0x1B1B1D)
  /// `--tray-fill`: the composer's gray tray.
  static let tray = Color(tokens: ["composer-tray-bg", "bg-sidebar", "bg-subtle"], light: 0xF4F4F4, dark: 0x1D1D20)
  /// `--composer-card`: the composer's white card on its tray.
  static let composerCard = Color(tokens: ["composer-bg", "bg-surface"], light: 0xFFFFFF, dark: 0x1B1B1E)
  /// `--message-user-bg`: user message bubble fill.
  static let messageUserBg = Color(
    tokens: ["message-user-bg", "bg-hover"], light: 0x000000, 0.04, dark: 0xFFFFFF, 0.06)
  /// `--link`: hyperlink accent color.
  static let link = Color(tokens: ["link", "control-on", "attention"], light: 0x0060E2, dark: 0x5B9AFF)
  /// `--composer-queue`: the front card of the queued prompt stack tucked behind the composer.
  static let queueFront = Color(tokens: ["queue-back", "bg-subtle"], light: 0xF5F5F5, dark: 0x222226)
  /// Lifted surface for the focused card in an expanded queue stack.
  static let queueFocused = Color(tokens: ["bg-raised", "bg-surface"], light: 0xFFFFFF, dark: 0x28282D)
  /// `--scrim`: behind a sheet or an alert.
  static let scrim = Color(token: "scrim", light: 0x10161E, 0.32, dark: 0x000000, 0.52)

  // MARK: Text and lines

  /// `--text-primary`.
  nonisolated static let ink = Color(token: "text-primary", light: 0x1F1F1F, dark: 0xE9E9EA)
  /// `--text-secondary`.
  static let ink2 = Color(token: "text-secondary", light: 0x5C5C5C, dark: 0xABABAD)
  /// `--text-tertiary`: facts, notes and section titles.
  static let ink3 = Color(token: "text-tertiary", light: 0x6E6E6E, dark: 0x98989B)
  /// `--text-faint`: placeholders, chevrons and the quietest text.
  static let faint = Color(token: "text-placeholder", light: 0x9A9A9A, dark: 0x77777A)
  /// `--text-disabled`.
  static let disabled = Color(token: "text-disabled", light: 0xB0B0B0, dark: 0x5E5E62)
  /// `--icon-default`: a line icon at rest.
  static let iconInk = Color(token: "icon-default", light: 0x636363, dark: 0xA5A5A7)
  /// `--thread-prose`: an agent's reply, a shade softer than the interface's ink.
  static let prose = Color(token: "text-primary", light: 0x000000, 0.80, dark: 0xFFFFFF, 0.84)
  /// `--thread-ink`: a reply's headings and bold words.
  static let threadInk = Color(token: "text-primary", light: 0x000000, 0.88, dark: 0xFFFFFF, 0.90)
  /// `--thread-text`: a folded run of work and its steps.
  static let threadText = Color(token: "text-secondary", light: 0x000000, 0.64, dark: 0xFFFFFF, 0.66)
  /// `--thread-muted`: events and status lines in the thread.
  static let threadMuted = Color(token: "text-tertiary", light: 0x000000, 0.52, dark: 0xFFFFFF, 0.54)
  /// `--thread-faint`: times and the quietest marks in the thread.
  static let threadFaint = Color(token: "text-placeholder", light: 0x000000, 0.42, dark: 0xFFFFFF, 0.42)
  /// `--thread-rail`: the opened timeline's track and dots.
  static let threadRail = Color(light: 0x7FAFEF, dark: 0x3F6FB8)
  /// `--border-default`: hairlines, separators and a card's edge.
  static let line = Color(token: "border-default", light: 0x000000, 0.10, dark: 0xFFFFFF, 0.12)
  /// `--border-subtle`.
  static let lineSubtle = Color(token: "border-subtle", light: 0x000000, 0.06, dark: 0xFFFFFF, 0.08)
  /// `--border-strong`: a radio's ring, the tree's lines, a tag's outline.
  static let lineStrong = Color(token: "border-strong", light: 0x000000, 0.16, dark: 0xFFFFFF, 0.18)
  /// `--folder`: the desktop's blue folder mark.
  static let folder = Color(light: 0x47A5F5, dark: 0x4AA3F0)
  /// `--project-icon-*`: theme-adapted preset colors for custom built-in project icons.
  static let projectIconRed = Color(light: 0xCF4237, dark: 0xF07B72)
  static let projectIconOrange = Color(light: 0xD45E16, dark: 0xF5904C)
  static let projectIconYellow = Color(light: 0xB07908, dark: 0xE6B84C)
  static let projectIconGreen = Color(light: 0x2A854E, dark: 0x5CC185)
  static let projectIconBlue = Color(light: 0x246FD1, dark: 0x68A6F8)
  static let projectIconPurple = Color(light: 0x7A56C4, dark: 0xA98BE8)
  static let projectIconPink = Color(light: 0xC44474, dark: 0xEB7CA4)
  static let projectIconSlate = Color(light: 0x626D7C, dark: 0x9AA4B2)
  /// Selected text in a reply.
  static let selection = Color(token: "selection", light: 0x0060E2, 0.18, dark: 0x5B9AFF, 0.30)
  /// `--mark`: a search's words marked in a result.
  static let searchMark = Color(token: "mark", light: 0xFACC15, 0.45, dark: 0xFACC15, 0.30)

  // MARK: Ink fill, the one dark control

  /// `--ink-fill`: Stop in the composer and first-run Continue, nothing else.
  static let inkFill = Color(token: "text-primary", light: 0x1B1C1F, dark: 0xECECEE)
  /// `--on-fill`: text and marks on the ink fill.
  static let onFill = Color(tokens: ["primary-foreground", "bg-surface"], light: 0xFFFFFF, dark: 0x141416)
  /// `--toast`, `--toast-fg`.
  static let toast = Color(token: "toast", light: 0x161C24, dark: 0x2B2B2F)
  static let toastInk = Color(token: "toast-foreground", light: 0xE9EDF2, dark: 0xE9EDF2)

  // MARK: Controls, blue

  /// `--control-on`: a chosen radio or checkbox, the unread dot, the plan step at work.
  static let control = Color(tokens: ["control-on", "attention"], light: 0x0060E2, dark: 0x5B9AFF)
  /// `--control-on-tint`: the ground of a chosen option.
  static let controlTint = Color(
    tintedToken: ["control-on", "attention"], lightAlpha: 0.10, darkAlpha: 0.16,
    light: 0x0060E2, 0.07, dark: 0x5B9AFF, 0.11)
  /// `--primary-bg`, `--primary-fg`: the primary button's blue tint and its text.
  static let primaryBg = Color(
    tintedToken: ["control-on", "attention"], lightAlpha: 0.12, darkAlpha: 0.20,
    light: 0x0060E2, 0.09, dark: 0x5B9AFF, 0.16)
  static let primaryInk = Color(tokens: ["control-on", "attention"], light: 0x0A59CC, dark: 0xA3C6FF)
  /// `--switch-on`, `--track`: the switch.
  static let switchOn = Color(tokens: ["switch-on", "control-on", "attention"], light: 0x3C85E9, dark: 0x4D8DFF)
  static let track = Color(tokens: ["track", "border-default"], light: 0xD5DAE1, dark: 0x3A424D)

  // MARK: Attention, fox orange

  /// `--fox`: graphics only, such as the running dots.
  static let fox = Color(hex: 0xF2581B)
  /// `--attention`: waiting text and tags.
  static let att = Color(token: "attention", light: 0xC2410C, dark: 0xFB8A55)
  /// `--attention-dot`: the waiting dot and the count badge.
  static let attDot = Color(tokens: ["attention-dot", "attention"], light: 0xFA5615, dark: 0xFA6E28)
  /// `--attention-tint`.
  static let attTint = Color(
    tintedToken: ["attention"], lightAlpha: 0.10, darkAlpha: 0.16,
    light: 0xFFF4EE, 1, dark: 0x2E211B, 1)
  /// The ring of a card or a dock that waits for the user.
  static let attRing = Color(
    tintedToken: ["attention-dot", "attention"], lightAlpha: 0.30, darkAlpha: 0.34,
    light: 0xFA5615, 0.30, dark: 0xFA6E28, 0.34)

  // MARK: States

  /// `--success`, `--success-strong`, `--success-tint`, `--success-edge`: done and allowed.
  static let success = Color(token: "success", light: 0x2E7550, dark: 0x6FBF8F)
  static let ok = Color(token: "success", light: 0x22A06B, dark: 0x3FBF86)
  static let successTint = Color(token: "success-tint", light: 0xEAF1ED, dark: 0x1C2B25)
  static let successEdge = Color(
    tintedToken: ["success"], lightAlpha: 0.22, darkAlpha: 0.26,
    light: 0x2E7550, 0.22, dark: 0x6FBF8F, 0.26)
  /// `.dot.ok`: a computer that is online.
  static let online = Color(token: "success", light: 0x2FB26A, dark: 0x2FB26A)
  /// `--warning`, `--warning-tint`: the user's own step and warnings.
  static let warning = Color(token: "warning", light: 0x936600, dark: 0xD9B463)
  static let warningTint = Color(token: "warning-tint", light: 0xF9F4E6, dark: 0x2D281C)
  /// `--danger`, `--danger-strong`, `--danger-tint`, `--danger-border`: failures and destruction;
  /// the strong red for marks, Stop and destructive rows.
  static let danger = Color(token: "danger", light: 0xAC3B2D, dark: 0xEA8A7D)
  static let dangerStrong = Color(token: "danger", light: 0xDC3F3A, dark: 0xE5605A)
  static let dangerTint = Color(token: "danger-tint", light: 0xFAF3F2, dark: 0x2D2022)
  static let dangerBorder = Color(token: "danger-border", light: 0xF0DCD9, dark: 0x4A3034)
  /// `--violet`, `--violet-tint`: Auto, picked when a step starts.
  static let violet = Color(light: 0x7A5CC0, dark: 0xA78DF0)
  static let violetTint = Color(light: 0xF2EEFA, dark: 0x29243A)
  /// `--merged`, `--merged-tint`.
  static let merged = Color(token: "merged", light: 0x6F4C8E, dark: 0xB798D4)
  static let mergedTint = Color(
    tintedToken: ["merged"], lightAlpha: 0.12, darkAlpha: 0.18,
    light: 0xF3EFF6, 1, dark: 0x2A2333, 1)
  /// `--info`, `--info-tint`: a neutral pill.
  static let info = Color(token: "info", light: 0x48525F, dark: 0xAEB6C1)
  static let infoTint = Color(token: "info-tint", light: 0xF1F2F4, dark: 0x26292E)
  /// Ultracode's word while it is on.
  static let ultra = Color(light: 0x7C3AED, dark: 0xB79CFF)

  // MARK: Code and diffs

  /// `--bg-code-inline`, `--code-inline`: inline code in a reply, a pale fox orange.
  static let codeInlineBg = Color(token: "bg-code-inline", light: 0xF2581B, 0.10, dark: 0xFF6A2B, 0.14)
  static let codeInline = Color(token: "code-inline", light: 0xA8431C, dark: 0xF2A27C)
  /// `--thread-add`, `--thread-del`: added and removed line counts.
  static let added = Color(tokens: ["code-success", "success"], light: 0x1A7F4B, dark: 0x5CC08E)
  static let removed = Color(tokens: ["code-danger", "danger"], light: 0xDC2626, dark: 0xF87171)
  /// `--diff-add`, `--diff-del`: a diff's rows; the bars at their edge are the GitHub colors.
  static let diffAdd = Color(token: "diff-add", light: 0x1A7F4B, 0.09, dark: 0x3FB978, 0.13)
  static let diffDel = Color(token: "diff-del", light: 0xCF222E, 0.07, dark: 0xF85149, 0.11)
  static let diffAddWord = Color(token: "diff-add-word", light: 0x1A7F4B, 0.22, dark: 0x3FB978, 0.28)
  static let diffDelWord = Color(token: "diff-del-word", light: 0xCF222E, 0.20, dark: 0xF85149, 0.28)
  /// GitHub's state colors: an open, merged, closed or draft pull request or issue.
  static let ghOpen = Color(light: 0x1A7F37, dark: 0x3FB950)
  static let ghMerged = Color(light: 0x8250DF, dark: 0xA371F7)
  static let ghClosed = Color(light: 0xCF222E, dark: 0xF85149)
  static let ghDraft = Color(light: 0x6E7781, dark: 0x8B949E)

  // MARK: Who is operating a surface

  /// `--pane-agent`, `--pane-asks`, `--pane-you` and their inks.
  static let paneAgent = Color(light: 0xF2581B, dark: 0xFF6A2B)
  static let paneAgentInk = Color(light: 0xB33F0E, dark: 0xFFA47A)
  static let paneAsks = Color(light: 0xA855F7, dark: 0xC084FC)
  static let paneAsksInk = Color(light: 0x7E22CE, dark: 0xE4C8FF)
  static let paneYou = Color(light: 0x0EA5E9, dark: 0x38BDF8)
  static let paneYouInk = Color(light: 0x0369A1, dark: 0xA5E0FB)

  // MARK: Usage, as on the desktop

  /// `--limit-ok`, `--limit-warn`, `--limit-bad`: a plan limit under 70% used, to 89%, and from 90%.
  static let limitOk = Color(token: "limit-ok", light: 0x2A78D6, dark: 0x3987E5)
  static let limitWarn = Color(token: "limit-warn", light: 0xE5A000, dark: 0xD4A017)
  static let limitBad = Color(token: "limit-bad", light: 0xDC3F3A, dark: 0xE5605A)
  /// A limit's figure at 70% and at 90%: the rings' colors are too light for text.
  static let planWarnText = warning
  static let planBadText = danger
  /// `--ring-track`: the unfilled part of every ring and bar.
  static let ringTrack = Color(light: 0x000000, 0.09, dark: 0xFFFFFF, 0.12)
  /// The charts' one blue.
  static let chart = Color(token: "limit-ok", light: 0x2A78D6, dark: 0x3987E5)
  /// `--tod-bar`, `--tod-peak`: the time-of-day chart's bars and its busiest hour.
  static let todBar = Color(light: 0xF8AD88, dark: 0x8F4320)
  static let todPeak = attDot
  /// `--heat-0` to `--heat-4`: the activity grid, from no use to the most.
  static let activity: [Color] = [
    Color(token: "heat-0", light: 0x141A22, 0.06, dark: 0x2A2A2D, 1), Color(light: 0xFBD9C8, dark: 0x5A2F1D),
    Color(light: 0xF8AD88, dark: 0x8F4320), Color(light: 0xF47F47, dark: 0xC9571C),
    Color(light: 0xE8540F, dark: 0xFF6A2B),
  ]
  /// `--chart-1` to `--chart-6`: the usage charts' agents, in the host's agent order.
  static let chartSeries: [Color] = [
    Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0xEB6834, dark: 0xD95926),
    Color(light: 0x1BAF7A, dark: 0x199E70), Color(light: 0xEDA100, dark: 0xC98500),
    Color(light: 0x7E8792, dark: 0x8A939E), Color(light: 0xA3AAB3, dark: 0x69727D),
  ]
  /// `--series-1` to `--series-6`: a breakdown's parts, the same in both modes.
  static let series: [Color] = [
    Color(hex: 0x2F6BFF), Color(hex: 0x8B5CF6), Color(hex: 0x14B8A6), Color(hex: 0xF59E0B), Color(hex: 0xEC4899),
    Color(hex: 0x64748B),
  ]
  /// `series` as hex, for mixing a hue with the ground, as the Marketplace's tiles do.
  static let seriesHex: [UInt32] = [0x2F6BFF, 0x8B5CF6, 0x14B8A6, 0xF59E0B, 0xEC4899, 0x64748B]
  /// `--share-1` to `--share-5`: a breakdown by model or project, the largest in the deepest fox
  /// orange; `--share-rest` its folded rest.
  static let share: [Color] = [
    Color(light: 0xC14B24, dark: 0xFA8F62), attDot, Color(light: 0xFF9370, dark: 0xAF5630),
    Color(light: 0xFFBBA3, dark: 0x7A442F), Color(light: 0xFFDACD, dark: 0x50342C),
  ]
  static let rest = Color(light: 0xBEBEBE, dark: 0x5A5A5E)
  /// `--part-*`：Token 构成五类配色（缓存读取、缓存写入、输入、输出、推理）。
  static let tokenParts: [Color] = [
    Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0x7CB6F4, dark: 0x7BB6F8),
    Color(light: 0x1BAF7A, dark: 0x22B57F), Color(light: 0xEB6834, dark: 0xEE7444),
    Color(light: 0x8B5CF6, dark: 0xA17DFF),
  ]
  /// `--chart-1` to `--chart-6` and the buffer's gray: the Context sheet's sources, in the
  /// report's order.
  static let contextSources: [Color] = chartSeries + [Color(light: 0xC5CAD1, dark: 0x4F5761)]
  /// `--usage-*`: the context pie's four levels, below 50% used, to 79%, to 94%, and from 95%.
  static let usageGreen = Color(token: "usage-green", light: 0x2B9A3F, dark: 0x4CC15A)
  static let usageBlue = Color(token: "usage-blue", light: 0x2A78D6, dark: 0x3987E5)
  static let usageOrange = Color(token: "usage-orange", light: 0xD46A00, dark: 0xF2A03D)
  static let usageRed = Color(token: "usage-red", light: 0xDC3F3A, dark: 0xE5605A)
}

// SwiftUI resolves dynamic colors off the main thread, so none of this may be main-actor isolated.
nonisolated extension Color {
  init(hex: UInt32) {
    self.init(uiColor: UIColor(hex: hex))
  }

  init(light: UInt32, dark: UInt32) {
    self.init(light: light, 1, dark: dark, 1)
  }

  /// A color with its own opacity in each mode, as the kit's `rgb(… / n%)` tokens are.
  init(light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
          ? UIColor(hex: dark).withAlphaComponent(darkOpacity) : UIColor(hex: light).withAlphaComponent(lightOpacity)
      })
  }

  fileprivate init(token: String, light: UInt32, dark: UInt32) {
    self.init(tokens: [token], light: light, 1, dark: dark, 1)
  }

  fileprivate init(tokens: [String], light: UInt32, dark: UInt32) {
    self.init(tokens: tokens, light: light, 1, dark: dark, 1)
  }

  fileprivate init(token: String, light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
    self.init(tokens: [token], light: light, lightOpacity, dark: dark, darkOpacity)
  }

  fileprivate init(tokens: [String], light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        _ = traits[KettuThemeGenerationTrait.self]
        let isDark = traits.userInterfaceStyle == .dark
        if !traits[KettuProtectedSurfaceTrait.self],
          let override = PaletteThemeOverrides.shared.override(for: tokens, dark: isDark)
        {
          return override.uiColor
        }
        return isDark
          ? UIColor(hex: dark).withAlphaComponent(darkOpacity)
          : UIColor(hex: light).withAlphaComponent(lightOpacity)
      })
  }

  /// Dynamic color resolving optional theme token overrides with exact built-in fallback.
  init(
    themeTokens tokens: [String], light: UInt32, _ lightOpacity: Double = 1,
    dark: UInt32, _ darkOpacity: Double = 1
  ) {
    self.init(tokens: tokens, light: light, lightOpacity, dark: dark, darkOpacity)
  }

  fileprivate init(
    tintedToken tokens: [String], lightAlpha: Double, darkAlpha: Double,
    light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double
  ) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        _ = traits[KettuThemeGenerationTrait.self]
        let isDark = traits.userInterfaceStyle == .dark
        if !traits[KettuProtectedSurfaceTrait.self],
          let override = PaletteThemeOverrides.shared.override(for: tokens, dark: isDark)
        {
          return override.withAlpha(isDark ? darkAlpha : lightAlpha)
        }
        return isDark
          ? UIColor(hex: dark).withAlphaComponent(darkOpacity)
          : UIColor(hex: light).withAlphaComponent(lightOpacity)
      })
  }
}

nonisolated extension UIColor {
  convenience init(hex: UInt32) {
    self.init(
      red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
