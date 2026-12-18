import Foundation

/// A path to a host as ranking knows it: a key that names it, whether it goes through a relay,
/// and an optional server-reported load penalty in milliseconds for relay paths.
struct PathRef: Hashable, Sendable {
  let key: String
  let relay: Bool
  let penaltyMs: Int

  init(key: String, relay: Bool, penaltyMs: Int = 0) {
    self.key = key
    self.relay = relay
    self.penaltyMs = penaltyMs
  }

  init(_ reach: HostReach, penaltyMs: Int = 0) {
    self.init(key: reach.pathKey, relay: reach.isRelay, penaltyMs: reach.isRelay ? penaltyMs : 0)
  }
}

/// The round trips and failures of each path to a host, ranked as the hosts' `paths.ts` ranks
/// them: a path's round trip is the median of its last samples, pings on open connections and
/// handshakes on candidates; composite scoring compresses latency inside a sweet spot, adds
/// jitter, server load penalty, and fixed-step failure penalties, prefers direct paths when close,
/// and moves only to a clearly better path or off a failing one.
struct PathTimes: Sendable {
  /// Samples a path's round trip is the median of.
  static let samples = 5
  /// Latency threshold (ms) below which raw RTT differences are compressed by `sweetSpotSlope`.
  static let sweetSpotRttMs: Double = 150
  /// Slope applied to RTT values within `sweetSpotRttMs`.
  static let sweetSpotSlope: Double = 0.35
  /// Jitter (`maxSample - median`) threshold in ms above which jitter penalty starts.
  static let jitterThresholdMs: Double = 80
  /// Multiplier applied to jitter above `jitterThresholdMs`.
  static let jitterWeight: Double = 0.5
  /// Maximum jitter penalty in ms added to a path's score.
  static let maxJitterPenaltyMs: Double = 300
  /// How long a failure counts toward recent failure penalty and repeated-failure detection.
  static let failureWindow: Duration = .seconds(600)
  /// Maximum failure escalation steps (1 -> 120, 2 -> 240, 3+ -> 480).
  static let maxDoublings = 3
  /// Base additive penalty in ms for the first recent failure.
  static let failureBasePenaltyMs: Double = 120
  /// Immediate cooldown after a single failure so reconnects avoid the path that just dropped.
  static let recentDropCooldown: Duration = .seconds(90)
  /// Extended cooldown after >= 2 failures within `failureWindow`.
  static let repeatedFailureCooldown: Duration = .seconds(900)
  /// A path without a relay ranks first while its score is within this factor of a relay's.
  static let noRelayMargin = 1.2
  /// A device moves when the best path's score is at most this share of the current one's.
  static let moveRatio = 0.7
  /// Minimum composite score improvement required before moving between healthy paths.
  static let minMoveGain: Double = 25
  /// A ping on the current path over this many times its median makes the device compare again.
  static let slowRatio = 2.0

  /// Compresses latency differences inside the 150 ms sweet spot, leaving higher RTT linear.
  static func effectiveRtt(_ ms: Double) -> Double {
    let clamped = max(0, ms)
    if clamped <= sweetSpotRttMs { return clamped * sweetSpotSlope }
    return sweetSpotRttMs * sweetSpotSlope + (clamped - sweetSpotRttMs)
  }

  /// Fixed-step failure penalty: 0 -> 0, 1 -> 120, 2 -> 240, 3+ -> 480.
  static func failurePenalty(for count: Int) -> Double {
    guard count > 0 else { return 0 }
    return failureBasePenaltyMs * Double(1 << (min(maxDoublings, count) - 1))
  }

  /// Jitter penalty from recent RTT samples: half of `(max - median - 80)`, capped at 300.
  static func jitterPenalty(for samples: [Double]) -> Double {
    guard !samples.isEmpty else { return 0 }
    let sorted = samples.sorted()
    let mid = sorted.count / 2
    let median = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    let maxSample = sorted[sorted.count - 1]
    let jitter = max(0, maxSample - median)
    return jitter > jitterThresholdMs
      ? min(maxJitterPenaltyMs, (jitter - jitterThresholdMs) * jitterWeight)
      : 0
  }

  /// Milliseconds, oldest first.
  private var times: [String: [Double]] = [:]
  private var failures: [String: [ContinuousClock.Instant]] = [:]
  private var repeatedCooldownUntil: [String: ContinuousClock.Instant] = [:]

  /// A round trip measured on `key`; true when it is over `slowRatio` times the median before it.
  @discardableResult
  mutating func sample(_ key: String, _ rtt: Duration) -> Bool {
    let ms = Double(rtt.components.seconds) * 1000 + Double(rtt.components.attoseconds) / 1e15
    guard ms.isFinite, ms >= 0 else { return false }
    let before = self.rtt(key)
    var kept = times[key] ?? []
    kept.append(ms)
    if kept.count > Self.samples { kept.removeFirst() }
    times[key] = kept
    return before.map { ms > $0 * Self.slowRatio } ?? false
  }

  /// The path failed or timed out.
  mutating func failed(_ key: String, at now: ContinuousClock.Instant = .now) {
    if let until = repeatedCooldownUntil[key], now >= until {
      repeatedCooldownUntil[key] = nil
    }
    var kept = retainedFailures(key, at: now)
    kept.append(now)
    failures[key] = kept
    let inWindow = kept.reduce(0) { count, recorded in
      let age = now - recorded
      return count + (age >= .zero && age <= Self.failureWindow ? 1 : 0)
    }
    if inWindow >= 2 {
      let until = now + Self.repeatedFailureCooldown
      if let existing = repeatedCooldownUntil[key] {
        repeatedCooldownUntil[key] = max(existing, until)
      } else {
        repeatedCooldownUntil[key] = until
      }
    }
  }

