import Foundation

/// What older builds kept in the app's defaults and this one no longer reads.
public enum LegacyDefaults {
  /// Whether the demo was on, the demo and its sample hosts being gone; and the old computer
  /// filter, which one build set to a computer on its own, so every tab starts on All again.
  static let keys = ["demo", "hostFilter"]

  public static func remove(from defaults: UserDefaults) {
    for key in keys { defaults.removeObject(forKey: key) }
  }
}
