import Testing

@testable import KettuKit

/// Whose retention applies to a cache with no lifetime of its own, as the desktop has it.
@Suite struct PromptCacheExpiryTests {
  private static let minute = 60_000.0

  private func ttl(_ agent: String, _ model: String?, account: String? = nil) -> Double? {
    CacheExpiry(
      agentId: agent, cache: PromptCache(lastRequestAt: 1_000, ttl: nil), model: model,
      account: account.map { AgentAccount(kind: $0, label: "") }
    )?.ttl
  }

  @Test func keepsTheLifetimeTheAgentReports() throws {
    let expiry = try #require(
      CacheExpiry(
        agentId: "claude-code", cache: PromptCache(lastRequestAt: 1_000, ttl: 60 * Self.minute), model: "opus",
        account: nil))
    #expect(!expiry.estimate)
    #expect(expiry.expiresAt == 1_000 + 60 * Self.minute)
    #expect(PromptCacheSnapshot(expiry: expiry).reportedExpiry == expiry)
  }

  @Test func estimatesFromTheProvider() throws {
    #expect(ttl("claude-code", nil) == 5 * Self.minute)
    #expect(ttl("claude-code~work", "sonnet[1m]") == 5 * Self.minute)
    #expect(ttl("claude-code", "claude-opus-5-6") == 5 * Self.minute)
    #expect(ttl("codex", "gpt-6", account: "account") == 30 * Self.minute)
    #expect(ttl("codex", "gpt-5.1", account: "api_key") == 5 * Self.minute)
    #expect(ttl("antigravity", "claude-sonnet-5-6") == 5 * Self.minute)
    #expect(ttl("antigravity", "gemini-4-neon") == 60 * Self.minute)
    #expect(ttl("gemini", "auto-gemini-3") == 60 * Self.minute)
    #expect(ttl("pi", "openai-codex/gpt-6") == 30 * Self.minute)
    #expect(ttl("opencode", "google-vertex/gemini-4-neon") == 60 * Self.minute)

    let cache = PromptCache(lastRequestAt: 1_000, ttl: nil)
    let expiry = try #require(CacheExpiry(agentId: "claude-code", cache: cache, model: nil, account: nil))
    #expect(expiry.estimate)
    #expect(PromptCacheSnapshot(expiry: expiry).reportedExpiry == nil)
  }

  @Test func saysNothingWhenNoProviderIsKnown() {
    #expect(ttl("claude-code", "opus", account: "gateway") == nil)
    #expect(ttl("claude-code", "glm-5") == nil)
    #expect(ttl("codex", "gpt-6", account: "gateway") == nil)
    #expect(ttl("gemini", "pro", account: "gateway") == nil)
    #expect(ttl("opencode", "google/gemma-4") == nil)
    #expect(ttl("antigravity", nil) == nil)
  }
}
