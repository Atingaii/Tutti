import Foundation

// When a session's prompt cache expires: from the lifetime the agent's own transcript gives,
// else estimated from the shortest retention the agent's provider documents for its model.
// Also resolves measured cache hit rates from the latest completed request or cumulative session
// token totals, matching desktop `src/shared/prompt-cache.ts` and Android `PromptCache.kt`.

/// A session's prompt cache and, when its lifetime is known or estimated, when it expires.
public struct CacheExpiry: Hashable, Sendable {
  public var lastRequestAt: Double
  /// How long the cache lasts after a request, or nil when nothing says.
  public var ttl: Double?
  public var expiresAt: Double?
  /// The lifetime is the provider's documented minimum, not the agent's own.
  public var estimate: Bool

  public enum Phase: Hashable, Sendable { case warm, ending, expired }

  private static let minute = 60_000.0
  private static let hour = 60 * minute

  /// `model` is the session's model option and `account` the one its agent last reported.
  public init?(agentId: String, cache: PromptCache?, model: String?, account: AgentAccount?) {
    guard !agentId.isEmpty, let cache, cache.lastRequestAt.isFinite, cache.lastRequestAt > 0 else { return nil }
    lastRequestAt = cache.lastRequestAt
    if let ttl = cache.ttl {
      guard ttl.isFinite, ttl > 0 else { return nil }
      self.ttl = ttl
      expiresAt = cache.lastRequestAt + ttl
      estimate = false
    } else if let documented = Self.documentedTtl(Self.provider(agentId, model, account), model) {
      ttl = documented
      expiresAt = cache.lastRequestAt + documented
      estimate = true
    } else {
      ttl = nil
      expiresAt = nil
      estimate = false
    }
  }

  /// From the session's own usage and model option.
  public init?(session: SessionView, account: AgentAccount?) {
    self.init(session: session, summary: nil, account: account)
  }

  /// From a session view and optional summary fallback when `SessionView` has not yet populated
  /// cache or model metadata.
  public init?(session: SessionView?, summary: SessionSummary?, account: AgentAccount?) {
    guard let agentId = session?.agentId ?? summary?.agentId else { return nil }
    let cache = session?.usage?.cache ?? summary?.cache
    let modelFromConfig = session?.config.first { $0.category == .model }.flatMap {
      if case .string(let value) = $0.value { value } else { nil }
    }
    let model = modelFromConfig ?? summary?.model
    self.init(agentId: agentId, cache: cache, model: model, account: account)
  }

  /// Below this many tokens read again, an expired cache costs too little to warn about.
  public static let noticeMinTokens = 20_000

  /// True when the cache has a known or provider-estimated TTL and expiry timestamp.
  public var hasKnownExpiry: Bool {
    ttl != nil && expiresAt != nil
  }

  /// Remaining lifetime in milliseconds at `now`, clamped to at least 0.
  public func remainingMs(now: Double) -> Double {
    guard let expiresAt else { return 0 }
    return max(0, expiresAt - now)
  }

  /// Fraction of TTL remaining at `now`, clamped to `0...1`.
  public func remainingShare(now: Double) -> Double {
    guard let ttl, ttl > 0, expiresAt != nil else { return 0 }
    return min(1, max(0, remainingMs(now: now) / ttl))
  }

  /// The cache's last minutes, when the session warns: five of an hour, one of less.
  public static func endingWindow(_ ttl: Double) -> Double {
    ttl >= hour ? 5 * minute : minute
  }

  /// The phase at `now`; nil while the lifetime is unknown.
  public func phase(now: Double) -> Phase? {
    guard let ttl, let expiresAt else { return nil }
    if now >= expiresAt { return .expired }
    return expiresAt - now <= Self.endingWindow(ttl) ? .ending : .warm
  }

