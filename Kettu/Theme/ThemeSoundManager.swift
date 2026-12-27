import AVFoundation
import AudioToolbox
import CryptoKit
import Foundation
import KettuKit
import Observation

/// Manages active theme notification sounds and local playback/preview for Kettu's built-in
/// alert sound presets. Stages theme sounds into both the App Group `Library/Sounds/` directory
/// (for `KettuNotifications`) and the app container's `Library/Sounds/` directory (for
/// `ActivityKit` `AlertConfiguration`), falling back cleanly whenever omitted or unsupported.
@Observable
@MainActor
final class ThemeSoundManager {
  static let shared = ThemeSoundManager()

  private(set) var activeThemeId: String = KettuThemeConstants.builtinId
  private(set) var currentSnapshot = ThemeNotificationSoundsSnapshot()
  private(set) var revision = 0

  @ObservationIgnored private var activeSounds: [KettuNotificationSoundScenario: URL] = [:]
  @ObservationIgnored private var player: AVAudioPlayer?
  /// Notified whenever the active theme's staged notification sound map changes.
  @ObservationIgnored var onSoundsChanged: (() -> Void)?

  private init() {}

  func apply(
    themeId: String,
    sounds: [KettuNotificationSoundScenario: String],
    assetURLs: [String: URL]
  ) {
    var resolved: [KettuNotificationSoundScenario: URL] = [:]
    for (scenario, relativePath) in sounds {
      if let url = assetURLs[relativePath], KettuThemePath.isPlayableAudioOnIOS(relativePath) {
        resolved[scenario] = url
      }
    }
    activeThemeId = themeId
    activeSounds = resolved
    let nextSnapshot = stageNotificationSounds(themeId: themeId, resolved: resolved)
    let changed = nextSnapshot != currentSnapshot
    currentSnapshot = nextSnapshot
    revision &+= 1
    if changed {
      onSoundsChanged?()
    }
  }

  func clear() {
    activeThemeId = KettuThemeConstants.builtinId
    activeSounds = [:]
    player?.stop()
    player = nil
    let nextSnapshot = stageNotificationSounds(themeId: KettuThemeConstants.builtinId, resolved: [:])
    let changed = nextSnapshot != currentSnapshot
    currentSnapshot = nextSnapshot
    revision &+= 1
    if changed {
      onSoundsChanged?()
    }
  }

  /// True when the currently active theme defines a playable audio file for `scenario`.
  func hasActiveThemeSound(for scenario: KettuNotificationSoundScenario) -> Bool {
    activeSounds[scenario] != nil
  }

  /// True when the currently active theme defines at least one playable notification sound.
  var hasAnyActiveThemeSound: Bool {
    !activeSounds.isEmpty
  }

  /// Returns the cached local URL of the active theme's sound for `scenario`, if any.
  func activeSoundURL(for scenario: KettuNotificationSoundScenario) -> URL? {
    activeSounds[scenario]
  }

  /// Plays the active theme's sound for `notice` while the app is in the foreground.
  /// Returns true when playback started cleanly; false instructs the caller to use default sound.
  @discardableResult
  func playForegroundSound(
    for notice: PushNotice,
    sessionOrigin: SessionOrigin? = nil,
    hasParentSession: Bool = false
  ) -> Bool {
    guard
      let scenario = Self.scenario(
        for: notice,
        sessionOrigin: sessionOrigin,
        hasParentSession: hasParentSession)
    else { return false }
    return playForegroundSound(for: scenario)
  }

  /// Plays the active theme's sound for `kind` while the app is in the foreground.
  /// Returns true when playback started cleanly; false instructs the caller to use default sound.
  @discardableResult
  func playForegroundSound(
    for kind: PushNotice.Kind,
    explicit: KettuNotificationSoundScenario? = nil,
    sessionOrigin: SessionOrigin? = nil,
    hasParentSession: Bool = false
  ) -> Bool {
    guard
      let scenario = Self.scenario(
        for: kind,
        explicit: explicit,
        sessionOrigin: sessionOrigin,
        hasParentSession: hasParentSession)
    else { return false }
    return playForegroundSound(for: scenario)
  }

  @discardableResult
  func playForegroundSound(for scenario: KettuNotificationSoundScenario) -> Bool {
    guard let url = activeSounds[scenario], FileManager.default.fileExists(atPath: url.path) else {
      return false
    }
    return playAudioFile(at: url)
  }

  /// Plays a built-in preset (`.caf`), system default notification chime, or stops playback for `.muted`.
  @discardableResult
  func playPreset(_ preset: KettuNotificationSoundPreset) -> Bool {
    switch preset {
    case .muted:
      stopPreview()
      return false
    case .system:
      stopPreview()
      // Standard iOS notification alert tone (Tri-tone) for Settings preview and foreground fallback.
      AudioServicesPlaySystemSound(1007)
      return true
    case .glass, .pop, .tink, .chime, .basso:
      guard let stem = preset.bundleResourceName,
        let url = Bundle.main.url(forResource: stem, withExtension: "caf")
      else { return false }
      return playAudioFile(at: url)
    }
  }

  /// Plays a resolved notification sound in the foreground, preferring the active theme's cached
  /// audio file (including `.mp3`/`.m4a`/`.ogg` formats not directly staged for `UNNotificationSound`)
  /// when the scenario follows the theme.
  @discardableResult
  func playResolvedForegroundSound(
    _ sound: ResolvedNotificationSound,
    scenario: KettuNotificationSoundScenario?,
    preferences: NotificationSoundPreferences
  ) -> Bool {
    if let scenario, !preferences.hasOverride(for: scenario), playForegroundSound(for: scenario) {
      return true
    }
    switch sound {
    case .silent:
      return false
    case .systemDefault:
      return playPreset(.system)
    case .named(let filename):
      if let url = locateSoundFile(named: filename) {
        return playAudioFile(at: url)
      }
      return false
    }
  }

