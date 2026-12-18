import Foundation

/// Anonymous daily peer-to-peer NAT traversal counters matching the `POST /v1/reports` schema.
public struct P2pDayStats: Codable, Hashable, Sendable {
  /// Upper bound per daily P2P counter matching the report endpoint schema.
  public static let maxCount = 1_000_000

  public var attempts: Int
  public var opened: Int
  public var failedTimeout: Int?
  public var failedSymmetricNat: Int?
  public var failedUdpBlocked: Int?

  public init(
    attempts: Int = 0,
    opened: Int = 0,
    failedTimeout: Int? = nil,
    failedSymmetricNat: Int? = nil,
    failedUdpBlocked: Int? = nil
  ) {
    let clampedAttempts = Self.clamp(attempts)
    var remaining = clampedAttempts
    func take(_ value: Int?) -> Int {
      let count = min(Self.clamp(value ?? 0), remaining)
      remaining -= count
      return count
    }
    self.attempts = clampedAttempts
    self.opened = take(opened)
    let timeout = take(failedTimeout)
    let symmetric = take(failedSymmetricNat)
    let udpBlocked = take(failedUdpBlocked)
    self.failedTimeout = timeout > 0 ? timeout : nil
    self.failedSymmetricNat = symmetric > 0 ? symmetric : nil
    self.failedUdpBlocked = udpBlocked > 0 ? udpBlocked : nil
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let attempts = try container.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
    let opened = try container.decodeIfPresent(Int.self, forKey: .opened) ?? 0
    let failedTimeout = try container.decodeIfPresent(Int.self, forKey: .failedTimeout)
    let failedSymmetricNat = try container.decodeIfPresent(Int.self, forKey: .failedSymmetricNat)
    let failedUdpBlocked = try container.decodeIfPresent(Int.self, forKey: .failedUdpBlocked)
    self.init(
      attempts: attempts,
      opened: opened,
      failedTimeout: failedTimeout,
      failedSymmetricNat: failedSymmetricNat,
      failedUdpBlocked: failedUdpBlocked
    )
  }

  /// Normalized copy ensuring all counts are non-negative integers with outcome sum <= `attempts`.
  public var normalized: P2pDayStats {
    P2pDayStats(
      attempts: attempts,
      opened: opened,
      failedTimeout: failedTimeout,
      failedSymmetricNat: failedSymmetricNat,
      failedUdpBlocked: failedUdpBlocked
    )
  }

  /// Serialized JSON matching `RelayReportBody.p2p` (omits zero failure buckets).
  public var json: JSONValue {
    let clean = normalized
    var obj: JSONObject = [
      "attempts": .int(clean.attempts),
      "opened": .int(clean.opened),
    ]
    if let v = clean.failedTimeout, v > 0 { obj["failedTimeout"] = .int(v) }
    if let v = clean.failedSymmetricNat, v > 0 { obj["failedSymmetricNat"] = .int(v) }
    if let v = clean.failedUdpBlocked, v > 0 { obj["failedUdpBlocked"] = .int(v) }
    return .object(obj)
  }

  private static func clamp(_ value: Int) -> Int {
    max(0, min(value, maxCount))
  }
}

/// The daily round trip report, as the hosts' `relay-report.ts` counts it: what this device timed
/// to each region on a local day, how often it connected through each and how often that failed,
/// plus anonymous daily P2P NAT traversal outcomes, sent to the main relay once the day is over,
/// with no host or device id.
public struct RelayStats: Codable, Hashable, Sendable {
  struct Region: Codable, Hashable, Sendable {
    var rtts: [Int] = []
    var connects = 0
    var failures = 0
  }

  struct Day: Codable, Hashable, Sendable {
    /// `YYYY-MM-DD`.
    var day: String
    var regions: [String: Region] = [:]
    var p2p = P2pDayStats()

    enum CodingKeys: String, CodingKey {
      case day, regions, p2p
    }

    init(day: String, regions: [String: Region] = [:], p2p: P2pDayStats = P2pDayStats()) {
      self.day = day
      self.regions = regions
      self.p2p = p2p.normalized
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      day = try container.decode(String.self, forKey: .day)
      regions = try container.decodeIfPresent([String: Region].self, forKey: .regions) ?? [:]
      p2p = (try container.decodeIfPresent(P2pDayStats.self, forKey: .p2p) ?? P2pDayStats()).normalized
    }
  }

