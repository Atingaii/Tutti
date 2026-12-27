import XCTest

@testable import KettuKit

final class LatestLoadTests: XCTestCase {
  func testSameTargetIsNotAskedTwiceUnlessAskedAgain() throws {
    var load = LatestLoad()
    let first = try XCTUnwrap(load.begin("/a"))
    XCTAssertNil(load.begin("/a"))
    XCTAssertEqual(load.pending, first)
    let again = try XCTUnwrap(load.begin("/a", again: true))
    XCTAssertFalse(load.finish(first))
    XCTAssertTrue(load.finish(again))
    XCTAssertNotNil(load.begin("/a"))
  }

  func testTheLastTargetWinsAndAnEarlierAnswerIsDropped() throws {
    var load = LatestLoad()
    let slow = try XCTUnwrap(load.begin("/a"))
    let next = try XCTUnwrap(load.begin("/b"))
    XCTAssertFalse(load.finish(slow))
    XCTAssertEqual(load.pending, next)
    XCTAssertTrue(load.finish(next))
    XCTAssertFalse(load.finish(slow))
  }

  func testAnOverdueLoadAsksOnce() throws {
    var load = LatestLoad()
    let ticket = try XCTUnwrap(load.begin("/a"))
    XCTAssertFalse(load.asks)
    load.overdue(ticket)
    XCTAssertTrue(load.asks)
    load.keepWaiting()
    XCTAssertFalse(load.asks)
    XCTAssertNil(load.begin("/a"))
    XCTAssertTrue(load.finish(ticket))
  }

  func testAnAnswerOrAReplacementTakesTheNoticeAway() throws {
    var load = LatestLoad()
    let first = try XCTUnwrap(load.begin("/a"))
    load.overdue(first)
    let second = try XCTUnwrap(load.begin("/b"))
    XCTAssertFalse(load.asks)
    load.overdue(first)
    XCTAssertFalse(load.asks)
    load.overdue(second)
    XCTAssertTrue(load.finish(second))
    XCTAssertFalse(load.asks)
  }

  func testAGivenUpLoadStaysDropped() throws {
    var load = LatestLoad()
    let ticket = try XCTUnwrap(load.begin(nil))
    load.cancel()
    XCTAssertNil(load.pending)
    load.overdue(ticket)
    XCTAssertFalse(load.asks)
    XCTAssertFalse(load.finish(ticket))
  }

  func testReloadTargetRefreshesCurrentFolderInsteadOfPendingSubfolder() throws {
    var load = LatestLoad()
    _ = try XCTUnwrap(load.begin("/Users/me/Downloads"))
    XCTAssertEqual(load.reloadTarget(currentPath: "/Users/me", preferPending: false), "/Users/me")
    XCTAssertEqual(load.reloadTarget(currentPath: "", preferPending: true), "/Users/me/Downloads")
    XCTAssertNil(load.reloadTarget(currentPath: "", preferPending: false))
    load.cancel()
    XCTAssertEqual(load.reloadTarget(currentPath: "/Users/me", preferPending: true), "/Users/me")
    XCTAssertNil(load.reloadTarget(currentPath: "", preferPending: true))
  }
}
