import Foundation
import Testing

@testable import KettuKit

// Whose a thread's latest plan is, as the desktop's header decides it
// (`src/renderer/src/components/session/session-header-hooks.ts`).

private func user(_ id: String, steered: Bool? = nil) -> ThreadEntry {
  .user(UserEntry(id: id, content: [], steered: steered))
}

private func plan(_ id: String, _ statuses: [String] = ["completed", "pending"]) throws -> ThreadEntry {
  let items = statuses.map { JSONValue.object(["content": "A step", "priority": "medium", "status": .string($0)]) }
  let json: JSONObject = ["kind": "plan", "id": .string(id), "items": .array(items)]
  let entry = ThreadEntry(json: json)
  guard case .plan = entry else { throw CocoaError(.coderInvalidValue) }
  return entry
}

@Suite struct TurnPlans {
  @Test func belongsToTheTurnThatMadeIt() throws {
    let entries = [user("u1"), try plan("p1")]
    #expect(TurnPlan(entries)?.isLatestTurns == true)
    #expect(TurnPlan.ofLatestTurn(entries)?.id == "p1")
  }

  @Test func anEarlierTurnsIsNotTheRunningTurns() throws {
    let entries = [user("u1"), try plan("p1"), user("u2")]
    #expect(TurnPlan(entries)?.plan.id == "p1")
    #expect(TurnPlan(entries)?.isLatestTurns == false)
    #expect(TurnPlan.ofLatestTurn(entries) == nil)
  }

  @Test func theNextTurnsOwnPlanTakesOver() throws {
    let entries = [user("u1"), try plan("p1"), user("u2"), try plan("p2")]
    #expect(TurnPlan.ofLatestTurn(entries)?.id == "p2")
  }

  @Test func aSteeredMessageStartsNoTurn() throws {
    let entries = [user("u1"), try plan("p1"), user("u2", steered: true)]
    #expect(TurnPlan.ofLatestTurn(entries)?.id == "p1")
  }

  @Test func aThreadWithoutOneHasNone() {
    #expect(TurnPlan([user("u1")]) == nil)
    #expect(TurnPlan([]) == nil)
  }
}