  /// The day being counted.
  var current: Day?
  /// The day before it, not sent yet.
  var pending: Day?
  /// The local day a report was last sent on.
  var sentOn: String?

  /// Round trips kept per region and day; later ones replace the oldest.
  static let maxSamples = 500
  /// Regions counted per day.
  static let maxRegions = 16

  public init() {}

  /// A round trip to a region, in milliseconds.
  mutating func sample(_ id: String, rtt: Int, at now: Date) {
    update(id, at: now) { region in
      region.rtts.append(rtt)
      if region.rtts.count > Self.maxSamples { region.rtts.removeFirst() }
    }
  }

  /// A connection through a region, made or failed.
  mutating func connected(_ id: String, ok: Bool, at now: Date) {
    update(id, at: now) { region in
      if ok { region.connects += 1 } else { region.failures += 1 }
    }
  }

  /// A direct P2P connection tried by punching through NAT, opened or not, with optional failure bucket.
  public mutating func punched(opened: Bool, reason: P2pFailureReason? = nil, at now: Date) {
    roll(at: now)
    var day = current ?? Day(day: Self.localDay(now))
    guard day.p2p.attempts < P2pDayStats.maxCount else { return }
    day.p2p.attempts += 1
    if opened {
      day.p2p.opened += 1
    } else {
      switch reason {
      case .timeout:
        day.p2p.failedTimeout = (day.p2p.failedTimeout ?? 0) + 1
      case .symmetricNat:
        day.p2p.failedSymmetricNat = (day.p2p.failedSymmetricNat ?? 0) + 1
      case .udpBlocked:
        day.p2p.failedUdpBlocked = (day.p2p.failedUdpBlocked ?? 0) + 1
      case .iceFailed, .rateLimited, .unsupported, .closed, nil:
        break
      }
    }
    day.p2p = day.p2p.normalized
    current = day
  }

  /// The report due now: the day before today's, once a local day; nil when none is.
  public mutating func due(at now: Date) -> JSONValue? {
    roll(at: now)
    guard let pending, sentOn != Self.localDay(now) else { return nil }
    var regions: [JSONValue] = []
    for (id, region) in pending.regions.sorted(by: { $0.key < $1.key }) {
      let rtt = RelayRegions.percentiles(region.rtts)
      regions.append([
        "id": .string(id), "rttMedian": rtt.map { .int($0.median) } ?? .null,
        "rttP90": rtt.map { .int($0.p90) } ?? .null, "connects": .int(region.connects),
        "failures": .int(region.failures),
      ])
    }
    let p2p = pending.p2p.normalized
    guard !regions.isEmpty || p2p.attempts > 0 else { return nil }
    return [
      "v": 1, "day": .string(pending.day), "app": "ios", "regions": .array(regions),
      "p2p": p2p.json,
    ]
  }

  /// The report of `day` reached the relay, or will never be taken: none more today.
  public mutating func sent(_ day: String, at now: Date) {
    if pending?.day == day { pending = nil }
    sentOn = Self.localDay(now)
  }

  private mutating func update(_ id: String, at now: Date, _ change: (inout Region) -> Void) {
    guard RelayRegions.isRegionId(id) else { return }
    roll(at: now)
    var day = current ?? Day(day: Self.localDay(now))
    guard day.regions[id] != nil || day.regions.count < Self.maxRegions else { return }
    change(&day.regions[id, default: Region()])
    current = day
  }

  /// A new day: the one before becomes due, and anything older than it goes unsent.
  private mutating func roll(at now: Date) {
    let today = Self.localDay(now)
    let yesterday = Self.dayBefore(now)
    if let pending, pending.day != yesterday { self.pending = nil }
    guard let current, current.day != today else { return }
    pending = current.day == yesterday ? current : nil
    self.current = nil
  }

  /// The local day of a time, `YYYY-MM-DD`.
  static func localDay(_ date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  static func dayBefore(_ date: Date, calendar: Calendar = .current) -> String {
    localDay(calendar.date(byAdding: .day, value: -1, to: date) ?? date, calendar: calendar)
  }
}