  /// How long until the phase changes, or nil once the cache has expired or without a lifetime.
  public func nextPhaseIn(now: Double) -> Double? {
    guard let ttl, let expiresAt else { return nil }
    let left = expiresAt - now
    if left <= 0 { return nil }
    let ending = Self.endingWindow(ttl)
    return left > ending ? left - ending : left
  }

  /// Next UI refresh delay in milliseconds for a live countdown, or nil once expired or unknown.
  public func nextTickDelayMs(now: Double) -> Double? {
    guard let expiresAt else { return nil }
    let remaining = expiresAt - now
    guard remaining > 0 else { return nil }
    if remaining <= PromptCacheFormatting.secondsThresholdMs {
      let modSec = remaining.truncatingRemainder(dividingBy: 1_000)
      let wait = modSec == 0 ? 1_000 : modSec
      return min(1_000, max(200, wait))
    }
    let modMin = remaining.truncatingRemainder(dividingBy: Self.minute)
    let toNextMinute = (modMin == 0 ? Self.minute : modMin) + 50
    let toSecondsBoundary = (remaining - PromptCacheFormatting.secondsThresholdMs) + 50
    return max(250, min(toNextMinute, min(toSecondsBoundary, PromptCacheFormatting.maxCoarseTickMs)))
  }

  /// Harness identifier before any custom account suffix (`codex~work` -> `codex`).
  static func harness(of agentId: String) -> String {
    String(agentId.prefix { $0 != "~" })
  }

  /// The shortest time a provider documents keeping a prompt cache after its last use, or nil.
  /// Checked on 2026-10-24: OpenAI keeps it at least 30 minutes for GPT-5.5 and later, and 5 to
  /// 10 minutes of inactivity for earlier models; Anthropic 5 minutes unless a request asks for
  /// an hour. Google manages Gemini's implicit cache with no fixed lifetime, so an hour stands in
  /// as a careful ceiling.
  static func documentedTtl(_ provider: String?, _ model: String?) -> Double? {
    switch provider {
    case "anthropic": 5 * minute
    case "google": hour
    case "openai": model.map(isGpt55OrLater) == true ? 30 * minute : 5 * minute
    default: nil
    }
  }

  /// From the version in the model's name, after OpenCode's provider if any: "gpt-5.6-sol/high",
  /// "openai/gpt-6".
  static func isGpt55OrLater(_ model: String) -> Bool {
    var name = Substring(model)
    if let slash = name.firstIndex(of: "/"), name[..<slash].isEmpty == false,
      name[name.index(after: slash)...].lowercased().hasPrefix("gpt-")
    {
      name = name[name.index(after: slash)...]
    }
    guard name.lowercased().hasPrefix("gpt-") else { return false }
    let version = name.dropFirst(4)
    let majorText = version.prefix(while: \.isNumber)
    guard let major = Int(majorText) else { return false }
    var minor = 0
    let rest = version.dropFirst(majorText.count)
    if rest.first == "." { minor = Int(rest.dropFirst().prefix(while: \.isNumber)) ?? 0 }
    return major > 5 || (major == 5 && minor >= 5)
  }

  /// Matches `claude-...` or `provider/claude-...` case-insensitively.
  static func isClaudeModel(_ model: String) -> Bool { modelName(model).hasPrefix("claude-") }

  /// Matches `gemini-...` or `provider/gemini-...` case-insensitively.
  static func isGeminiModel(_ model: String) -> Bool { modelName(model).hasPrefix("gemini-") }

  /// The model's own name in lower case, after the provider if any.
  private static func modelName(_ model: String) -> String {
    guard let slash = model.firstIndex(of: "/"), slash > model.startIndex else { return model.lowercased() }
    return model[model.index(after: slash)...].lowercased()
  }

  /// Claude Code's own model aliases, such as "default", "opus" and "sonnet[1m]".
  static func isClaudeCodeAlias(_ model: String) -> Bool {
    var name = Substring(model.lowercased())
    if name.hasSuffix("]"), let bracket = name.firstIndex(of: "[") { name = name[..<bracket] }
    return ["default", "opus", "sonnet", "haiku", "fable", "opusplan"].contains(name)
  }

