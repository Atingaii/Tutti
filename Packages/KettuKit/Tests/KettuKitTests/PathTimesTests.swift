import Foundation
import Testing

@testable import KettuKit

@Suite struct PathRanking {
  private let direct = PathRef(key: "direct 192.168.1.20 47123", relay: false)
  private let relay = PathRef(key: "relay https://relay.kettu.sh", relay: true)
  private let region = PathRef(key: "relay https://hk-1.relay.kettu.sh", relay: true)

  @Test func takesTheMedianOfTheLastFiveSamples() {
    var times = PathTimes()
    #expect(times.rtt(relay.key) == nil)
    for ms in [10, 20, 30, 40, 50, 60] { times.sample(relay.key, .milliseconds(ms)) }
    #expect(times.rtt(relay.key) == 40)
    var even = PathTimes()
    even.sample(direct.key, .milliseconds(10))
    even.sample(direct.key, .milliseconds(30))
    #expect(even.rtt(direct.key) == 20)
  }

  @Test func saysWhenASampleIsOverTwiceTheMedian() {
    var times = PathTimes()
    #expect(times.sample(relay.key, .milliseconds(40)) == false)
    #expect(times.sample(relay.key, .milliseconds(80)) == false)
    #expect(times.sample(relay.key, .milliseconds(121)) == true)
  }

  @Test func compressesRttInsideSweetSpotAndStaysLinearAboveIt() {
    #expect(PathTimes.sweetSpotRttMs == 150)
    #expect(PathTimes.sweetSpotSlope == 0.35)
    #expect(PathTimes.effectiveRtt(0) == 0)
    #expect(abs(PathTimes.effectiveRtt(35) - 12.25) < 1e-6)
    #expect(abs(PathTimes.effectiveRtt(100) - 35) < 1e-6)
    #expect(abs(PathTimes.effectiveRtt(150) - 52.5) < 1e-6)
    #expect(abs(PathTimes.effectiveRtt(151) - 53.5) < 1e-6)
    #expect(abs(PathTimes.effectiveRtt(250) - 152.5) < 1e-6)
  }

  @Test func computesJitterPenaltyAboveThresholdAndCapsAtMax() {
    #expect(PathTimes.jitterThresholdMs == 80)
    #expect(PathTimes.jitterWeight == 0.5)
    #expect(PathTimes.maxJitterPenaltyMs == 300)
    #expect(PathTimes.jitterPenalty(for: []) == 0)
    #expect(PathTimes.jitterPenalty(for: [40]) == 0)
    #expect(PathTimes.jitterPenalty(for: [20, 30, 30, 40, 110]) == 0)
    #expect(abs(PathTimes.jitterPenalty(for: [20, 30, 30, 40, 190]) - 40) < 1e-6)
    #expect(PathTimes.jitterPenalty(for: [20, 20, 20, 20, 900]) == 300)
  }

