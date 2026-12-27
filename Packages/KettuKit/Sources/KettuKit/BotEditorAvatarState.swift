import Foundation

/// Tracks the Bot avatar selection inside `BotEditorSheet` across create and edit modes.
///
/// When editing an existing Bot, non-preset avatars (custom uploaded `.image`, installed `.pack`,
/// or `.monogram`) and untouched preset avatars are preserved by returning `nil` from
/// `avatarForUpdate` so `bots.update` omits the `"avatar"` field until the user explicitly selects
/// a different avatar.
public struct BotEditorAvatarState: Equatable, Hashable, Sendable {
  /// Default avatar used when creating a blank Bot.
  public static let defaultAvatar: BotAvatar = .preset(preset: .architect, palette: .fox)

  /// Existing Bot avatar when editing; `nil` when creating a new Bot.
  public let originalAvatar: BotAvatar?

  /// Avatar currently represented by the editor form.
  public private(set) var currentAvatar: BotAvatar

  private init(originalAvatar: BotAvatar?, currentAvatar: BotAvatar) {
    self.originalAvatar = originalAvatar
    self.currentAvatar = currentAvatar
  }

  /// Creates editor avatar state for editing an existing Bot.
  public static func editing(_ existingAvatar: BotAvatar) -> BotEditorAvatarState {
    BotEditorAvatarState(originalAvatar: existingAvatar, currentAvatar: existingAvatar)
  }

  /// Creates editor avatar state for creating a new Bot (blank or seeded from a template).
  public static func creating(initialAvatar: BotAvatar? = nil) -> BotEditorAvatarState {
    BotEditorAvatarState(originalAvatar: nil, currentAvatar: initialAvatar ?? defaultAvatar)
  }

  /// Whether the editor is currently editing an existing Bot.
  public var isEditing: Bool {
    originalAvatar != nil
  }

  /// The highlighted origami preset in the grid, or `nil` when the current avatar is a custom
  /// image, monogram, or unknown preset.
  public var selectedPreset: BotAvatarPreset? {
    guard case .preset(let preset, _) = currentAvatar else { return nil }
    return BotAvatarPreset.allPresets.contains(preset) ? preset : nil
  }

  /// Returns `true` when `preset` should be highlighted as selected in the preset grid.
  public func isPresetSelected(_ preset: BotAvatarPreset) -> Bool {
    selectedPreset == preset
  }

  /// Whether the current avatar differs from the original avatar in edit mode.
  public var hasChanged: Bool {
    guard let originalAvatar else { return true }
    return currentAvatar != originalAvatar
  }

  /// Avatar value to include in `BotChanges` when saving edits to an existing Bot.
  ///
  /// Returns `nil` when the avatar has not changed so `bots.update` omits `"avatar"` and preserves
  /// custom `.image`, installed `.pack`, `.monogram`, custom-palette `.preset`, or unknown presets
  /// on the host.
  public var avatarForUpdate: BotAvatar? {
    guard let originalAvatar else { return currentAvatar }
    return currentAvatar == originalAvatar ? nil : currentAvatar
  }

  /// Avatar value to include in `BotDraft` when creating a new Bot.
  public var avatarForDraft: BotAvatar {
    currentAvatar
  }

  /// Selects an origami preset from the editor grid, defaulting to the preset's curated palette.
  public mutating func selectPreset(_ preset: BotAvatarPreset, palette: BotAvatarPalette? = nil) {
    currentAvatar = .preset(preset: preset, palette: palette ?? Self.defaultPalette(for: preset))
  }

  /// Applies an explicit avatar (for example, when switching starter templates in create mode).
  public mutating func applyAvatar(_ avatar: BotAvatar) {
    currentAvatar = avatar
  }

  /// Resets the editor avatar to the blank-Bot default (`.architect` / `.fox`).
  public mutating func resetToDefault() {
    currentAvatar = Self.defaultAvatar
  }

  /// Curated default palette paired with each origami preset tile in the editor grid.
  public static func defaultPalette(for preset: BotAvatarPreset) -> BotAvatarPalette {
    switch preset {
    case .fox: .fox
    case .owl: .indigo
    case .penguin: .amber
    case .bear: .sage
    case .rabbit: .rose
    case .lion: .cyan
    case .elephant: .slate
    case .whale: .plum
    case .turtle: .sage
    case .snail: .amber
    case .bat: .indigo
    case .lamb: .rose
    case .other: .fox
    }
  }
}