  /// Plays the effective preview sound for `scenario` under `preferences` and returns the highlight
  /// duration in milliseconds (`0` when muted or unplayable).
  @discardableResult
  func playPreview(
    for scenario: KettuNotificationSoundScenario,
    preferences: NotificationSoundPreferences
  ) -> Int {
    if let override = preferences.override(for: scenario) {
      return playPreset(override) ? max(360, override.durationMs) : 0
    }
    if playForegroundSound(for: scenario) {
      let ms = Int(((player?.duration ?? 0.4) * 1000).rounded())
      return min(3000, max(360, ms))
    }
    let fallback = scenario.defaultPreset
    return playPreset(fallback) ? max(360, fallback.durationMs) : 0
  }

  func stopPreview() {
    player?.stop()
    player = nil
  }

  @discardableResult
  private func playAudioFile(at url: URL) -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else { return false }
    do {
      // Ambient + mixWithOthers respects the hardware Ring/Silent switch and avoids pausing music.
      try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
      let audioPlayer = try AVAudioPlayer(contentsOf: url)
      // Respect iOS notification cue length cap and avoid looping.
      guard audioPlayer.duration > 0, audioPlayer.duration <= 30 else { return false }
      audioPlayer.prepareToPlay()
      player?.stop()
      guard audioPlayer.play() else { return false }
      player = audioPlayer
      return true
    } catch {
      return false
    }
  }

  private func locateSoundFile(named filename: String) -> URL? {
    guard NotificationSoundPreferences.isSafeSoundFilename(filename) else { return nil }
    let ns = filename as NSString
    let stem = ns.deletingPathExtension
    let ext = ns.pathExtension
    if !stem.isEmpty, !ext.isEmpty, let bundleURL = Bundle.main.url(forResource: stem, withExtension: ext) {
      return bundleURL
    }
    if let appSounds = Self.appSoundsDirectory() {
      let url = appSounds.appendingPathComponent(filename)
      if FileManager.default.fileExists(atPath: url.path) { return url }
    }
    if let groupSounds = AppGroup.container?.appendingPathComponent("Library/Sounds", isDirectory: true) {
      let url = groupSounds.appendingPathComponent(filename)
      if FileManager.default.fileExists(atPath: url.path) { return url }
    }
    return nil
  }

  static func scenario(
    for kind: PushNotice.Kind,
    explicit: KettuNotificationSoundScenario? = nil,
    sessionOrigin: SessionOrigin? = nil,
    hasParentSession: Bool = false
  ) -> KettuNotificationSoundScenario? {
    KettuNotificationSoundScenario.scenario(
      for: kind,
      explicit: explicit,
      sessionOrigin: sessionOrigin,
      hasParentSession: hasParentSession)
  }

  static func scenario(
    for notice: PushNotice,
    sessionOrigin: SessionOrigin? = nil,
    hasParentSession: Bool = false
  ) -> KettuNotificationSoundScenario? {
    KettuNotificationSoundScenario.scenario(
      for: notice,
      sessionOrigin: sessionOrigin,
      hasParentSession: hasParentSession)
  }

  private static func appSoundsDirectory() -> URL? {
    FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
      .appendingPathComponent("Sounds", isDirectory: true)
  }

  /// Stages `.wav` / `.aiff` / `.caf` theme audio cues into both `AppGroup.container/Library/Sounds/`
  /// (for `KettuNotifications`) and the app container's `Library/Sounds/` (for `ActivityKit` alerts).
  @discardableResult
  private func stageNotificationSounds(
    themeId: String,
    resolved: [KettuNotificationSoundScenario: URL]
  ) -> ThemeNotificationSoundsSnapshot {
    let groupContainer = AppGroup.container
    let groupSoundsDir = groupContainer?.appendingPathComponent("Library/Sounds", isDirectory: true)
    let appSoundsDir = Self.appSoundsDirectory()
    let targetDirs = [groupSoundsDir, appSoundsDir].compactMap { $0 }

    // Remove previously staged theme sounds (`kettu-theme-*`) before staging the active set.
    for dir in targetDirs {
      if let existing = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        for item in existing where item.lastPathComponent.hasPrefix("kettu-theme-") {
          try? FileManager.default.removeItem(at: item)
        }
      }
    }

    guard themeId != KettuThemeConstants.builtinId, !resolved.isEmpty else {
      let empty = ThemeNotificationSoundsSnapshot()
      if let groupContainer {
        try? AppGroupFile.themeNotificationSounds(in: groupContainer).write(empty)
      }
      return empty
    }

    for dir in targetDirs {
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    var stagedMap: [String: String] = [:]
    for (scenario, sourceURL) in resolved {
      guard KettuThemePath.isNotificationSoundCompatible(sourceURL.path),
        let data = try? Data(contentsOf: sourceURL),
        data.count <= KettuThemeConstants.maxAudioBytes
      else { continue }
      let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
      let ext = sourceURL.pathExtension.lowercased()
      let stagedName = "kettu-theme-\(scenario.rawValue)-\(digest).\(ext)"
      var wroteAny = false
      for dir in targetDirs {
        let targetURL = dir.appendingPathComponent(stagedName)
        do {
          try data.write(to: targetURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
          wroteAny = true
        } catch {
          continue
        }
      }
      if wroteAny {
        stagedMap[scenario.rawValue] = stagedName
      }
    }

    let snapshot = ThemeNotificationSoundsSnapshot(themeId: themeId, files: stagedMap)
    if let groupContainer {
      try? AppGroupFile.themeNotificationSounds(in: groupContainer).write(snapshot)
    }
    return snapshot
  }
}