  /// The median of the path's samples in milliseconds, or nil before the first.
  func rtt(_ key: String) -> Double? {
    guard let kept = times[key], !kept.isEmpty else { return nil }
    let sorted = kept.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
  }

  /// Jitter penalty derived from recent RTT samples on `key`.
  func jitterPenalty(_ key: String) -> Double {
    guard let kept = times[key], !kept.isEmpty else { return 0 }
    return Self.jitterPenalty(for: kept)
  }

  /// Number of failures on `key` within `failureWindow` (10 min).
  func recentFailureCount(_ key: String, at now: ContinuousClock.Instant = .now) -> Int {
    retainedFailures(key, at: now).reduce(0) { count, recorded in
      let age = now - recorded
      return count + (age >= .zero && age <= Self.failureWindow ? 1 : 0)
    }
  }

  /// True when >= 2 failures within `failureWindow` triggered an active 15-minute cooldown.
  func isRepeatedFailureCoolingDown(_ key: String, at now: ContinuousClock.Instant = .now) -> Bool {
    guard let until = repeatedCooldownUntil[key] else { return false }
    return now < until
  }

  /// True when `key` should be deprioritized on reconnect: within 90s of its last failure, or
  /// within 15m of a repeated failure (>= 2 failures within 10m).
  func isCoolingDown(_ key: String, at now: ContinuousClock.Instant = .now) -> Bool {
    if isRepeatedFailureCoolingDown(key, at: now) { return true }
    guard let last = retainedFailures(key, at: now).last else { return false }
    let age = now - last
    return age >= .zero && age < Self.recentDropCooldown
  }

  /// Composite stability score of `path`, or nil when unknown. Lower is better.
  func score(_ path: PathRef, at now: ContinuousClock.Instant = .now) -> Double? {
    guard let rtt = rtt(path.key) else { return nil }
    let base =
      Self.effectiveRtt(rtt)
      + jitterPenalty(path.key)
      + Self.failurePenalty(for: recentFailureCount(path.key, at: now))
    if path.relay {
      let loadPenalty = path.penaltyMs > 0 ? Double(path.penaltyMs) : 0
      return base + loadPenalty
    }
    return base / Self.noRelayMargin
  }

  /// The paths best first; those whose score is unknown last, in the order given.
  func rank(_ paths: [PathRef], at now: ContinuousClock.Instant = .now) -> [PathRef] {
    paths.enumerated()
      .map { (path: $0.element, order: $0.offset, score: score($0.element, at: now)) }
      .sorted { a, b in
        switch (a.score, b.score) {
        case (let x?, let y?) where x != y: x < y
        case (nil, _?): false
        case (_?, nil): true
        default: a.order < b.order
        }
      }
      .map(\.path)
  }

  /// Whether to move from `current` to `best`: off a failing path, or to one clearly better by score.
  func shouldMove(
    from current: PathRef, to best: PathRef, failing: Bool, at now: ContinuousClock.Instant = .now
  ) -> Bool {
    guard best.key != current.key else { return false }
    if failing { return true }
    guard let to = score(best, at: now) else { return false }
    guard let from = score(current, at: now) else { return true }
    return to <= from * Self.moveRatio && (from - to) >= Self.minMoveGain
  }

  private func retainedFailures(_ key: String, at now: ContinuousClock.Instant) -> [ContinuousClock.Instant] {
    (failures[key] ?? []).filter { recorded in
      let age = now - recorded
      return age >= .zero && age <= Self.repeatedFailureCooldown
    }
  }
}

/// 路径比较冷却调度器（对应主机 `paths.ts` 的 `CompareTimer` 与 `ios#330`）：
/// 仅因单次保活 ping 超过中位数两倍而触发的路径比较，距离上一次比较至少间隔 `slowGap`（默认 2 分钟）；
/// 未满间隔时延迟排到满间隔时刻再比。网络切换、回到前台或当前路径失败等主动事件不受冷却限制（零等待）。
struct CompareSchedule: Sendable {
  /// 单次慢 ping 触发路径比较的默认最小间隔（120 秒）。
  static let slowCompareGap: Duration = .seconds(120)

  let slowGap: Duration
  private(set) var lastStartedAt: ContinuousClock.Instant?

  init(slowGap: Duration = Self.slowCompareGap) {
    self.slowGap = slowGap
  }

  /// 记录一次路径比较正式开始探测的时间。
  mutating func started(at now: ContinuousClock.Instant = .now) {
    lastStartedAt = now
  }

  /// 计算由单次慢 ping 触发路径比较时的等待时长：未满 `slowGap` 则返回剩余冷却时间，否则立刻返回 `.zero`。
  func slowPingDelay(at now: ContinuousClock.Instant = .now) -> Duration {
    guard let lastStartedAt else { return .zero }
    let elapsed = now - lastStartedAt
    return elapsed >= slowGap ? .zero : slowGap - elapsed
  }

  /// 计算主动事件（切网、回到前台、当前路径失败）的延迟：始终零等待。
  func immediateDelay() -> Duration { .zero }
}

extension HostReach {
  /// The key that names the path when ranking.
  var pathKey: String {
    switch self {
    case .direct(let address): "direct \(address.key)"
    case .relay(let origin, _, _, _): "relay \(origin)"
    case .missed: "missed"
    }
  }

  var isRelay: Bool {
    if case .relay = self { true } else { false }
  }
}
