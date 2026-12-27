import Foundation
import Testing

@testable import KettuKit

// A workflow step that stops to ask the user something (Kettu 0.1.103), as `src/shared/workflow.ts`
// sends it: the question on the task's `asking` need, and `next: {kind: "user"}` on a report's card.

private func asking(_ extra: JSONObject = [:]) -> JSONValue {
  var fields: JSONObject = ["kind": "asking", "stepId": "build", "roundId": "r2", "sessionId": "s-build"]
  fields.merge(extra) { _, new in new }
  return .object(fields)
}

struct StepQuestionTests {
  @Test func readsTheQuestionOfAStepThatAsks() throws {
    let need = try asking(["question": "Push to `main`?\n\n- yes\n- no"]).decode(as: TaskNeed.self)
    #expect(
      need
        == .asking(stepId: "build", roundId: "r2", sessionId: "s-build", question: "Push to `main`?\n\n- yes\n- no"))
  }

  @Test(arguments: [[:], ["question": .null], ["question": ""]] as [JSONObject])
  func readsAnAskingNeedWithoutAQuestion(_ extra: JSONObject) throws {
    let need = try asking(extra).decode(as: TaskNeed.self)
    #expect(need == .asking(stepId: "build", roundId: "r2", sessionId: "s-build", question: nil))
  }

  @Test func readsThatAReportWaitsForTheUsersAnswer() throws {
    #expect(try JSONValue.object(["kind": "user"]).decode(as: CheckNext.self) == .user)
  }

  /// The step's session has no request of its own, so only the task can put it in what waits.
  @Test(arguments: [true, false])
  func listsATaskWhoseStepAsksAsWaitingForTheUser(needsYou: Bool) throws {
    let task = try JSONValue.object([
      "id": "t-1", "projectPath": "/p", "title": "Ship", "workflowId": "w", "workflowName": "W",
      "status": "running", "end": nil, "steps": [], "at": nil, "needsYou": .bool(needsYou), "error": false,
      "running": false, "branch": nil, "worktreePath": nil, "agents": [], "pinnedAt": nil, "archivedAt": nil,
      "unread": false, "createdAt": 1, "updatedAt": 2,
    ]).decode(as: TaskSummary.self)
    let node = HomeTreeNode(kind: .task(task), children: [])
    #expect(node.ownWaits == needsYou)
    #expect(node.needsYou == needsYou)
  }
}
