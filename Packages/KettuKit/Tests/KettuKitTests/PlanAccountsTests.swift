import Foundation
import Testing

@testable import KettuKit

@Suite struct PlanAccountsTests {
  private func agent(
    _ id: String, email: String? = "me@example.com", account: String? = nil, used: Double, at: Double
  ) throws -> AgentStatus {
    var owner: [String: Any] = ["kind": "account", "label": "ChatGPT Business"]
    owner["email"] = email
    owner["id"] = account
    let json: [String: Any] = [
      "id": id, "name": id, "harnessId": "codex", "harnessName": "Codex", "state": "ready",
      "version": "1", "pinned": "1", "registered": true, "disabled": false, "signIn": "ready",
      "account": owner,
      "limits": [["window": "seven_day", "label": "weekly", "usedPercent": used, "state": "ok", "observedAt": at]],
    ]
    return try JSONDecoder().decode(AgentStatus.self, from: JSONSerialization.data(withJSONObject: json))
  }

  @Test func workspacesOfOneEmailKeepTheirOwnLimits() throws {
    let first = try agent("codex", account: "aaa", used: 10, at: 1)
    let second = try agent("codex~work", account: "bbb", used: 80, at: 2)
    let readings = PlanReadings(hosts: [("mac", [first, second])])
    #expect(readings.limits(of: first).map(\.usedPercent) == [10])
    #expect(readings.limits(of: second).map(\.usedPercent) == [80])

    let snapshot = UsageSnapshot(hosts: [("mac", [first, second])], previous: nil, now: 5)
    #expect(snapshot.accounts.count == 2)
    #expect(Set(snapshot.accounts.compactMap(\.workspace)) == ["Business 1", "Business 2"])
  }

  @Test func anAccountOnTwoComputersShowsItsNewestReading() throws {
    let here = try agent("codex", account: "aaa", used: 10, at: 1)
    let there = try agent("codex", account: "aaa", used: 30, at: 2)
    // From before computers reported ids.
    let old = try agent("codex", used: 40, at: 3)
    let hosts = [("mac", [here]), ("box", [there]), ("old", [old])]
    #expect(PlanReadings(hosts: hosts).limits(of: here).map(\.usedPercent) == [40])
    let snapshot = UsageSnapshot(hosts: hosts.map { ($0.0, $0.1) }, previous: nil, now: 5)
    #expect(snapshot.accounts.count == 1)
    #expect(snapshot.accounts.first?.workspace == nil)
  }

  @Test func anEmailWithSeveralIdsGoesWithNone() throws {
    let first = try agent("codex", account: "aaa", used: 10, at: 1)
    let second = try agent("codex~work", account: "bbb", used: 80, at: 2)
    let old = try agent("codex", used: 40, at: 3)
    let readings = PlanReadings(hosts: [("mac", [first, second]), ("old", [old])])
    #expect(readings.limits(of: first).map(\.usedPercent) == [10])
    #expect(readings.limits(of: second).map(\.usedPercent) == [80])
    #expect(readings.limits(of: old).map(\.usedPercent) == [40])
  }

  @Test func withoutIdsTheEmailStillTellsTheAccount() throws {
    let here = try agent("codex", used: 10, at: 1)
    let there = try agent("codex", email: " ME@example.com", used: 30, at: 2)
    #expect(PlanReadings(hosts: [("mac", [here]), ("box", [there])]).limits(of: here).map(\.usedPercent) == [30])
  }

  @Test func whatWasSavedByEmailFollowsTheAccount() throws {
    let before = UsageSnapshot(hosts: [("mac", [try agent("codex", used: 10, at: 1)])], previous: nil, now: 5)
    let saved = try #require(before.accounts.first?.key)
    let first = try agent("codex", account: "aaa", used: 10, at: 2)
    let second = try agent("codex~work", account: "bbb", used: 80, at: 2)
    let after = UsageSnapshot(hosts: [("mac", [first, second])], previous: before, now: 5)
    #expect(after.leading(saved).first?.agentId == "codex")

    let keys = PlanReadings(hosts: [("mac", [first, second])])
    let ids = [first, second].compactMap(keys.accountKey).map { "account:" + $0 }
    #expect(
      keys.accounts.current(["x", "account:" + saved, "y"], prefix: "account:") == ["x"] + ids + ["y"])
    #expect(
      keys.accounts.current([ids[1], "account:" + saved], prefix: "account:") == [ids[1], ids[0]])
  }

  /// A computer that is away keeps its accounts, matched with what the others report now.
  @Test func aKeptReadingJoinsTheAccountsId() throws {
    let before = UsageSnapshot(hosts: [("old", [try agent("codex", used: 40, at: 3)])], previous: nil, now: 5)
    let here = try agent("codex", account: "aaa", used: 10, at: 1)
    let after = UsageSnapshot(hosts: [("old", nil), ("mac", [here])], previous: before, now: 5)
    #expect(after.accounts.map(\.limit.usedPercent) == [40])
  }
}
