import Foundation
import KettuKit
import Testing

@Suite struct WidgetWindowSelectionTests {
  private let now = 1_700_000_000_000.0
  private let hour = 3_600_000.0

  private func makeAgent(
    id: String,
    name: String,
    harnessId: String? = nil,
    planLabel: String = "Google AI Pro",
    tier: String? = "Pro",
    limits: [JSONValue]
  ) throws -> AgentStatus {
    var obj: JSONObject = [
      "id": .string(id),
      "name": .string(name),
      "state": "available",
      "account": [
        "kind": "account",
        "label": .string(planLabel),
        "tier": tier.map(JSONValue.string) ?? .null,
        "email": "user@example.com",
      ],
      "limits": .array(limits),
    ]
    if let harnessId { obj["harnessId"] = .string(harnessId) }
    return try JSONValue.object(obj).decode(as: AgentStatus.self)
  }

  private func limitJSON(
    _ window: String,
    _ label: String,
    usedPercent: Double,
    resetsInHours: Double? = 4,
    state: String = "ok",
    models: [String]? = nil
  ) -> JSONValue {
    var obj: JSONObject = [
      "window": .string(window),
      "label": .string(label),
      "usedPercent": .double(usedPercent),
      "resetsAt": resetsInHours.map { .double(now + $0 * hour) } ?? .null,
      "state": .string(state),
      "observedAt": .double(now),
    ]
    if let models {
      obj["models"] = .array(models.map(JSONValue.string))
    }
    return .object(obj)
  }

  @Test func canonicalWindowSelectionIdsRoundTrip() {
    let samples: [WidgetWindowSelection] = [
      .dual,
      .fiveHour,
      .weekly,
      .other("monthly"),
      .scoped("Gemini", .dual),
      .scoped("Claude and GPT", .fiveHour),
      .scoped("Claude and GPT", .weekly),
      .scoped("Custom", .other, windowId: "30_day"),
    ]
    for sample in samples {
      #expect(WidgetWindowSelection(id: sample.id) == sample)
    }
    #expect(WidgetWindowSelection(id: "bogus") == nil)
    #expect(WidgetWindowSelection(id: "scope:|dual") == nil)
    #expect(WidgetWindowSelection.shortScope("Claude and GPT") == "Claude & GPT")
    #expect(WidgetWindowSelection.shortScope("GPT AND Claude") == "GPT & Claude")
    #expect(WidgetWindowSelection.compactScope("Claude and GPT") == "Claude/GPT")
    #expect(WidgetWindowSelection.compactScope("Claude & GPT") == "Claude/GPT")
  }