  /// Gemini CLI's own model aliases, such as "auto", "auto-gemini-3", "pro" and "flash-lite".
  static func isGeminiCliAlias(_ model: String) -> Bool {
    let name = model.lowercased()
    if ["auto", "pro", "flash", "flash-lite"].contains(name) { return true }
    guard name.hasPrefix("auto-gemini-") else { return false }
    let version = name.dropFirst("auto-gemini-".count)
    return !version.isEmpty && version.allSatisfy { $0 == "." || ("0"..."9").contains($0) }
  }

  /// The provider whose retention applies. Claude Code runs on Anthropic's prompt cache unless a
  /// gateway points it at another model. codex-acp reports a model provider other than OpenAI as a
  /// gateway account, and Bedrock as an external one, so Codex is OpenAI only on a ChatGPT account
  /// or an OpenAI API key. Antigravity runs Claude models on Anthropic's prompt cache and Gemini
  /// models on Google's, as Gemini CLI does without a gateway. OpenCode and Pi name the provider in
  /// the model, where Google's also serve models that are not Gemini.
  static func provider(_ agentId: String, _ model: String?, _ account: AgentAccount?) -> String? {
    switch harness(of: agentId) {
    case "claude-code":
      guard account?.kind != "gateway" else { return nil }
      return model.map { isClaudeModel($0) || isClaudeCodeAlias($0) } ?? true ? "anthropic" : nil
    case "codex":
      return account?.kind == "account" || account?.kind == "api_key" ? "openai" : nil
    case "antigravity":
      guard let model else { return nil }
      return isClaudeModel(model) ? "anthropic" : isGeminiModel(model) ? "google" : nil
    case "gemini":
      guard account?.kind != "gateway" else { return nil }
      return model.map { isGeminiModel($0) || isGeminiCliAlias($0) } ?? true ? "google" : nil
    case "opencode", "pi":
      guard let model, let slash = model.firstIndex(of: "/"), slash > model.startIndex else { return nil }
      let provider = model[..<slash].lowercased()
      switch provider {
      case "openai-codex": return "openai"
      case "google", "google-vertex", "google-gemini-cli", "gemini": return isGeminiModel(model) ? "google" : nil
      default: return provider
      }
    default:
      return nil
    }
  }
}

/// Measured prompt cache hit breakdown from either the latest completed request or cumulative
/// session token totals.
public struct PromptCacheHit: Hashable, Sendable {
  public enum Source: Hashable, Sendable {
    case lastRequest
    case sessionTotals
  }

  /// Epoch milliseconds of the latest request when `source` is `.lastRequest`, else nil.
  public var at: Double?
  public var cacheRead: Int
  public var cacheWrite: Int?
  public var uncachedInput: Int
  public var totalInput: Int
  /// Share of total input served from cache (`cacheRead / totalInput`), clamped to `0...1`.
  public var share: Double
  public var source: Source

  public init(
    at: Double?,
    cacheRead: Int,
    cacheWrite: Int?,
    uncachedInput: Int,
    totalInput: Int,
    share: Double,
    source: Source
  ) {
    self.at = at
    self.cacheRead = cacheRead
    self.cacheWrite = cacheWrite
    self.uncachedInput = uncachedInput
    self.totalInput = totalInput
    self.share = share
    self.source = source
  }

  /// Rounded whole-percent hit rate in `0...100`.
  public var percent: Int {
    min(100, max(0, Int((share * 100).rounded())))
  }

