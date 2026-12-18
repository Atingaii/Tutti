import AVFoundation
import CryptoKit
import Foundation
import KettuKit

/// Applies active theme notification sounds: plays supported cached audio files in the foreground
/// and stages notification-compatible sound files into the App Group `Library/Sounds/` directory
/// for `KettuNotifications`, falling back cleanly to the default sound whenever omitted or unsupported.
@MainActor
final class ThemeSoundManager {
  static let shared = ThemeSoundManager()

  private var activeSounds: [KettuNotificationSoundScenario: URL] = [:]
  private var player: AVAudioPlayer?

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
    activeSounds = resolved
    stageNotificationSounds(themeId: themeId, resolved: resolved)
  }

  func clear() {
    activeSounds = [:]
    player?.stop()
    player = nil
    stageNotificationSounds(themeId: KettuThemeConstants.builtinId, resolved: [:])
  }

  /// Plays the active theme's sound for `kind` while the app is in the foreground.
  /// Returns true when playback started cleanly; false instructs the caller to use default sound.
  @discardableResult
  func playForegroundSound(for kind: PushNotice.Kind) -> Bool {
    guard let scenario = Self.scenario(for: kind) else { return false }
    return playForegroundSound(for: scenario)
  }

  @discardableResult
  func playForegroundSound(for scenario: KettuNotificationSoundScenario) -> Bool {
    guard let url = activeSounds[scenario], FileManager.default.fileExists(atPath: url.path) else {
      return false
    }
    do {
      let audioPlayer = try AVAudioPlayer(contentsOf: url)
      // Respect iOS notification cue length cap and avoid looping.
      guard audioPlayer.duration > 0, audioPlayer.duration <= 30 else { return false }
      audioPlayer.prepareToPlay()
      guard audioPlayer.play() else { return false }
      player = audioPlayer
      return true
    } catch {
      return false
    }
  }

  private static func scenario(for kind: PushNotice.Kind) -> KettuNotificationSoundScenario? {
    switch kind {
    case .permission: .approval
    case .turnEnded, .routineEnded: .turnEnded
    case .error, .routinePaused: .error
    case .planLimit, .deviceRequest, .deviceJoined: nil
    }
  }

  /// Stages `.wav` / `.aiff` / `.caf` theme audio cues into `AppGroup.container/Library/Sounds/`
  /// so `UNNotificationSound(named:)` in `KettuNotifications` can play them on push delivery.
  private func stageNotificationSounds(
    themeId: String,
    resolved: [KettuNotificationSoundScenario: URL]
  ) {
    guard let container = AppGroup.container else { return }
    let soundsDir = container.appendingPathComponent("Library/Sounds", isDirectory: true)
    let file = AppGroupFile.themeNotificationSounds(in: container)

    // Remove previously staged theme sounds (`kettu-theme-*`) before staging the active set.
    if let existing = try? FileManager.default.contentsOfDirectory(at: soundsDir, includingPropertiesForKeys: nil) {
      for item in existing where item.lastPathComponent.hasPrefix("kettu-theme-") {
        try? FileManager.default.removeItem(at: item)
      }
    }

    guard themeId != KettuThemeConstants.builtinId, !resolved.isEmpty else {
      try? file.write(ThemeNotificationSoundsSnapshot())
      return
    }

    try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
    var stagedMap: [String: String] = [:]
    for (scenario, sourceURL) in resolved {
      guard KettuThemePath.isNotificationSoundCompatible(sourceURL.path),
        let data = try? Data(contentsOf: sourceURL),
        data.count <= KettuThemeConstants.maxAudioBytes
      else { continue }
      let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
      let ext = sourceURL.pathExtension.lowercased()
      let stagedName = "kettu-theme-\(scenario.rawValue)-\(digest).\(ext)"
      let targetURL = soundsDir.appendingPathComponent(stagedName)
      do {
        try data.write(to: targetURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        stagedMap[scenario.rawValue] = stagedName
      } catch {
        continue
      }
    }
    try? file.write(ThemeNotificationSoundsSnapshot(themeId: themeId, files: stagedMap))
  }
}
