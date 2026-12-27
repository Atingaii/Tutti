import Foundation
import Testing

@testable import KettuKit

private func makeTerminal(
  _ id: String, title: String = "zsh", busy: Bool = false, exitCode: Int? = nil, createdAt: Double = 1
) -> TerminalInfo {
  TerminalInfo(
    id: id, projectPath: "/repo", shell: "zsh", title: title, busy: busy, exitCode: exitCode, createdAt: createdAt
  )
}

@Suite struct TerminalTabsTests {
  @Test func listedMarksMissingTerminalsStaleAndClearsReturningOnes() {
    var tabs = TerminalTabs()
    let t1 = makeTerminal("t1", title: "pnpm dev", busy: true, createdAt: 10)
    let t2 = makeTerminal("t2", title: "zsh", busy: false, createdAt: 20)
    let t3 = makeTerminal("t3", title: "vitest", busy: true, createdAt: 30)

    #expect(tabs.listed([t2, t1]).isEmpty)
    #expect(tabs.terminals.map(\.id) == ["t1", "t2"])
    #expect(tabs.stale.isEmpty)

    // Missing t2 becomes stale while staying in the tab list.
    #expect(tabs.listed([t1]).isEmpty)
    #expect(tabs.terminals.map(\.id) == ["t1", "t2"])
    #expect(tabs.stale == ["t2"])

    // Returning t2 clears its stale mark, refreshes its info, and is reported as recovered.
    let t2Updated = makeTerminal("t2", title: "node server.js", busy: true, createdAt: 20)
    let recovered = tabs.listed([t3, t2Updated, t1])
    #expect(recovered == ["t2"])
    #expect(tabs.stale.isEmpty)
    #expect(tabs.terminals.map(\.id) == ["t1", "t2", "t3"])
    #expect(tabs.terminals[1] == t2Updated)
  }

  @Test func listedClearsMarksFromMarkStaleAndRestarted() {
    var tabs = TerminalTabs()
    let t1 = makeTerminal("t1", createdAt: 1)
    let t2 = makeTerminal("t2", createdAt: 2)
    let t3 = makeTerminal("t3", createdAt: 3)
    tabs.listed([t1, t2, t3])

    tabs.markStale("t1")
    tabs.restarted(["t2", "unknown"])
    #expect(tabs.stale == ["t1", "t2"])

    // Only t1 and t2 are still on the host; t3 disappeared.
    let recovered = tabs.listed([t1, t2])
    #expect(recovered == ["t1", "t2"])
    #expect(tabs.stale == ["t3"])

    // A second list with the same live terminals does not report them as newly recovered.
    #expect(tabs.listed([t1, t2]).isEmpty)
    #expect(tabs.stale == ["t3"])
  }

  @Test func upsertAndRemoveClearStale() {
    var tabs = TerminalTabs()
    let t1 = makeTerminal("t1", createdAt: 1)
    tabs.listed([t1])
    tabs.markStale("t1")
    #expect(tabs.stale == ["t1"])

    let updated = makeTerminal("t1", title: "ls", createdAt: 1)
    tabs.upsert(updated)
    #expect(tabs.stale.isEmpty)
    #expect(tabs.terminals == [updated])

    tabs.markStale("t1")
    tabs.remove("t1")
    #expect(tabs.terminals.isEmpty)
    #expect(tabs.stale.isEmpty)
  }
}

@Suite struct TerminalFailureTests {
  @Test func classifiesOnlyNotFoundWithoutReplyFailureAsMissing() {
    #expect(TerminalFailure.classify(HostRequestError(code: "not_found", message: "Terminal t1 not found")) == .missing)
    #expect(TerminalFailure.classify(HostRequestError(code: "not_found", message: "")) == .missing)
    #expect(
      TerminalFailure.classify(
        HostRequestError(code: "not_found", message: "", reply: ReplyFailure(stage: .parse, code: "3840"))
      ) == .other
    )
  }

  @Test func classifiesConnectionPortAndTimeoutErrorsAsConnection() {
    for code in ["offline", "host_restarted", "host_offline", "timeout"] {
      #expect(TerminalFailure.classify(HostRequestError(code: code, message: code)) == .connection)
      #expect(
        TerminalFailure.classify(
          HostRequestError(code: code, message: code, reply: ReplyFailure(stage: .parse, code: "1"))
        ) == .other
      )
    }

    let urlCodes: [URLError.Code] = [
      .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
      .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
    ]
    for code in urlCodes {
      #expect(TerminalFailure.classify(URLError(code)) == .connection)
    }

    #expect(TerminalFailure.classify(TransportError.closed) == .connection)
  }

  @Test func classifiesUnrecognizedErrorsAsOther() {
    for code in [
      "busy", "internal", "invalid_params", "forbidden", "restricted",
      "terminal_not_allowed", "unknown_method", "unavailable",
    ] {
      #expect(TerminalFailure.classify(HostRequestError(code: code, message: "err")) == .other)
    }

    #expect(TerminalFailure.classify(URLError(.badServerResponse)) == .other)
    #expect(TerminalFailure.classify(URLError(.badURL)) == .other)
    #expect(TerminalFailure.classify(TransportError.tooLong) == .other)
    #expect(TerminalFailure.classify(CancellationError()) == .other)

    struct UnexpectedError: Error {}
    #expect(TerminalFailure.classify(UnexpectedError()) == .other)
  }
}