  /// Computes prompt cache hit breakdown from a completed `LastRequest`, matching desktop
  /// `cacheHitOf`. Returns nil while the request is still running (`output == nil`), when
  /// input/cache-read counts are missing or negative, or when total input is not positive.
  public static func from(_ lastRequest: LastRequest?) -> PromptCacheHit? {
    guard
      let lastRequest,
      lastRequest.output != nil,
      let uncachedInput = lastRequest.input,
      let cacheRead = lastRequest.cacheRead
    else {
      return nil
    }
    let cacheWrite = lastRequest.cacheWrite
    guard uncachedInput >= 0, cacheRead >= 0, (cacheWrite ?? 0) >= 0 else { return nil }
    let total64 = Int64(uncachedInput) + Int64(cacheRead) + Int64(cacheWrite ?? 0)
    guard total64 > 0 else { return nil }
    let totalInput = Int(min(total64, Int64(Int.max)))
    let at = (lastRequest.at.isFinite && lastRequest.at > 0) ? lastRequest.at : nil
    let share = min(1, max(0, Double(cacheRead) / Double(total64)))
    return PromptCacheHit(
      at: at,
      cacheRead: cacheRead,
      cacheWrite: cacheWrite,
      uncachedInput: uncachedInput,
      totalInput: totalInput,
      share: share,
      source: .lastRequest
    )
  }

  /// Computes prompt cache hit breakdown from cumulative `TokenTotals` as a fallback when no
  /// ephemeral `LastRequest` is available (for example after reopening a session).
  public static func from(_ tokens: TokenTotals?) -> PromptCacheHit? {
    guard let tokens, let cacheRead = tokens.cacheRead else { return nil }
    let uncachedInput = tokens.input
    let cacheWrite = tokens.cacheWrite
    guard uncachedInput >= 0, cacheRead >= 0, (cacheWrite ?? 0) >= 0 else { return nil }
    let total64 = Int64(uncachedInput) + Int64(cacheRead) + Int64(cacheWrite ?? 0)
    guard total64 > 0 else { return nil }
    let totalInput = Int(min(total64, Int64(Int.max)))
    let share = min(1, max(0, Double(cacheRead) / Double(total64)))
    return PromptCacheHit(
      at: nil,
      cacheRead: cacheRead,
      cacheWrite: cacheWrite,
      uncachedInput: uncachedInput,
      totalInput: totalInput,
      share: share,
      source: .sessionTotals
    )
  }

  /// Resolves the best available cache hit breakdown for `session`, preferring
  /// `session.lastRequest` and falling back to `session.usage?.tokens`.
  public static func resolve(session: SessionView?) -> PromptCacheHit? {
    guard let session else { return nil }
    return from(session.lastRequest) ?? from(session.usage?.tokens)
  }
}

/// Combined prompt cache state for a session used by composer footer and context details surfaces.
public struct PromptCacheSnapshot: Hashable, Sendable {
  /// Known prompt cache expiry (always has non-nil `ttl` and `expiresAt`), or nil for
  /// server-managed dynamic-lifetime models.
  public var expiry: CacheExpiry?
  /// `expiry` when the agent itself reports the lifetime. An estimated one would put a misleading
  /// clock on the composer's tray.
  public var reportedExpiry: CacheExpiry? { expiry?.estimate == false ? expiry : nil }
  public var hit: PromptCacheHit?
  public var drop: PromptCacheDrop?
  /// Context tokens that would be re-read at full price once a timed cache expires.
  public var cachedContextTokens: Int
  /// Best available timestamp of the last request in milliseconds since 1970.
  public var lastRequestAt: Double?

  public init(
    expiry: CacheExpiry? = nil,
    hit: PromptCacheHit? = nil,
    drop: PromptCacheDrop? = nil,
    cachedContextTokens: Int = 0,
    lastRequestAt: Double? = nil
  ) {
    self.expiry = expiry?.hasKnownExpiry == true ? expiry : nil
    self.hit = hit
    self.drop = drop
    self.cachedContextTokens = max(0, cachedContextTokens)
    self.lastRequestAt = lastRequestAt ?? hit?.at ?? self.expiry?.lastRequestAt
  }

  /// True when the session carries at least a known TTL expiry or a valid cache hit rate.
  public var hasAnyData: Bool {
    expiry != nil || hit != nil
  }

