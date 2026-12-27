import KettuKit
import SwiftUI

/// The sound of each kind of notification, with a button that plays it: one of the built-in tones, the
/// system's or none. The theme's own sounds are used until one is picked. Pairing requests always use
/// the system's.
struct NotificationSoundsView: View {
  @Environment(ThemeStore.self) private var themes
  @State private var themeSounds = ThemeSoundManager.shared
  @State private var playingScenario: KettuNotificationSoundScenario?
  @State private var previewTask: Task<Void, Never>?

  var body: some View {
    let notifications = NotificationsModel.shared
    let _ = themeSounds.revision
    let _ = themes.generation
    let hasThemeSounds = themeSounds.hasAnyActiveThemeSound

    Form {
      Section {
        ForEach(KettuNotificationSoundScenario.displayOrder, id: \.self) { scenario in
          soundRow(for: scenario, notifications: notifications)
        }
      } footer: {
        FormFootnoteMark {
          if hasThemeSounds {
            Text("What you leave alone follows the theme \(themes.activeThemeName).")
          }
          Text("Security notifications such as device pairing requests always use the system default sound.")
        }
      }

      if notifications.hasCustomSoundOverrides {
        Section {
          SetAction(chevron: false) {
            stopPreview()
            notifications.resetSoundOverrides()
          } row: {
            SetRow(Text("Reset to defaults"), lead: .icon(.undo)) {}
          }
        }
      }
    }
    .formPage(Text("Sounds"), subtitle: Text("On this \(UIDevice.current.model)"))
    .onDisappear {
      stopPreview()
    }
  }

  private func soundRow(
    for scenario: KettuNotificationSoundScenario,
    notifications: NotificationsModel
  ) -> some View {
    let override = notifications.soundOverride(for: scenario)
    let themeHasSound = themeSounds.hasActiveThemeSound(for: scenario)
    let isMuted = isEffectivelyMuted(scenario, override: override, themeHasSound: themeHasSound)
    let isPlaying = playingScenario == scenario

    return HStack(spacing: 10) {
      SetMenu(
        Text(scenario.title), lead: .icon(scenario.icon),
        value: Text(verbatim: selectionLabel(for: scenario, override: override, themeHasSound: themeHasSound))
      ) {
        tones(for: scenario, notifications: notifications)
      }
      Button {
        runPreview(for: scenario, notifications: notifications)
      } label: {
        Image(icon: isPlaying ? .volumeUp : .play)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(isPlaying ? Palette.control : (isMuted ? Palette.faint : Palette.ink2))
          .frame(width: 32, height: 32)
          .background(Circle().fill(isPlaying ? Palette.controlTint : Palette.subtle))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .padding(.vertical, -6)
      .padding(.trailing, -6)
      .disabled(isMuted)
      .accessibilityLabel(
        isMuted
          ? Text("\(String(localized: scenario.title)): Muted")
          : Text("Preview sound for \(String(localized: scenario.title))"))
    }
  }

  /// The tones to pick from, the theme's own first where it has one.
  private func tones(for scenario: KettuNotificationSoundScenario, notifications: NotificationsModel) -> [PopItem] {
    let override = notifications.soundOverride(for: scenario)
    let themeHasSound = themeSounds.hasActiveThemeSound(for: scenario)
    func item(_ preset: KettuNotificationSoundPreset, icon: ImageResource) -> PopItem {
      let standard = !themeHasSound && preset == scenario.defaultPreset
      return .row(preset.displayName, icon: icon, on: override == preset || (override == nil && standard)) {
        selectOverride(standard ? nil : preset, for: scenario, notifications: notifications)
      }
    }
    var items: [PopItem] = []
    if themeHasSound {
      items.append(
        .row(String(localized: "Follow theme"), icon: .appearance, on: override == nil) {
          selectOverride(nil, for: scenario, notifications: notifications)
        })
      items.append(.line)
    }
    items += KettuNotificationSoundPreset.builtInTones.map { item($0, icon: .volume) }
    return items + [.line, item(.system, icon: .phone), item(.muted, icon: .bellOff)]
  }

  private func isEffectivelyMuted(
    _ scenario: KettuNotificationSoundScenario,
    override: KettuNotificationSoundPreset?,
    themeHasSound: Bool
  ) -> Bool {
    if let override {
      return override == .muted
    }
    if themeHasSound {
      return false
    }
    return scenario.defaultPreset == .muted
  }

  private func selectionLabel(
    for scenario: KettuNotificationSoundScenario,
    override: KettuNotificationSoundPreset?,
    themeHasSound: Bool
  ) -> String {
    if let override {
      return override.shortDisplayName
    }
    if themeHasSound {
      return String(localized: "Theme")
    }
    return scenario.defaultPreset.shortDisplayName
  }

  private func selectOverride(
    _ preset: KettuNotificationSoundPreset?,
    for scenario: KettuNotificationSoundScenario,
    notifications: NotificationsModel
  ) {
    notifications.setSoundOverride(preset, for: scenario)
    if preset == .muted
      || (preset == nil && !themeSounds.hasActiveThemeSound(for: scenario) && scenario.defaultPreset == .muted)
    {
      if playingScenario == scenario {
        stopPreview()
      }
      return
    }
    runPreview(for: scenario, notifications: notifications)
  }

  private func runPreview(
    for scenario: KettuNotificationSoundScenario,
    notifications: NotificationsModel
  ) {
    previewTask?.cancel()
    let durationMs = themeSounds.playPreview(for: scenario, preferences: notifications.soundPreferences)
    guard durationMs > 0 else {
      playingScenario = nil
      return
    }
    playingScenario = scenario
    previewTask = Task {
      try? await Task.sleep(for: .milliseconds(durationMs))
      guard !Task.isCancelled else { return }
      if playingScenario == scenario {
        playingScenario = nil
      }
    }
  }

  private func stopPreview() {
    previewTask?.cancel()
    previewTask = nil
    playingScenario = nil
    themeSounds.stopPreview()
  }
}

extension KettuNotificationSoundScenario {
  var title: LocalizedStringResource {
    switch self {
    case .approval: "Needs approval / prompts"
    case .turnEnded: "Turn finished"
    case .error: "Errors or interruptions"
    case .bot: "Bot messages & summaries"
    case .subtask: "Subagent / routine"
    }
  }

  var icon: ImageResource {
    switch self {
    case .approval: .shieldCheck
    case .turnEnded: .checkCircle
    case .error: .alert
    case .bot: .bot
    case .subtask: .routines
    }
  }
}

extension KettuNotificationSoundPreset {
  /// Full label shown in the picker menu.
  var displayName: String {
    switch self {
    case .glass: String(localized: "Glass")
    case .pop: String(localized: "Pop")
    case .tink: String(localized: "Tink")
    case .chime: String(localized: "Chime")
    case .basso: String(localized: "Basso")
    case .system: String(localized: "System default")
    case .muted: String(localized: "None (Muted)")
    }
  }

  /// Compact label shown inline on the picker trigger button.
  var shortDisplayName: String {
    switch self {
    case .muted: String(localized: "Muted")
    default: displayName
    }
  }
}