  @Test func antigravityUnpinnedKeepsSeparatePoolsAndAnchorsPrimaryToGeminiEvenWhenClaudeGptExhausted() throws {
    let agent = try makeAgent(
      id: "antigravity",
      name: "Google Antigravity",
      harnessId: "antigravity",
      planLabel: "Google AI Ultra",
      tier: "Ultra",
      limits: [
        limitJSON(
          "seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", usedPercent: 100, resetsInHours: 72,
          state: "reached", models: ["Claude Opus 4.6", "GPT-OSS 120B"]),
        limitJSON(
          "five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", usedPercent: 100, resetsInHours: 2,
          state: "reached", models: ["Claude Opus 4.6", "GPT-OSS 120B"]),
        limitJSON(
          "seven_day_gemini_models", "Weekly · Gemini Models", usedPercent: 12, resetsInHours: 96,
          models: ["Gemini 4 Neon", "Gemini 4 Carbon"]),
        limitJSON(
          "five_hour_gemini_models", "5-hour · Gemini Models", usedPercent: 5, resetsInHours: 3,
          models: ["Gemini 4 Neon", "Gemini 4 Carbon"]),
      ])
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [agent])], previous: nil, now: now)
    let account = try #require(snapshot.accounts.first)

    // Default option stays unpinned so selecting Antigravity in Edit Widget keeps all pools visible,
    // and per-pool choices always list Gemini ahead of Claude & GPT regardless of upstream order.
    let options = account.widgetWindowOptions(now: now)
    #expect(
      options == [
        .dual,
        .scoped("Gemini", .dual),
        .scoped("Gemini", .fiveHour),
        .scoped("Gemini", .weekly),
        .scoped("Claude and GPT", .dual),
        .scoped("Claude and GPT", .fiveHour),
        .scoped("Claude and GPT", .weekly),
      ])
    #expect(account.defaultWidgetWindow(now: now) == .dual)

    // Unpinned resolution (nil or .dual) exposes both pools in Gemini-first order while anchoring
    // single-pool surfaces to Gemini instead of letting exhausted Claude & GPT hijack the widget.
    for selection in [nil, WidgetWindowSelection.dual] {
      let resolved = account.resolveWidgetLimits(selection: selection, now: now)
      #expect(resolved.scope == "Gemini")
      #expect(resolved.isDual)
      #expect(resolved.outerWindow?.limit.window == "seven_day_gemini_models")
      #expect(resolved.innerWindow?.limit.window == "five_hour_gemini_models")
      #expect(resolved.primaryWindow?.limit.window == "five_hour_gemini_models")
      #expect(resolved.primaryWindow?.percent == 5)
      #expect(resolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude/GPT"])
      #expect(
        resolved.multiPoolSections[0].windows.map(\.limit.window) == [
          "seven_day_gemini_models", "five_hour_gemini_models",
        ])
      #expect(
        resolved.multiPoolSections[1].windows.map(\.limit.window) == [
          "seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models",
        ])
      #expect(resolved.multiPoolSections[0].summaryWindow?.limit.window == "five_hour_gemini_models")
      #expect(resolved.multiPoolSections[1].summaryWindow?.limit.window == "seven_day_claude_and_gpt_models")
    }

    // Explicit pinning to Claude & GPT (including "&" formatting alias) isolates that pool cleanly.
    let pinnedClaudeGpt = account.resolveWidgetLimits(selection: .scoped("Claude & GPT", .dual), now: now)
    #expect(pinnedClaudeGpt.scope == "Claude and GPT")
    #expect(pinnedClaudeGpt.multiPoolSections.isEmpty)
    #expect(pinnedClaudeGpt.outerWindow?.limit.window == "seven_day_claude_and_gpt_models")
    #expect(pinnedClaudeGpt.innerWindow?.limit.window == "five_hour_claude_and_gpt_models")
    #expect(pinnedClaudeGpt.primaryWindow?.reached == true)

    // Explicit pinning to Gemini isolates Gemini and suppresses multi-pool split.
    let pinnedGemini = account.resolveWidgetLimits(selection: .scoped("Gemini", .weekly), now: now)
    #expect(pinnedGemini.scope == "Gemini")
    #expect(!pinnedGemini.isDual)
    #expect(pinnedGemini.multiPoolSections.isEmpty)
    #expect(pinnedGemini.primaryWindow?.limit.window == "seven_day_gemini_models")
  }

  @Test func asymmetricWindowsAndThreePoolsPreserveGeminiPrimaryOrder() throws {
    // Gemini only has 5-hour while Claude & GPT has both 7-day and 5-hour.
    let asymmetricAgent = try makeAgent(
      id: "antigravity~pro",
      name: "Work",
      harnessId: nil,
      limits: [
        limitJSON("five_hour_gemini_models", "5-hour · Gemini Models", usedPercent: 18, resetsInHours: 2),
        limitJSON(
          "seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", usedPercent: 65, resetsInHours: 48),
        limitJSON(
          "five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", usedPercent: 90, resetsInHours: 2),
      ])
    let asymmetricGroups = asymmetricAgent.limits.cardGroups(now: now)
    #expect(asymmetricGroups.map(\.scope) == ["Gemini", "Claude and GPT"])

    let asymmetricSnapshot = UsageSnapshot(hosts: [(id: "h1", agents: [asymmetricAgent])], previous: nil, now: now)
    let asymmetricAccount = try #require(asymmetricSnapshot.accounts.first)
    let asymmetricResolved = asymmetricAccount.resolveWidgetLimits(selection: nil, now: now)
    #expect(asymmetricResolved.scope == "Gemini")
    #expect(asymmetricResolved.primaryWindow?.limit.window == "five_hour_gemini_models")
    #expect(asymmetricResolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude/GPT"])

    // Three separate pools listed with Claude and GPT ahead of Gemini still elevate Gemini first
    // and retain all pools in `multiPoolSections`.
    let threePoolAgent = try makeAgent(
      id: "custom-agy",
      name: "Custom",
      harnessId: nil,
      limits: [
        limitJSON("seven_day_claude_models", "Weekly · Claude Models", usedPercent: 95, resetsInHours: 48),
        limitJSON("five_hour_claude_models", "5-hour · Claude Models", usedPercent: 80, resetsInHours: 2),
        limitJSON("seven_day_gpt_models", "Weekly · GPT Models", usedPercent: 70, resetsInHours: 48),
        limitJSON("five_hour_gpt_models", "5-hour · GPT Models", usedPercent: 60, resetsInHours: 2),
        limitJSON("seven_day_gemini_models", "Weekly · Gemini Models", usedPercent: 15, resetsInHours: 48),
        limitJSON("five_hour_gemini_models", "5-hour · Gemini Models", usedPercent: 10, resetsInHours: 2),
      ])
    let threeSnapshot = UsageSnapshot(hosts: [(id: "h1", agents: [threePoolAgent])], previous: nil, now: now)
    let threeAccount = try #require(threeSnapshot.accounts.first)
    let threeResolved = threeAccount.resolveWidgetLimits(selection: nil, now: now)
    #expect(threeResolved.scope == "Gemini")
    #expect(threeResolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude", "GPT"])
  }

  @Test func untimedScopedPoolsAndUntimedOveragePreserveMultiPoolGrouping() throws {
    // Untimed unscoped overage does not collapse Antigravity's timed Gemini + Claude/GPT pools.
    let withOverage = try makeAgent(
      id: "antigravity",
      name: "Antigravity",
      harnessId: "antigravity",
      limits: [
        limitJSON("overage", "Overage", usedPercent: 0, resetsInHours: nil),
        limitJSON("seven_day_gemini_models", "Weekly · Gemini Models", usedPercent: 20, resetsInHours: 72),
        limitJSON("five_hour_gemini_models", "5-hour · Gemini Models", usedPercent: 10, resetsInHours: 3),
        limitJSON(
          "seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", usedPercent: 85, resetsInHours: 72),
        limitJSON(
          "five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", usedPercent: 95, resetsInHours: 3),
      ])
    let overageSnapshot = UsageSnapshot(hosts: [(id: "h1", agents: [withOverage])], previous: nil, now: now)
    let overageAccount = try #require(overageSnapshot.accounts.first)
    let overageResolved = overageAccount.resolveWidgetLimits(selection: nil, now: now)
    #expect(overageResolved.scope == "Gemini")
    #expect(overageResolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude/GPT"])

    // Untimed suffix-scoped pools (`<group>_usage`) split into distinct pools with concise labels.
    let untimed = try makeAgent(
      id: "antigravity",
      name: "Antigravity",
      harnessId: "antigravity",
      limits: [
        limitJSON("third_party_models_usage", "Usage · Third-Party Models", usedPercent: 75, resetsInHours: nil),
        limitJSON("gemini_models_usage", "Usage · Gemini Models", usedPercent: 25, resetsInHours: nil),
      ])
    let untimedSnapshot = UsageSnapshot(hosts: [(id: "h1", agents: [untimed])], previous: nil, now: now)
    let untimedAccount = try #require(untimedSnapshot.accounts.first)
    let untimedResolved = untimedAccount.resolveWidgetLimits(selection: nil, now: now)
    #expect(untimedResolved.scope == "Gemini")
    #expect(untimedResolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Third-Party"])
    #expect(untimedResolved.primaryWindow?.limit.widgetBriefLabel == "Usage")
  }

  @Test func normalizesCasingSpacingSingularModelAndWeeklyOnlyStarterQuota() throws {
    let starter = try makeAgent(
      id: "antigravity",
      name: "Antigravity",
      harnessId: "antigravity",
      planLabel: "Google Starter Quota",
      tier: nil,
      limits: [
        limitJSON("seven_day_gemini_models", "Weekly ·  gemini  model ", usedPercent: 4, resetsInHours: 100),
        limitJSON(
          "seven_day_claude_and_gpt_models", "Weekly · Claude & GPT Models", usedPercent: 40, resetsInHours: 100),
      ])
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [starter])], previous: nil, now: now)
    let account = try #require(snapshot.accounts.first)

    #expect(account.defaultWidgetWindow(now: now) == .weekly)
    let resolved = account.resolveWidgetLimits(selection: .weekly, now: now)
    #expect(resolved.scope == "Gemini")
    #expect(!resolved.isDual)
    #expect(resolved.multiPoolSections.map(\.displayScope) == ["Gemini", "Claude/GPT"])
    #expect(resolved.multiPoolSections[0].windows.map(\.limit.window) == ["seven_day_gemini_models"])
    #expect(resolved.multiPoolSections[1].windows.map(\.limit.window) == ["seven_day_claude_and_gpt_models"])

    // Same pool with varied casing / "&" vs "and" merges cleanly into a single CardGroup.
    let mergedLimits = [
      PlanLimit(
        window: "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", usedPercent: 78,
        resetsAt: now + 48 * hour, state: .warning, observedAt: now),
      PlanLimit(
        window: "five_hour_claude_and_gpt_models", label: "5-hour · Claude & GPT Models", usedPercent: 12,
        resetsAt: now + 2 * hour, state: .ok, observedAt: now),
    ]
    let groups = mergedLimits.cardGroups(now: now)
    #expect(groups.count == 1)
    #expect(
      groups[0].windows.map(\.limit.window) == ["seven_day_claude_and_gpt_models", "five_hour_claude_and_gpt_models"])
  }

  @Test func planWideClaudeAccountAndSummarySeverityRemainIntact() throws {
    let claude = try makeAgent(
      id: "claude-code",
      name: "Personal",
      harnessId: "claude-code",
      planLabel: "Claude Max",
      tier: "Max",
      limits: [
        limitJSON("seven_day", "Weekly", usedPercent: 57, resetsInHours: 40),
        limitJSON("seven_day_opus", "Weekly · Opus", usedPercent: 91, resetsInHours: 40, state: "warning"),
        limitJSON("five_hour", "5-hour", usedPercent: 22, resetsInHours: 2),
      ])
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [claude])], previous: nil, now: now)
    let account = try #require(snapshot.accounts.first)

    #expect(account.widgetWindowOptions(now: now) == [.dual, .fiveHour, .weekly])
    let dual = account.resolveWidgetLimits(selection: .dual, now: now)
    #expect(dual.isDual)
    #expect(dual.scope == nil)
    #expect(dual.multiPoolSections.isEmpty)
    #expect(dual.outerWindow?.limit.window == "seven_day")
    #expect(dual.innerWindow?.limit.window == "five_hour")
    #expect(dual.primaryWindow?.limit.window == "five_hour")

    // Summary window elevates a warning 7-day window over an ok 5-hour window.
    let warnWeekly = try makeAgent(
      id: "antigravity",
      name: "Antigravity",
      harnessId: "antigravity",
      limits: [
        limitJSON(
          "seven_day_gemini_models", "Weekly · Gemini Models", usedPercent: 82, resetsInHours: 48, state: "warning"),
        limitJSON("five_hour_gemini_models", "5-hour · Gemini Models", usedPercent: 15, resetsInHours: 2, state: "ok"),
        limitJSON(
          "seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", usedPercent: 10, resetsInHours: 48,
          state: "ok"),
        limitJSON(
          "five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", usedPercent: 30, resetsInHours: 2,
          state: "ok"),
      ])
    let warnAccount = try #require(
      UsageSnapshot(hosts: [(id: "h1", agents: [warnWeekly])], previous: nil, now: now).accounts.first)
    let warnResolved = warnAccount.resolveWidgetLimits(selection: nil, now: now)
    #expect(warnResolved.multiPoolSections[0].summaryWindow?.limit.window == "seven_day_gemini_models")
    #expect(warnResolved.multiPoolSections[1].summaryWindow?.limit.window == "five_hour_claude_and_gpt_models")
  }
}