  /// Resolves the unified prompt cache snapshot for a session view, optional summary, and account.
  public static func resolve(
    session: SessionView?,
    summary: SessionSummary? = nil,
    account: AgentAccount? = nil
  ) -> PromptCacheSnapshot {
    let rawExpiry = CacheExpiry(session: session, summary: summary, account: account)
    let knownExpiry = rawExpiry?.hasKnownExpiry == true ? rawExpiry : nil
    let hit = PromptCacheHit.resolve(session: session)
    let rawCacheAt = (session?.usage?.cache ?? summary?.cache)?.lastRequestAt
    let validRawAt = (rawCacheAt.map { $0.isFinite && $0 > 0 } == true) ? rawCacheAt : nil
    return PromptCacheSnapshot(
      expiry: knownExpiry,
      hit: hit,
      drop: session?.cacheDrop,
      cachedContextTokens: max(0, session?.usage?.used ?? 0),
      lastRequestAt: hit?.at ?? knownExpiry?.lastRequestAt ?? validRawAt
    )
  }
}

/// Structured retention duration of a timed prompt cache for localized formatting.
public struct PromptCacheLifetime: Hashable, Sendable {
  public enum Unit: Hashable, Sendable {
    case minutes
    case hours
  }

  public var count: Int
  public var unit: Unit
  public var estimate: Bool

  public init(count: Int, unit: Unit, estimate: Bool) {
    self.count = count
    self.unit = unit
    self.estimate = estimate
  }
}

/// Pure formatting helpers for prompt cache countdowns, retention durations, and timestamps.
public enum PromptCacheFormatting {
  public static let minuteMs = 60_000.0
  public static let hourMs = 60 * minuteMs
  public static let secondsThresholdMs = 5 * minuteMs
  public static let maxCoarseTickMs = 15_000.0

  /// Compact remaining cache lifetime for the composer footer pill:
  /// `m:ss` (rounded up) within 5 minutes, else whole minutes (`42m`) or exact whole hours (`1h`).
  public static func countdown(_ remainingMs: Double) -> String {
    let clamped = max(0, remainingMs)
    if clamped > secondsThresholdMs {
      let mins = Int((clamped / minuteMs).rounded(.down))
      if mins >= 60 && mins % 60 == 0 {
        return "\(mins / 60)h"
      }
      return "\(mins)m"
    }
    let totalSeconds = Int((clamped / 1_000).rounded(.up))
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return String(format: "%d:%02d", minutes, seconds)
  }

  /// Whole remaining minutes when strictly above the 5-minute countdown threshold, else nil so
  /// callers display the live `m:ss` countdown from `countdown(_:)`.
  public static func infoWholeMinutes(_ remainingMs: Double) -> Int? {
    let clamped = max(0, remainingMs)
    guard clamped > secondsThresholdMs else { return nil }
    return max(1, Int((clamped / minuteMs).rounded(.down)))
  }

  /// Structured TTL duration aligned with desktop `composer.json` wording.
  public static func lifetime(for expiry: CacheExpiry) -> PromptCacheLifetime? {
    guard let ttl = expiry.ttl, ttl.isFinite, ttl > 0 else { return nil }
    let ttlMs = Int64(ttl.rounded())
    let hourInt = Int64(hourMs)
    if ttlMs >= hourInt && ttlMs % hourInt == 0 {
      return PromptCacheLifetime(count: Int(ttlMs / hourInt), unit: .hours, estimate: expiry.estimate)
    }
    let minutes = max(1, Int((ttl / minuteMs).rounded()))
    return PromptCacheLifetime(count: minutes, unit: .minutes, estimate: expiry.estimate)
  }

  /// Formats an epoch millisecond timestamp as 24-hour clock time (`HH:mm`).
  public static func clockTime(_ epochMs: Double, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: Date(timeIntervalSince1970: epochMs / 1_000))
  }
}
