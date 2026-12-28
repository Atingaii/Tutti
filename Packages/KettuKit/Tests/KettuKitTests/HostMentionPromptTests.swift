import Foundation
import Testing

@testable import KettuKit

@Suite("Host mention prompt parsing")
struct HostMentionPromptTests {
  @Test("splits single computer reference block and restores inline token")
  func splitsSingleComputer() {
    let prompt = """
      Run integration tests on [@friendMac] please.

      \(HostMentionPrompt.singleHeader)
      - [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`, `status`: `online`)
      """

    let parsed = HostMentionPrompt.split(prompt)
    #expect(parsed != nil)
    #expect(parsed?.text == "Run integration tests on [[host:h1]] please.")
    #expect(
      parsed?.hosts == [
        HostMentionRef(
          id: "h1",
          hostId: "host_friend",
          name: "friendMac",
          platform: "darwin",
          hostName: nil,
          status: "online"
        )
      ]
    )
    #expect(HostMentionPrompt.readableText(prompt) == "Run integration tests on @friendMac please.")
  }

  @Test("splits plural block with local host, hostName, and colliding name prefixes")
  func splitsPluralWithLocalAndPrefixCollision() {
    let prompt = """
      Sync [@Studio Mac] and [@Studio Mac #2] now.

      \(HostMentionPrompt.pluralHeader)
      - [@Studio Mac] (`host`: `local`, `name`: `Studio Mac`, `platform`: `darwin`, `hostName`: `MBP.local`, `status`: `online`)
      - [@Studio Mac #2] (`host`: `host_win`, `name`: `Studio Mac`, `platform`: `win32`, `status`: `standby`)
      """

    let parsed = HostMentionPrompt.split(prompt)
    #expect(parsed != nil)
    #expect(parsed?.text == "Sync [[host:h1]] and [[host:h2]] now.")
    #expect(parsed?.hosts.count == 2)
    #expect(parsed?.hosts[0].hostId == nil)
    #expect(parsed?.hosts[0].hostName == "MBP.local")
    #expect(parsed?.hosts[1].hostId == "host_win")
    #expect(parsed?.hosts[1].platform == "win32")
    #expect(parsed?.hosts[1].status == "standby")
  }

  @Test("extracts computer block even when followed by canonical session or artifact blocks")
  func extractsBeforeTrailingSessionAndArtifactBlocks() {
    let prompt = """
      Compare [@friendMac] with [@Previous session]

      \(HostMentionPrompt.singleHeader)
      - [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`, `status`: `online`)

      Referenced session (user-selected; you may call `get_session`, `read_session_history`, or `send_message` on it):
      - [@Previous session] (`sessionId`: `sess-1`)

      Attached artifact (use `read_artifact` to inspect):
      - [Plan](kettu://artifact/art_01J9Z3K4V5W6X7Y8Z9A0B1C2D3) (`art_01J9Z3K4V5W6X7Y8Z9A0B1C2D3`, document)
      """

    let parsed = HostMentionPrompt.split(prompt)
    #expect(parsed != nil)
    #expect(parsed?.hosts.map(\.name) == ["friendMac"])
    #expect(parsed?.text.hasPrefix("Compare [[host:h1]] with [@Previous session]\n\nReferenced session") == true)
    #expect(parsed?.text.contains("Referenced computer") == false)
  }

  @Test("ignores malformed blocks, unknown platforms, or mid-message pasted headers")
  func rejectsMalformedOrNonTrailingBlocks() {
    let midMessage = """
      Here is an example:

      \(HostMentionPrompt.singleHeader)
      - [@friendMac] (`host`: `host_friend`, `name`: `friendMac`, `platform`: `darwin`)

      And here is regular follow-up prose.
      """
    #expect(HostMentionPrompt.split(midMessage) == nil)

    let badPlatform = """
      Run on [@box]

      \(HostMentionPrompt.singleHeader)
      - [@box] (`host`: `host_x`, `name`: `box`, `platform`: `solaris`)
      """
    #expect(HostMentionPrompt.split(badPlatform) == nil)
  }

  @Test("findTokens scans linear spans and QueuedPrompt preview strips computer block")
  func findsTokensAndCleansQueuePreview() throws {
    let prompt = """
      Build on [@gpu-box]

      \(HostMentionPrompt.singleHeader)
      - [@gpu-box] (`host`: `host_gpu`, `name`: `gpu-box`, `platform`: `linux`, `status`: `standby`)
      """
    let parsed = try #require(HostMentionPrompt.split(prompt))
    let tokens = HostMentionPrompt.findTokens(in: parsed.text) { parsed.hostsById[$0] }
    #expect(tokens.count == 1)
    #expect(tokens[0].host.name == "gpu-box")
    #expect(parsed.text[tokens[0].range] == "[[host:h1]]")

    let queued = QueuedPrompt(id: "q1", content: [.text(prompt)], at: 1)
    #expect(queued.previewSnippet == .text("Build on @gpu-box"))
    #expect(SessionMentions.visibleText(prompt) == "Build on @gpu-box")
  }
}
