import KettuKit
import SwiftUI

// The composer's mode menu, a small card rather than the system's menu: a selection's check sits
// at the end of its row in the accent blue. In a session it opens over the thread right at its
// button (ComposerArea); New session shows the same card as a popover. The model menu is in
// ModelMenu.swift.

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

  /// Short composer pill label (`Ask`, `Auto-edit`, `Plan`, `Auto`, `Bypass`) matching the hi-fi design;
  /// falls back to the mode's full name for custom harness modes.
  static func shortLabel(_ value: String, name: String) -> String {
    let raw = value.lowercased()
    let lower = "\(value) \(name)".lowercased()
    if isFullAccess(value, name: name) {
      return raw.contains("bypass") ? String(localized: "Bypass") : String(localized: "Bypass")
    }
    if lower.contains("plan") || lower.contains("read-only") || lower.contains("read only") {
      return String(localized: "Plan")
    }
    if lower.contains("accept") || lower.contains("auto-edit") || lower.contains("autoedit") {
      return String(localized: "Auto-edit")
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
      if !compact { Text(verbatim: label).fontWeight(.medium).fixedSize() }
    }
    .foregroundStyle(full ? Palette.dangerStrong : Palette.ink)
  }
}

/// The permission mode menu: a heading, then each mode's icon, name and what it allows, the
/// current one checked. Full access comes last in red, only where the agent offers it, and choosing
/// it waits for Face ID when the app lock asks for it.
struct ModeMenu: View {
  let option: ConfigOption
  var running = false
  var maxHeight: CGFloat? = nil
  /// 返回 true 时该模式项置灰禁用（如外部群聊超过入口上限的权限模式）。
  var isDisabled: ((String) -> Bool)? = nil
  /// 底部护栏说明文字（用于提示 Bot 资源或入口上限约束）。
  var footerNote: String? = nil
  /// 底部护栏跳转链接文案。
  var footerActionTitle: String? = nil
  /// 点击底部护栏链接的回调。
  var onFooterAction: (() -> Void)? = nil
  let pick: (String) -> Void
  /// 防止面容 ID 验证过程中连续点击重复拉起系统认证弹窗。
  @State private var confirmingFullAccess = false
  @AppStorage(AppLock.fullAccessKey) private var requiresFullAccessVerification = false

  init(
    option: ConfigOption,
    running: Bool = false,
    maxHeight: CGFloat? = nil,
    isDisabled: ((String) -> Bool)? = nil,
    footerNote: String? = nil,
    footerActionTitle: String? = nil,
    onFooterAction: (() -> Void)? = nil,
    pick: @escaping (String) -> Void
  ) {
    self.option = option
    self.running = running
    self.maxHeight = maxHeight
    self.isDisabled = isDisabled
    self.footerNote = footerNote
    self.footerActionTitle = footerActionTitle
    self.onFooterAction = onFooterAction
    self.pick = pick
  }

  var body: some View {
    let choices = option.choices ?? []
    let plain = choices.filter { !ModeIcon.isFullAccess($0.value, name: $0.name) }
    let full = choices.filter { ModeIcon.isFullAccess($0.value, name: $0.name) }
    let showsBiometricHint = !full.isEmpty && requiresFullAccessVerification
    let hasFooter = (footerNote?.isEmpty == false) || showsBiometricHint
    Group {
      if hasFooter {
        MenuCard(maxHeight: maxHeight, scrollToID: option.stringValue) {
          rows(plain: plain, full: full)
        } header: {
          heading
        } footer: {
          footer(note: footerNote, biometricHint: showsBiometricHint)
        }
      } else {
        MenuCard(maxHeight: maxHeight, scrollToID: option.stringValue) {
          rows(plain: plain, full: full)
        } header: {
          heading
        }
      }
    }
    .frame(maxWidth: 340)
    .disabled(option.idleOnly == true && running)
    .sensoryFeedback(.selection, trigger: option.stringValue)
  }

  private var heading: some View {
    Text("Permission mode")
      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 12)
      .padding(.top, 6)
      .padding(.bottom, 4)
  }

  @ViewBuilder private func rows(plain: [ConfigOption.Choice], full: [ConfigOption.Choice]) -> some View {
    ForEach(plain, id: \.value) { row($0, full: false).id($0.value) }
    if !full.isEmpty {
      if !plain.isEmpty { MenuRule() }
      ForEach(full, id: \.value) { row($0, full: true).id($0.value) }
    }
  }

  private func footer(note: String?, biometricHint: Bool) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      MenuRule()
      VStack(alignment: .leading, spacing: 5) {
        if biometricHint {
          HStack(spacing: 6) {
            Image(icon: AppLock.biometryIcon)
              .font(Typography.icon(14))
              .foregroundStyle(Palette.ink3)
            Text(AppLock.fullAccessRequiredHint)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        if let note, !note.isEmpty {
          Text(verbatim: note)
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
          if let footerActionTitle, let onFooterAction {
            Button(action: onFooterAction) {
              Text(verbatim: footerActionTitle)
                .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.plain)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, 4)
      .padding(.bottom, 6)
    }
  }

  private func row(_ choice: ConfigOption.Choice, full: Bool) -> some View {
    let selected = option.stringValue == choice.value
    let locked = isDisabled?(choice.value) == true
    let tint = full ? Palette.dangerStrong : Palette.ink
    return Button {
      guard !locked else { return }
      guard !selected else { return pick(choice.value) }
      if full {
        guard !confirmingFullAccess else { return }
        confirmingFullAccess = true
        Task {
          defer { confirmingFullAccess = false }
          if await AppLock.mayChooseFullAccess() { pick(choice.value) }
        }
      } else {
        pick(choice.value)
      }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 11) {
        Image(icon: ModeIcon.icon(choice.value, name: choice.name))
          .font(Typography.icon(18))
          .foregroundStyle(full ? AnyShapeStyle(Palette.dangerStrong) : AnyShapeStyle(Palette.iconInk))
          .frame(width: Typography.iconSpace(20))
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(choice.name)
            .font(Typography.body.weight(selected ? .medium : .regular))
            .foregroundStyle(tint)
          if let description = choice.description, !description.isEmpty {
            Text(description)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(full ? AnyShapeStyle(Palette.dangerStrong.opacity(0.85)) : AnyShapeStyle(Palette.ink3))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 42)
      .background(selected ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
    .buttonStyle(MenuCardRowStyle())
    .disabled(locked)
    .accessibilityHint(Text(choice.description ?? ""))
  }
}
