import Testing

@testable import KettuKit

struct StepDockChoiceTests {
  /// The answers as the page holds them: what the person chose is all that skips the wait.
  private struct Page {
    var choice = StepDockChoice()
    var pause = AnswerPause()

    var held: Bool { pause.holds(key, chosen: choice.chosen) }
    var key: String?

    mutating func shows(_ key: String?) {
      self.key = key
      choice.shows(key)
      if key == nil {
        pause.standEmpty()
      } else if !held {
        pause.settle(key)
      }
    }

    mutating func waited() { pause.settle(key) }
  }

  @Test func aDockThatComesUpByItselfWaits() {
    var page = Page()
    page.shows(nil)
    page.shows("review")
    #expect(page.held)
    page.waited()
    #expect(!page.held)
  }

  @Test func openingItFromThePillWaits() {
    // The dock comes up where the pill was, under the second tap.
    var page = Page()
    page.choice.fold()
    page.shows(nil)
    page.choice.open()
    page.shows("review")
    #expect(page.held)
    page.waited()
    #expect(!page.held)
  }

  @Test func turningDoesNotWaitButMovingOnDoes() {
    var page = Page()
    page.shows("a")
    page.waited()
    page.choice.turn(to: "b")
    page.shows("b")
    #expect(!page.held)
    page.shows("a")
    #expect(page.held)
    page.waited()
    // Back to the one turned to, but not by the person.
    page.shows("b")
    #expect(page.held)
  }

  @Test func comingBackAfterItWentWaits() {
    var page = Page()
    page.shows("review")
    page.waited()
    page.shows(nil)
    page.shows("review")
    #expect(page.held)
  }

  @Test func showsTheTurnedNeedThenTheSessionsOwnThenTheFirst() {
    var choice = StepDockChoice()
    #expect(choice.shown(of: ["a", "b"], own: "b") == "b")
    #expect(choice.shown(of: ["a", "b"], own: nil) == "a")
    choice.turn(to: "a")
    #expect(choice.shown(of: ["a", "b"], own: "b") == "a")
    #expect(choice.shown(of: ["c", "b"], own: "b") == "c")
    #expect(choice.shown(of: [], own: "b") == nil)
  }

  @Test func aReplyBeingWrittenStartsFolded() {
    var choice = StepDockChoice()
    #expect(choice.isFolded(replying: true))
    #expect(!choice.isFolded(replying: false))
    choice.open()
    #expect(!choice.isFolded(replying: true))
    choice.fold()
    #expect(choice.isFolded(replying: false))
  }
}
