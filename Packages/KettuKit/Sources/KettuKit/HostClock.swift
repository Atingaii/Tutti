import Foundation
import Observation

/// How far this device's clock is from one host's. The host stamps what it sends with its own clock,
/// so a time that ran since is only right once its start is read on this device's clock.
@MainActor
@Observable
public final class HostClock {
  /// What has to be added to the host's times to have them in this device's, in milliseconds; nil
  /// until a snapshot said the host's time.
  public private(set) var measured: Double?
  /// Whether the host's time was read since it last connected.
  @ObservationIgnored public private(set) var isFresh = false

  public nonisolated init() {}

  public var offset: Double { measured ?? 0 }

  /// The host connected again, and either clock may have been set meanwhile. The last offset holds
  /// until the next snapshot.
  public func reconnected() { isFresh = false }

  /// Takes the time a snapshot said, just as it came. A host or a session that says none changes
  /// nothing.
  public func read(hostNow: Double?, at now: Date) {
    guard let hostNow else { return }
    isFresh = true
    let next = Self.offset(hostNow: hostNow, now: now.timeIntervalSince1970 * 1000, last: offset)
    if measured != next { measured = next }
  }

  /// A host's time on this device's clock, both in milliseconds.
  public func local(_ hostTime: Double) -> Double { hostTime + offset }

  /// This device's time on the host's clock, to compare with the times the host sent.
  public func hostTime(_ date: Date) -> Date { date.addingTimeInterval(-offset / 1000) }

  /// Now on the host's clock, in milliseconds, to compare with a time the host sent.
  public func hostMs(_ date: Date = .now) -> Double { date.timeIntervalSince1970 * 1000 - offset }

  /// The seconds from `date` until a host's time, and none once it is over.
  public func secondsLeft(until hostTime: Double, at date: Date = .now) -> Double {
    max(0, (hostTime - hostMs(date)) / 1000)
  }

  /// The clocks' difference. One this small is the way here, not the clocks, so it counts as none,
  /// as on the desktop; and one this close to the last keeps the last, so that each snapshot does
  /// not move every time shown.
  nonisolated static let slack: Double = 2000

  nonisolated static func offset(hostNow: Double, now: Double, last: Double) -> Double {
    let found = now - hostNow
    if abs(found) < slack { return 0 }
    return abs(found - last) < slack ? last : found
  }
}