  @Test func appliesFixedStepFailurePenaltiesUpToThreeSteps() {
    #expect(PathTimes.failureBasePenaltyMs == 120)
    #expect(PathTimes.failurePenalty(for: 0) == 0)
    #expect(PathTimes.failurePenalty(for: 1) == 120)
    #expect(PathTimes.failurePenalty(for: 2) == 240)
    #expect(PathTimes.failurePenalty(for: 3) == 480)
    #expect(PathTimes.failurePenalty(for: 4) == 480)

    let now = ContinuousClock.now
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(10))
    let base = PathTimes.effectiveRtt(10)
    times.failed(relay.key, at: now)
    #expect(abs((times.score(relay, at: now) ?? 0) - (base + 120)) < 1e-6)
    times.failed(relay.key, at: now)
    #expect(abs((times.score(relay, at: now) ?? 0) - (base + 240)) < 1e-6)
    for _ in 0..<3 { times.failed(relay.key, at: now) }
    #expect(abs((times.score(relay, at: now) ?? 0) - (base + 480)) < 1e-6)
    // Failures older than ten minutes no longer count toward score penalty.
    #expect(abs((times.score(relay, at: now + .seconds(601)) ?? 0) - base) < 1e-6)
  }

  @Test func tracksSingleDropAndRepeatedFailureCooldowns() {
    let t0 = ContinuousClock.now
    var times = PathTimes()
    #expect(times.recentFailureCount(region.key, at: t0) == 0)
    #expect(!times.isCoolingDown(region.key, at: t0))
    #expect(!times.isRepeatedFailureCoolingDown(region.key, at: t0))

    // First failure activates 90s drop cooldown without repeated-failure cooldown.
    times.failed(region.key, at: t0)
    #expect(times.recentFailureCount(region.key, at: t0) == 1)
    #expect(times.isCoolingDown(region.key, at: t0))
    #expect(!times.isRepeatedFailureCoolingDown(region.key, at: t0))
    #expect(times.isCoolingDown(region.key, at: t0 + .seconds(89)))
    #expect(!times.isCoolingDown(region.key, at: t0 + .seconds(90)))
    #expect(times.recentFailureCount(region.key, at: t0 + .seconds(90)) == 1)

    // Second failure 8 minutes later (within 10m window) starts a full 15m cooldown.
    let t2 = t0 + .seconds(8 * 60)
    times.failed(region.key, at: t2)
    #expect(times.recentFailureCount(region.key, at: t2) == 2)
    #expect(times.isCoolingDown(region.key, at: t2))
    #expect(times.isRepeatedFailureCoolingDown(region.key, at: t2))

    // 12 minutes after second failure: 10m failureWindow expired (count == 0), yet 15m cooldown stays active.
    let t12 = t2 + .seconds(12 * 60)
    #expect(times.recentFailureCount(region.key, at: t12) == 0)
    #expect(times.isRepeatedFailureCoolingDown(region.key, at: t12))
    #expect(times.isCoolingDown(region.key, at: t12))

    // Exactly 15 minutes after second failure: repeated-failure cooldown expires.
    let t15 = t2 + .seconds(15 * 60)
    #expect(!times.isRepeatedFailureCoolingDown(region.key, at: t15))
    #expect(!times.isCoolingDown(region.key, at: t15))

    // Two failures spaced > 10m apart only trigger the 90s single-drop cooldown.
    let other = "relay https://bj-1.relay.kettu.sh"
    times.failed(other, at: t0)
    let afterWindow = t0 + .seconds(601)
    times.failed(other, at: afterWindow)
    #expect(times.recentFailureCount(other, at: afterWindow) == 1)
    #expect(!times.isRepeatedFailureCoolingDown(other, at: afterWindow))
    #expect(times.isCoolingDown(other, at: afterWindow))
    #expect(!times.isCoolingDown(other, at: afterWindow + .seconds(90)))
  }

  @Test func scoresRelayAndDirectPathsWithPenaltyJitterFailuresAndMargin() {
    let now = ContinuousClock.now
    var times = PathTimes()
    for _ in 0..<5 { times.sample("relay hot", .milliseconds(35)) }
    for _ in 0..<5 { times.sample("relay overseas", .milliseconds(140)) }
    for ms in [30, 30, 30, 30, 210] { times.sample("relay jittery", .milliseconds(ms)) }
    times.sample(direct.key, .milliseconds(100))

    let hot = PathRef(key: "relay hot", relay: true)
    let hotLoaded = PathRef(key: "relay hot", relay: true, penaltyMs: 150)
    let overseas = PathRef(key: "relay overseas", relay: true)
    let jittery = PathRef(key: "relay jittery", relay: true)
    let directWithIgnoredPenalty = PathRef(key: direct.key, relay: false, penaltyMs: 400)

    #expect(abs((times.score(hot, at: now) ?? 0) - 12.25) < 1e-6)
    #expect(abs((times.score(hotLoaded, at: now) ?? 0) - 162.25) < 1e-6)
    #expect(abs((times.score(overseas, at: now) ?? 0) - 49.0) < 1e-6)
    // median=30, max=210 -> jitter=180 -> penalty=(180-80)*0.5=50; effectiveRtt(30)=10.5 -> 60.5
    #expect(abs((times.score(jittery, at: now) ?? 0) - 60.5) < 1e-6)
    // Direct ignores relay penaltyMs and divides by noRelayMargin.
    #expect(abs((times.score(directWithIgnoredPenalty, at: now) ?? 0) - (PathTimes.effectiveRtt(100) / 1.2)) < 1e-6)

    // Single failure pushes 35ms hot relay (+120 => 132.25) behind healthy 140ms overseas (49.0).
    times.failed(hot.key, at: now)
    #expect(times.rank([hot, overseas], at: now) == [overseas, hot])
    #expect(times.shouldMove(from: hot, to: overseas, failing: false, at: now))

    // Even after failure window expires, penaltyMs=150 moves off hot onto healthy overseas.
    let later = now + .seconds(601)
    #expect(times.shouldMove(from: hotLoaded, to: overseas, failing: false, at: later))
  }

  @Test func ranksAPathWithoutARelayFirstWhenRoundTripsAreClose() {
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(100))
    times.sample(direct.key, .milliseconds(115))
    #expect(times.rank([relay, direct]) == [direct, relay])
    var slower = PathTimes()
    slower.sample(relay.key, .milliseconds(100))
    slower.sample(direct.key, .milliseconds(130))
    #expect(slower.rank([direct, relay]) == [relay, direct])
  }

  @Test func ranksPathsWithoutARoundTripLastInTheirOrder() {
    var times = PathTimes()
    times.sample(region.key, .milliseconds(50))
    #expect(times.rank([direct, relay, region]) == [region, direct, relay])
  }

  @Test func movesOnlyWithCompositeScoreRatioAndMinMoveGainHysteresis() {
    #expect(PathTimes.minMoveGain == 25)
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(100))  // effectiveRtt = 35.0
    times.sample(region.key, .milliseconds(40))  // effectiveRtt = 14.0 (ratio 0.4 <= 0.7, gain 21 < 25)
    times.sample(direct.key, .milliseconds(10))  // score = 3.5 / 1.2 = 2.917 (ratio <= 0.7, gain 32.08 >= 25)

    #expect(!times.shouldMove(from: relay, to: region, failing: false))
    #expect(times.shouldMove(from: relay, to: region, failing: true))
    #expect(times.shouldMove(from: relay, to: direct, failing: false))
    #expect(!times.shouldMove(from: relay, to: relay, failing: true))
    // Without a score for the best path there is nothing to compare; without one for the current,
    // any measured path is better.
    let unknown = PathRef(key: "direct 10.0.0.2 47123", relay: false)
    #expect(!times.shouldMove(from: relay, to: unknown, failing: false))
    #expect(times.shouldMove(from: unknown, to: relay, failing: false))
  }

  @Test func enforcesTwoMinuteCooldownAfterLastCompareOnlyForSlowPing() {
    let t0 = ContinuousClock.now
    var schedule = CompareSchedule()
    #expect(schedule.slowGap == .seconds(120))
    // 从未比较过时，首次慢 ping 立即触发
    #expect(schedule.slowPingDelay(at: t0) == .zero)

    // 一次比较在 t0 开始后，30 秒内再次慢 ping 必须延迟到满 120 秒（即剩余 90 秒）
    schedule.started(at: t0)
    #expect(schedule.slowPingDelay(at: t0 + .seconds(30)) == .seconds(90))
    #expect(schedule.slowPingDelay(at: t0 + .seconds(119)) == .seconds(1))
    // 达到或超过 120 秒后立刻允许再次比较
    #expect(schedule.slowPingDelay(at: t0 + .seconds(120)) == .zero)
    #expect(schedule.slowPingDelay(at: t0 + .seconds(180)) == .zero)

    // 切网、回到前台、路径失败等主动事件始终零等待，不受 2 分钟冷却限制
    #expect(schedule.immediateDelay() == .zero)
  }

  @Test func identifiesPrivateLANAndPublicDirectAddressesForCellularFiltering() {
    // 私有 IPv4、链路本地、回环、ULA IPv6、链路本地 IPv6、IPv4 映射私网与 .local 域名均跳过
    for host in [
      "10.0.0.1", "172.16.0.5", "172.31.255.254", "192.168.1.20", "169.254.10.2", "127.0.0.1",
      "fd12:3456:789a::1", "fc00::1", "fe80::1%en0", "[fd00::42]", "::1", "::ffff:192.168.1.8",
      "studio.local", "Studio.LOCAL.", "localhost",
    ] {
      #expect(DirectAddress(host: host, port: 47123).isPrivateLAN == true, "预期 \(host) 被识别为私有局域网地址")
    }

    // 公网 IPv4、非私有 172 段、公网 IPv6、公网域名均保留直连尝试
    for host in [
      "203.0.113.7", "172.15.0.1", "172.32.0.1", "1.1.1.1", "2606:4700:4700::1111", "frp.example.com",
    ] {
      #expect(DirectAddress(host: host, port: 47123).isPrivateLAN == false, "预期 \(host) 保留为公网地址")
    }
  }
}
