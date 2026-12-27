import KettuKit
import SwiftUI

// The composer's mode button and what it opens. The agents and models are in AgentPanel.swift.

/// A mode's icon, from its value or name: ask, accept edits, plan, auto or full access.
enum ModeIcon {
  /// The mode's icon.
  static func icon(_ value: String, name: String = "") -> ImageResource {
    let text = "\(value) \(name)".lowercased()
    if isFullAccess(value, name: name) { return .alert }
    if text.contains("plan") || text.contains("read") { return .eye }
    if text.contains("accept") { return .edit }
    if text.contains("auto") { return .shieldCheck }
    return .shield
  }

  /// A mode that never asks, which the menu draws in red and allows only after Face ID when the
  /// app lock asks for it.
  static func isFullAccess(_ value: String, name: String = "") -> Bool {
    let text = "\(value) \(name)".lowercased()
    return ["bypass", "full", "yolo", "danger"].contains { text.contains($0) }
  }

  /// The mode in a word or two for the composer's button: Ask, Accept edits, Plan, Auto or Full
  /// access; its own name for a mode only its agent has.
  static func shortLabel(_ value: String, name: String) -> String {
    let raw = value.lowercased()
    let lower = "\(value) \(name)".lowercased()
    if isFullAccess(value, name: name) { return String(localized: "Full access") }
    if lower.contains("plan") || lower.contains("read-only") || lower.contains("read only") {
      return String(localized: "Plan")
    }
    if lower.contains("accept") || lower.contains("auto-edit") || lower.contains("autoedit") {
      return String(localized: "Accept edits")
    }
    if raw == "auto" || lower == "auto" || name.lowercased() == "auto" {
      return String(localized: "Auto")
    }
    if lower.contains("ask") || raw == "default" {
      return String(localized: "Ask")
    }
    return name
  }
}

/// The mode button: its icon and short label, or the icon alone where the row needs the room.
struct ModeChipLabel: View {
  let mode: ConfigOption
  var compact = false

  var body: some View {
    let raw = mode.stringValue ?? ""
    let full = ModeIcon.isFullAccess(raw, name: mode.valueName)
    let label = ModeIcon.shortLabel(raw, name: mode.valueName)
    HStack(spacing: 5) {
      Image(icon: ModeIcon.icon(raw, name: mode.valueName))
        .font(Typography.icon(17))
      if !compact { Text(verbatim: label).font(Typography.scaled(15, relativeTo: .subheadline)).fixedSize() }
    }
    .foregroundStyle(full ? Palette.dangerStrong : Palette.ink)
  }
}

/// The permission modes as a button's menu: each mode by its name, then Full access in red, only
/// where the agent offers it; choosing that waits for Face ID when the app lock asks for it.
enum ModeMenu {
  /// Some modes may be held, such as those over the ceiling of a Bot's chat; `limits` then leads to
  /// where the ceiling is set.
  static func items(
    _ option: ConfigOption, running: Bool = false, isDisabled: ((String) -> Bool)? = nil,
    limits: (title: String, open: () -> Void)? = nil, pick: @escaping (String) -> Void
  ) -> [PopItem] {
    let choices = option.choices ?? []
    let full = choices.filter { ModeIcon.isFullAccess($0.value, name: $0.name) }
    let held = option.idleOnly == true && running
    var items = choices.filter { !ModeIcon.isFullAccess($0.value, name: $0.name) }.map { choice in
      PopItem.row(
        choice.name, icon: ModeIcon.icon(choice.value, name: choice.name), on: choice.value == option.stringValue,
        disabled: held || isDisabled?(choice.value) == true
      ) { pick(choice.value) }
    }
    if !full.isEmpty {
      if !items.isEmpty { items.append(.line) }
      items += full.map { choice in
        PopItem.row(
          full.count == 1 ? String(localized: "Full access") : choice.name, icon: .alert,
          on: choice.value == option.stringValue, danger: true,
          disabled: held || isDisabled?(choice.value) == true
        ) {
          guard choice.value != option.stringValue else { return }
          Task { if await AppLock.mayChooseFullAccess() { pick(choice.value) } }
        }
      }
    }
    if held {
      items += [.line, .row(String(localized: "Changes between turns"), icon: .clock, disabled: true) {}]
    } else if let limits {
      items += [.line, .row(limits.title, icon: .settings) { limits.open() }]
    }
    return items
  }
}

/// The composer's mode button with its menu; its icon alone where the row needs the room.
struct ModeButton: View {
  let mode: ConfigOption
  let items: () -> [PopItem]

  var body: some View {
    PopButton(items: items) {
      ViewThatFits(in: .horizontal) {
        ModeChipLabel(mode: mode)
        ModeChipLabel(mode: mode, compact: true)
      }
    }
    .buttonStyle(ComposerChipStyle(inset: 5))
    .accessibilityLabel(Text("Mode, \(mode.valueName)"))
  }
}
