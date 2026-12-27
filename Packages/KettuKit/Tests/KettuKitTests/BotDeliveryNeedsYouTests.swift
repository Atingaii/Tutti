import Foundation
import Testing

@testable import KettuKit

/// Which deliveries need the user, beside the desktop's answers. `bot-delivery-needs-you.json` holds
/// made-up deliveries, each also with `passedAt`, and what desktop Kettu 0.1.104 says of each.
struct BotDeliveryNeedsYouTests {
  private struct Case: Decodable {
    var name: String
    var passed: Bool
    var delivery: BotDelivery
    var desktop: Answers
  }

  private struct Answers: Decodable, Equatable {
    var stuck: Bool
    var waits: Bool
    var tasksNeedsYou: Int
    var tasksDone: Int
    var week: Int
    var canDismiss: Bool
  }

  private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }

  private func request(_ delivery: BotDelivery) throws -> BotRequest {
    let json = #"{"id":"req-1","botId":"b","status":"delivered","createdAt":500,"updatedAt":3000,"endedAt":1000}"#
    var request = try JSONDecoder().decode(BotRequest.self, from: Data(json.utf8))
    request.delivery = delivery
    return request
  }

  private func sections(_ request: BotRequest, at seconds: Double = 4) -> BotTaskSections {
    BotTaskSections.build(from: [request], now: Date(timeIntervalSince1970: seconds), calendar: utc)
  }

  @Test func aDeliveryNeedsTheUserExactlyWhenTheDesktopSaysSo() throws {
    let cases = try JSONDecoder().decode([Case].self, from: resource("bot-delivery-needs-you"))
    #expect(cases.count == 26)
    for item in cases {
      let request = try request(item.delivery)
      let lists = sections(request)
      let answers = Answers(
        stuck: item.delivery.isUnfinished, waits: item.delivery.waits, tasksNeedsYou: lists.needsYou.count,
        tasksDone: lists.todayDone.count, week: lists.weekCount, canDismiss: request.canArchive)
      #expect(answers == item.desktop, "\(item.name), passed: \(item.passed)")
      #expect(ThreadRefMark(request) == (item.desktop.waits ? .waiting : .done), "\(item.name)")
      if item.passed { #expect(!item.delivery.canHold && !item.delivery.isHeld, "\(item.name)") }
    }
  }

  @Test func aPassedDeliveryStaysListedAsDone() throws {
    var delivery = BotDelivery(summary: "Sorted", reportedAt: 1000)
    delivery.passedAt = 3000
    let passed = try request(delivery)
    let later = sections(passed, at: 4 + 2 * 24 * 60 * 60)
    #expect(delivery.isPassed)
    #expect(sections(passed).todayDone == [passed])
    #expect(sections(passed).needsYou.isEmpty && later.needsYou.isEmpty)
    #expect(later.weekCount == 1)
    #expect(BotRequest.groupDoneByDay([passed], calendar: utc).flatMap(\.requests) == [passed])
  }
}
