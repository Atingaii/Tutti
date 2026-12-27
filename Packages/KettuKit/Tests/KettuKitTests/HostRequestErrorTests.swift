import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class StubErrorChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  init(_ handler: @escaping @Sendable (String, JSONValue) async throws -> JSONValue) {
    self.handler = handler
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

private final class InMemoryTransport: Transport {
  private let peerBox = Mutex<InMemoryTransport?>(nil)
  private let closed = Mutex(false)
  private let incoming: AsyncStream<Data>
  private let continuation: AsyncStream<Data>.Continuation

  init() {
    (self.incoming, self.continuation) = AsyncStream.makeStream(of: Data.self)
  }

  static func pair() -> (client: InMemoryTransport, host: InMemoryTransport) {
    let a = InMemoryTransport()
    let b = InMemoryTransport()
    a.peerBox.withLock { $0 = b }
    b.peerBox.withLock { $0 = a }
    return (a, b)
  }

  func send(_ frame: Data) throws {
    guard !closed.withLock({ $0 }), let peer = peerBox.withLock({ $0 }), !peer.closed.withLock({ $0 }) else {
      throw TransportError.closed
    }
    peer.continuation.yield(frame)
  }

  func receive() async throws -> Data {
    for await frame in incoming {
      return frame
    }
    throw TransportError.closed
  }

  func close() {
    let wasOpen = closed.withLock { flag -> Bool in
      guard !flag else { return false }
      flag = true
      return true
    }
    if wasOpen {
      continuation.finish()
      if let peer = peerBox.withLock({ $0 }) {
        peer.close()
      }
    }
  }
}

@Suite struct HostRequestErrorTests {
  @Test func genericRestrictedErrorsAreNotOfficialRelayRestrictedAndPreserveHostMessage() async throws {
    let rewindMessage = "Cannot rewind this message because the agent does not support rewind."
    let rewindError = HostRequestError(code: "restricted", message: rewindMessage)
    #expect(!rewindError.officialRelayRestricted)
    #expect(!rewindError.isOfficialRelayRestricted)
    #expect(rewindError.failureDisplay == .hostMessage(rewindMessage))

    // Generic `code == "restricted"` payloads parsed from host JSON (e.g. rewind, unreadable
    // attachment, path permission denied, archived session, workflow/plugin restriction, or
    // mobile device streaming restriction) must not be misclassified as Remote Desktop relay blocks.
    let samples: [(JSONValue, String)] = [
      (
        ["code": "restricted", "message": "Cannot edit from here on an archived session."],
        "Cannot edit from here on an archived session."
      ),
      (
        [
          "code": "restricted",
          "message": "Attachment cannot be read outside the workspace.",
          "data": ["reason": "outside_project"],
        ],
        "Attachment cannot be read outside the workspace."
      ),
      (
        [
          "code": "restricted",
          "message": "Workflow step cannot be modified directly.",
          "data": ["worktreeGone": true],
        ],
        "Workflow step cannot be modified directly."
      ),
      (
        [
          "code": "restricted",
          "key": "devices.mainRelayRestricted",
          "message": "Device screen streaming is disabled over the primary fallback relay.",
        ],
        "Device screen streaming is disabled over the primary fallback relay."
      ),
    ]

    for (payload, expectedMessage) in samples {
      let parsed = HostRequestError.from(hostError: payload, fallbackMessage: "fallback")
      #expect(parsed.code == "restricted")
      #expect(!parsed.officialRelayRestricted)
      #expect(!parsed.isOfficialRelayRestricted)
      #expect(parsed.failureDisplay == .hostMessage(expectedMessage))
    }

    // End-to-end through `HostClient.rewind` (`sessions.rewind`): must keep the real host message.
    let channel = StubErrorChannel { method, _ in
      #expect(method == "sessions.rewind")
      throw HostRequestError.from(
        hostError: ["code": "restricted", "message": .string(rewindMessage)],
        fallbackMessage: "fallback"
      )
    }
    let client = HostClient(channel: channel)
    do {
      _ = try await client.rewind("s-1", entryId: "u-1", draft: [])
      Issue.record("Expected sessions.rewind to throw HostRequestError")
    } catch let error as HostRequestError {
      #expect(error.code == "restricted")
      #expect(!error.isOfficialRelayRestricted)
      #expect(error.failureDisplay == .hostMessage(rewindMessage))
    }
  }

  @Test func remoteDesktopOfficialAndMainRelayRestrictionsRemainDetected() {
    let directFlag = HostRequestError(
      code: "restricted",
      message: "Blocked by relay policy",
      officialRelayRestricted: true
    )
    #expect(directFlag.officialRelayRestricted)
    #expect(directFlag.isOfficialRelayRestricted)
    #expect(directFlag.failureDisplay == .officialRelayRestricted)

    let officialKey = HostRequestError(
      code: "restricted",
      message: "Blocked by relay policy",
      key: "remoteDesktop.officialRelayRestricted"
    )
    #expect(officialKey.officialRelayRestricted)
    #expect(officialKey.isOfficialRelayRestricted)
    #expect(officialKey.failureDisplay == .officialRelayRestricted)

    let mainKey = HostRequestError(
      code: "restricted",
      message: "Blocked by main relay policy",
      key: "remoteDesktop.mainRelayRestricted"
    )
    #expect(mainKey.officialRelayRestricted)
    #expect(mainKey.isOfficialRelayRestricted)
    #expect(mainKey.failureDisplay == .officialRelayRestricted)

    let canonical = ClientDataLane.officialRelayRestrictedError(p2pReason: .symmetricNat, retryAfterMs: 15_000)
    #expect(canonical.code == "restricted")
    #expect(canonical.isOfficialRelayRestricted)
    #expect(canonical.p2pReason == .symmetricNat)
    #expect(canonical.retryAfterMs == 15_000)
    #expect(canonical.failureDisplay == .officialRelayRestricted)

    let wirePayloads: [JSONValue] = [
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "key": "remoteDesktop.officialRelayRestricted",
      ],
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "key": "remoteDesktop.mainRelayRestricted",
      ],
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "data": ["key": "remoteDesktop.officialRelayRestricted"],
      ],
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "data": ["officialRelayRestricted": true, "p2pReason": "udp_blocked"],
      ],
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "data": ["officialRelayRestricted": false, "mainRelayRestricted": true],
      ],
      [
        "code": "restricted",
        "message": "Remote desktop blocked",
        "officialRelayRestricted": true,
      ],
    ]

    for payload in wirePayloads {
      let parsed = HostRequestError.from(hostError: payload, fallbackMessage: "fallback")
      #expect(parsed.officialRelayRestricted)
      #expect(parsed.isOfficialRelayRestricted)
      #expect(parsed.failureDisplay == .officialRelayRestricted)
    }
  }

  @Test func failureDisplayMapsTransportAndEmptyHostErrorsConsistently() {
    #expect(HostRequestError(code: "offline", message: "off").failureDisplay == .offline)
    #expect(HostRequestError(code: "host_restarted", message: "drop").failureDisplay == .hostRestarted)
    #expect(HostRequestError(code: "timeout", message: "late").failureDisplay == .timeout)
    #expect(HostRequestError(code: "unknown_method", message: "old").failureDisplay == .unknownMethod)
    #expect(HostRequestError(code: "busy", message: "").failureDisplay == .busyEmpty)
    #expect(
      HostRequestError(code: "busy", message: "Session is busy").failureDisplay == .hostMessage("Session is busy"))
    #expect(HostRequestError(code: "not_found", message: "").failureDisplay == .notFoundEmpty)
    #expect(
      HostRequestError(code: "not_found", message: "Missing file").failureDisplay == .hostMessage("Missing file")
    )
    #expect(HostRequestError(code: "forbidden", message: "Denied").failureDisplay == .hostMessage("Denied"))
  }

  @Test func remoteDesktopClientMarksBareRestrictedErrorsWithoutAffectingOtherCodes() async throws {
    let bareRestrictedChannel = StubErrorChannel { _, _ in
      throw HostRequestError(
        code: "restricted",
        message: "Remote desktop video streaming is not supported over the Sponsor Relay Pool or main fallback relay."
      )
    }
    let restrictedClient = RemoteDesktopClient(channel: bareRestrictedChannel)
    do {
      _ = try await restrictedClient.open(mode: .control)
      Issue.record("Expected remoteDesktop.open to throw restricted error")
    } catch let error as HostRequestError {
      #expect(error.code == "restricted")
      #expect(error.isOfficialRelayRestricted)
      #expect(error.failureDisplay == .officialRelayRestricted)
    }

    let forbiddenChannel = StubErrorChannel { _, _ in
      throw HostRequestError(code: "forbidden", message: "Method is only allowed locally on the host computer")
    }
    let forbiddenClient = RemoteDesktopClient(channel: forbiddenChannel)
    do {
      _ = try await forbiddenClient.open(mode: .control)
      Issue.record("Expected remoteDesktop.open to throw forbidden error")
    } catch let error as HostRequestError {
      #expect(error.code == "forbidden")
      #expect(!error.isOfficialRelayRestricted)
      #expect(error.failureDisplay == .hostMessage("Method is only allowed locally on the host computer"))
    }
  }

  @Test func remoteDesktopBinarySessionMarksBareHostRestrictedStreamRejectionsAndCancels() async throws {
    let hostKey = NoiseKeyPair()
    let deviceKey = NoiseKeyPair()

    // Case 1: Host rejects `rd/control` open with bare `code: "restricted"` (no `key`/`data`).
    do {
      let (clientTransport, hostTransport) = InMemoryTransport.pair()
      let hostTask = Task {
        let initial = try await hostTransport.receive()
        var hs = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
        _ = try hs.readMessage(initial)
        try hostTransport.send(try hs.writeMessage())
        let ciphers = try hs.split()
        var channel = NoiseChannel(ciphers: ciphers)
        _ = try channel.open(try await hostTransport.receive())
        let welcome: JSONValue = [
          "type": "welcome",
          "protocol": 4,
          "host": ["name": "Mac", "platform": "macOS", "version": "1.0.0"],
          "features": ["data-lane"],
          "terminal": true,
          "addresses": [],
        ]
        for frame in try channel.seal(.json(welcome)) { try hostTransport.send(frame) }

        let muxTransport = NoiseStreamMuxTransport(transport: hostTransport, channel: channel)
        let hostMux = StreamMux(
          role: .responder,
          transport: muxTransport,
          onIncoming: { req in
            req.reject(HostRequestError(code: "restricted", message: "Blocked over relay"))
          }
        )
        var recv = channel
        while !Task.isCancelled {
          let frame = try await hostTransport.receive()
          if case .json(let json)? = try recv.open(frame) {
            hostMux.handleJson(json)
          }
        }
      }
      defer {
        hostTask.cancel()
        hostTransport.close()
      }

      let lane = try await ClientDataLane.handshake(
        transport: clientTransport,
        hostKey: hostKey.publicKey,
        deviceKey: deviceKey,
        client: ClientInfo(version: "1.0.0", platform: "iOS 27.2"),
        routeKind: .direct
      )
      defer { lane.close() }

      let session = RemoteDesktopBinarySession.attach(lane: lane)
      defer { session.close() }

      var receivedError: HostRequestError?
      for await event in session.events {
        if case .error(let err) = event {
          receivedError = err
          break
        }
      }
      let err = try #require(receivedError)
      #expect(err.code == "restricted")
      #expect(err.isOfficialRelayRestricted)
      #expect(err.failureDisplay == .officialRelayRestricted)
    }

    // Case 2: Host cancels an active `rd/control` stream with bare `code: "restricted"`.
    do {
      let (clientTransport, hostTransport) = InMemoryTransport.pair()
      let hostTask = Task {
        let initial = try await hostTransport.receive()
        var hs = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
        _ = try hs.readMessage(initial)
        try hostTransport.send(try hs.writeMessage())
        let ciphers = try hs.split()
        var channel = NoiseChannel(ciphers: ciphers)
        _ = try channel.open(try await hostTransport.receive())
        let welcome: JSONValue = [
          "type": "welcome",
          "protocol": 4,
          "host": ["name": "Mac", "platform": "macOS", "version": "1.0.0"],
          "features": ["data-lane"],
          "terminal": true,
          "addresses": [],
        ]
        for frame in try channel.seal(.json(welcome)) { try hostTransport.send(frame) }

        let muxTransport = NoiseStreamMuxTransport(transport: hostTransport, channel: channel)
        let hostMux = StreamMux(
          role: .responder,
          transport: muxTransport,
          onIncoming: { req in
            let stream = req.accept(initWindow: 262_144)
            if case .plugin(_, RemoteDesktopBinaryConstants.controlChannel) = req.target {
              Task {
                try? await Task.sleep(for: .milliseconds(30))
                stream.cancel(HostRequestError(code: "restricted", message: "Moved to blocked relay"))
              }
            }
          }
        )
        var recv = channel
        while !Task.isCancelled {
          let frame = try await hostTransport.receive()
          if case .json(let json)? = try recv.open(frame) {
            hostMux.handleJson(json)
          }
        }
      }
      defer {
        hostTask.cancel()
        hostTransport.close()
      }

      let lane = try await ClientDataLane.handshake(
        transport: clientTransport,
        hostKey: hostKey.publicKey,
        deviceKey: deviceKey,
        client: ClientInfo(version: "1.0.0", platform: "iOS 27.2"),
        routeKind: .direct
      )
      defer { lane.close() }

      let session = RemoteDesktopBinarySession.attach(lane: lane)
      defer { session.close() }

      var receivedError: HostRequestError?
      for await event in session.events {
        if case .error(let err) = event {
          receivedError = err
          break
        }
      }
      let err = try #require(receivedError)
      #expect(err.code == "restricted")
      #expect(err.isOfficialRelayRestricted)
      #expect(err.failureDisplay == .officialRelayRestricted)
    }
  }
}
