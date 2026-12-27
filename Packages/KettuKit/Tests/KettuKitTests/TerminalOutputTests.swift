import Foundation
import Testing

@testable import KettuKit

/// What a screen shows after the steps it took, and what it acknowledged.
private struct Screen {
  var text = ""
  var acked = ""

  mutating func take(_ step: TerminalOutput.Step?) {
    switch step {
    case .nothing, nil: break
    case .draw(let data):
      text += data
      acked += data
    case .replay(let replay, let since):
      text = replay + since
      acked = since
    }
  }
}

private func printed(_ data: String, by id: String = "t1") -> JSONValue {
  ["type": "event", "event": ["type": "terminal.data", "id": .string(id), "data": .string(data)]]
}

/// A terminal's replay and the output around its answer (`docs/terminals.md`).
@Suite struct TerminalOutputs {
  /// The host's own order, over the channel: output before the answer is in the replay, output
  /// while the replay's parts come and after it is not. The screen is the same wherever the
  /// request returns among the messages.
  @Test(arguments: [false, true])
  func drawsOutputBeforeDuringAndAfterTheAnswerOnce(split: Bool) async throws {
    let setup = await Setup()
    await setup.host.answerRaw { method in
      guard method == "terminals.attach" else { return nil }
      return .among(
        #"{"replay":"$ ls\r\n","cols":80,"rows":24}"#, split: split,
        before: [printed("$ "), printed("ls\r\n")], during: [printed("a.txt\r\n")],
        after: [printed("b.txt\r\n"), printed("$ ")])
    }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    var output = TerminalOutput()
    let mark = output.attach()
    let (replay, marked) = try await TerminalClient(channel: channel).attach("t1", mark: mark)
    #expect(marked)
    #expect(replay == "$ ls\r\n")
    try await recorder.until { $0.events.count == 5 }
    let messages = recorder.messagesSoFar
    for returned in 0...messages.count {
      var output = output
      var screen = Screen()
      for index in 0...messages.count {
        if index == returned { screen.take(output.attached(mark, replay: replay, marked: marked)) }
        guard index < messages.count else { break }
        switch messages[index] {
        case .answered(let place): output.answered(place)
        case .event(let json):
          if case .data(_, let data) = try TerminalEvent(json: json) { screen.take(output.data(data)) }
        default: break
        }
      }
      #expect(screen.text == "$ ls\r\na.txt\r\nb.txt\r\n$ ", "returned at \(returned)")
      #expect(screen.acked == "a.txt\r\nb.txt\r\n$ ", "returned at \(returned)")
    }
    await channel.stop()
  }

  /// The same text again is new output, not a repeat: only its place tells.
  @Test func keepsOutputThatReadsLikeTheReplay() {
    var output = TerminalOutput()
    var screen = Screen()
    let mark = output.attach()
    screen.take(output.data("y\n"))
    output.answered(mark)
    screen.take(output.data("y\n"))
    screen.take(output.attached(mark, replay: "y\n", marked: true))
    screen.take(output.data("y\n"))
    #expect(screen.text == "y\ny\ny\n")
  }

  /// A channel that does not tell the place: what came before the request returned is taken to be
  /// in the replay.
  @Test func takesTheReturnAsThePlaceWithoutAMark() {
    var output = TerminalOutput()
    var screen = Screen()
    let mark = output.attach()
    screen.take(output.data("a"))
    screen.take(output.attached(mark, replay: "a", marked: false))
    screen.take(output.data("b"))
    #expect(screen.text == "ab")
  }

  @Test func aLaterAttachReplacesAnEarlierOne() {
    var output = TerminalOutput()
    var screen = Screen()
    let first = output.attach()
    let second = output.attach()
    output.answered(first)
    screen.take(output.data("a"))
    #expect(output.attached(first, replay: "", marked: true) == .nothing)
    #expect(output.failed(first) == nil)
    output.answered(second)
    screen.take(output.attached(second, replay: "a", marked: true))
    screen.take(output.data("b"))
    #expect(screen.text == "ab")
  }

  /// The host's own replay for a device that fell behind: older than the attach's before its
  /// answer, and newer after it.
  @Test func takesTheNewestReplay() {
    var output = TerminalOutput()
    var screen = Screen()
    let mark = output.attach()
    screen.take(output.replay("old"))
    output.answered(mark)
    screen.take(output.data("lost"))
    screen.take(output.replay("a, b"))
    screen.take(output.data(", c"))
    screen.take(output.attached(mark, replay: "a", marked: true))
    #expect(screen.text == "a, b, c")
    #expect(screen.acked == ", c")
    screen.take(output.replay("a, b, c, d"))
    #expect(screen.text == "a, b, c, d")
  }

  @Test func showsWhatCameWhenTheAttachFails() {
    var output = TerminalOutput()
    var screen = Screen()
    let mark = output.attach()
    screen.take(output.data("a"))
    screen.take(output.failed(mark))
    screen.take(output.data("b"))
    #expect(screen.text == "ab")
  }
}
