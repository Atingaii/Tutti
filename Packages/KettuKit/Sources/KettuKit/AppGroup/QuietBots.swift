import Foundation

/// The Bots whose notifications arrive without a sound or a banner for a while, by `BotCard.key`.
/// The phone keeps this itself: a host only knows to mute a session for good.
public struct QuietBots: Codable, Hashable, Sendable {
  public static let hour: TimeInterval = 3600

  public private(set) var until: [String: Date]

  public init(until: [String: Date] = [:]) { self.until = until }

  public func isQuiet(_ key: String, now: Date = .now) -> Bool { until[key].map { $0 > now } ?? false }

  public mutating func quiet(_ key: String, for duration: TimeInterval = hour, now: Date = .now) {
    until = until.filter { $0.value > now }
    until[key] = now.addingTimeInterval(duration)
  }
}

extension AppGroupFile {
  public static func quietBots(in folder: URL) -> Self where Value == QuietBots {
    Self(
      url: folder.appending(path: "quiet-bots.json"), protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
