import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import KettuKit
@testable import KettuP2P

@Suite struct P2PValidationAndStatsTests {
  @Test func validatesSdpDataChannelOnlyAndAntiAbuseLimits() {
    let validSdp = """
      v=0\r
      o=- 12345 2 IN IP4 127.0.0.1\r
      s=-\r
      t=0 0\r
      m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r
      c=IN IP4 0.0.0.0\r
      a=mid:0\r
      a=sctp-port:5000\r
      """
    #expect(P2PValidation.onlyDataSection(validSdp))

    // Reject audio or video media sections
    let withAudio = validSdp + "\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"
    let withVideo = validSdp + "\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
    #expect(!P2PValidation.onlyDataSection(withAudio))
    #expect(!P2PValidation.onlyDataSection(withVideo))

    // Reject zero or multiple m=application sections
    let noMedia = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n"
    let twoApps = validSdp + "\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
    #expect(!P2PValidation.onlyDataSection(noMedia))
    #expect(!P2PValidation.onlyDataSection(twoApps))

    // Reject SDP exceeding 16_384 UTF-8 bytes
    let huge = validSdp + "\r\na=x-pad:" + String(repeating: "a", count: P2PConstants.maxSdpBytes)
    #expect(!P2PValidation.onlyDataSection(huge))

    // Candidate normalization & length limit
    let prefixed = "a=candidate:1 1 UDP 2122252543 192.168.1.10 54321 typ host"
    #expect(
      P2PValidation.normalizeCandidateLine(prefixed) == "candidate:1 1 UDP 2122252543 192.168.1.10 54321 typ host")

    let validCandidateMsg = P2pMessage(json: [
      "type": "p2p.candidate",
      "id": "attempt-1",
      "candidate": .string(prefixed),
      "mid": "0",
    ])
    #expect(validCandidateMsg != nil)

    let hugeCandidate = "candidate:" + String(repeating: "1", count: P2PConstants.maxCandidateBytes)
    #expect(
      P2pMessage(json: [
        "type": "p2p.candidate",
        "id": "attempt-1",
        "candidate": .string(hugeCandidate),
        "mid": "0",
      ]) == nil)
  }

  @Test func normalizesAndSelectsStunOnlyServersRejectingTurn() {
    let raw = [
      "turn:turn.example.com:3478",
      "turns:turns.example.com:5349",
      "stun1.kettu.sh:3478",
      "stun:stun1.kettu.sh:3478",  // duplicate after normalization
      "stun:[2001:db8::1]:3478",
      "stun:203.0.113.10:3478",
      "stun:stun4.kettu.sh:3478",
    ]
    let selected = P2PValidation.selectStunServers(raw)
    #expect(selected.count == 3)
    #expect(selected.allSatisfy { $0.hasPrefix("stun:") })
    #expect(!selected.contains { $0.hasPrefix("turn:") || $0.hasPrefix("turns:") })
    #expect(selected.contains("stun:stun1.kettu.sh:3478"))
    #expect(selected.contains("stun:[2001:db8::1]:3478"))
    #expect(selected.contains("stun:203.0.113.10:3478"))
  }

  @Test func classifiesNatFromMultiStunCandidates() {
    // 1. No srflx when STUN servers were configured -> udp_blocked
    let hostOnly = [
      "candidate:1 1 UDP 2122252543 192.168.1.10 50001 typ host"
    ]
    #expect(
      P2PValidation.diagnoseNatFromCandidates(hostOnly, hadStunServers: true, fallback: .timeout) == .udpBlocked)
    #expect(
      P2PValidation.diagnoseNatFromCandidates(hostOnly, hadStunServers: false, fallback: .timeout) == .timeout)

    // 2. Two srflx candidates from same host raddr/rport mapping to DIFFERENT external ports -> symmetric_nat
    let symmetric = [
      "candidate:1 1 UDP 1694498815 198.51.100.2 41001 typ srflx raddr 192.168.1.10 rport 50001",
      "candidate:2 1 UDP 1694498815 198.51.100.2 41009 typ srflx raddr 192.168.1.10 rport 50001",
    ]
    #expect(
      P2PValidation.diagnoseNatFromCandidates(symmetric, hadStunServers: true, fallback: .timeout) == .symmetricNat)

    // 3. Consistent external port across STUN servers (cone NAT) -> preserves fallback reason
    let cone = [
      "candidate:1 1 UDP 1694498815 198.51.100.2 41001 typ srflx raddr 192.168.1.10 rport 50001",
      "candidate:2 1 UDP 1694498815 198.51.100.2 41001 typ srflx raddr 192.168.1.10 rport 50001",
    ]
    #expect(
      P2PValidation.diagnoseNatFromCandidates(cone, hadStunServers: true, fallback: .iceFailed) == .iceFailed)
  }

  @Test func p2pBackoffProgresses15s30s60s120sAndResets() {
    var now: Int64 = 100_000
    var backoff = P2pBackoff()
    #expect(backoff.canAttempt(nowMs: now))

    backoff.recordFailure(reason: .timeout, nowMs: now)
    #expect(!backoff.canAttempt(nowMs: now))
    #expect(backoff.retryAfterMs(nowMs: now) == 15_000)

    now += 15_000
    #expect(backoff.canAttempt(nowMs: now))

    backoff.recordFailure(reason: .symmetricNat, nowMs: now)
    #expect(backoff.retryAfterMs(nowMs: now) == 30_000)

    now += 30_000
    backoff.recordFailure(reason: .udpBlocked, nowMs: now)
    #expect(backoff.retryAfterMs(nowMs: now) == 60_000)

    now += 60_000
    backoff.recordFailure(reason: .iceFailed, nowMs: now)
    #expect(backoff.retryAfterMs(nowMs: now) == 120_000)

    now += 120_000
    backoff.recordFailure(reason: .iceFailed, nowMs: now)
    #expect(backoff.retryAfterMs(nowMs: now) == 120_000)

    backoff.reset()
    #expect(backoff.canAttempt(nowMs: now))
    #expect(backoff.retryAfterMs(nowMs: now) == 0)
  }

  @Test func verifiesSignedRegionListStunEndpointsAndRelayStatsP2pSchema() throws {
    func b64url(_ data: Data) -> String {
      data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    }
    // 1. Signed RegionList with stun entries (bare host:port + [ipv6]:port; rejecting turn:)
    let signingKey = Curve25519.Signing.PrivateKey()
    let pubKeyB64Url = b64url(signingKey.publicKey.rawRepresentation)
    let payloadObj: JSONValue = [
      "v": 1,
      "serial": 42,
      "issuedAt": 1_700_000_000,
      "regions": [],
      "stun": [
        "stun.kettu.sh:3478",
        "[2001:db8::2]:3478",
        "turn:forbidden.example.com:3478",
        "turns:forbidden.example.com:5349",
      ],
    ]
    let payloadData = try JSONEncoder().encode(payloadObj)
    let payloadB64Url = b64url(payloadData)
    let sig = try signingKey.signature(for: Data((RelayRegions.context + payloadB64Url).utf8))
    let signed = SignedRegionList(
      key: "test1",
      payload: payloadB64Url,
      signature: b64url(sig)
    )
    let verified = try #require(
      RelayRegions.verify(signed, main: Relay.main, keys: ["test1": pubKeyB64Url])
    )
    #expect(verified.serial == 42)
    #expect(verified.stun == ["stun.kettu.sh:3478", "[2001:db8::2]:3478"])
    #expect(
      P2PValidation.selectStunServers(verified.stun)
        == ["stun:stun.kettu.sh:3478", "stun:[2001:db8::2]:3478"])

    // 2. RelayStats P2P anonymous daily reporting (emitted when attempts > 0 even with zero relay dials)
    var stats = RelayStats()
    let day1 = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14
    let day2 = Date(timeIntervalSince1970: 1_700_086_400)  // 2023-11-15
    stats.punched(opened: true, at: day1)
    stats.punched(opened: false, reason: .timeout, at: day1)
    stats.punched(opened: false, reason: .symmetricNat, at: day1)
    stats.punched(opened: false, reason: .udpBlocked, at: day1)
    stats.punched(opened: false, reason: .iceFailed, at: day1)

    let dueReport = stats.due(at: day2)
    let report = try #require(dueReport)
    let p2pJson = try #require(report["p2p"])
    #expect(p2pJson["attempts"]?.intValue == 5)
    #expect(p2pJson["opened"]?.intValue == 1)
    #expect(p2pJson["failedTimeout"]?.intValue == 1)
    #expect(p2pJson["failedSymmetricNat"]?.intValue == 1)
    #expect(p2pJson["failedUdpBlocked"]?.intValue == 1)

    // Verify sum clamping when invalid counts are supplied directly
    let clampedObj = P2pDayStats(
      attempts: 2,
      opened: 2,
      failedTimeout: 5,
      failedSymmetricNat: 5,
      failedUdpBlocked: 5
    ).json
    #expect(clampedObj["attempts"]?.intValue == 2)
    #expect(clampedObj["opened"]?.intValue == 2)
    #expect(clampedObj["failedTimeout"] == nil)
    #expect(clampedObj["failedSymmetricNat"] == nil)
    #expect(clampedObj["failedUdpBlocked"] == nil)
  }

  @Test func libDataChannelLoopbackPunchNoiseStreamMuxAndRemoteDesktopEndToEnd() async throws {
    // Pure loopback (zero STUN / zero external network): real libdatachannel ICE + DTLS + SCTP!
    let clientSystem = LibDataChannelPeerSystem { [] }
    let hostSystem = LibDataChannelPeerSystem { [] }

    let hostKey = NoiseKeyPair()
    let deviceKey = NoiseKeyPair()

    let hostTransportBox = Mutex<CheckedContinuation<DataChannelTransport, Never>?>(nil)
    let hostTransportReady = Mutex<DataChannelTransport?>(nil)
    let offerBox = Mutex<PeerOffer?>(nil)

    let hostAnswers = PeerAnswers(
      system: hostSystem,
      timeout: .seconds(10),
      send: { msg in
        offerBox.withLock { $0 }?.signal(msg)
      },
      accept: { transport, label in
        guard label == .data else {
          transport.close()
          return
        }
        let waiter = hostTransportBox.withLock { cont -> CheckedContinuation<DataChannelTransport, Never>? in
          if let cont {
            return cont
          }
          hostTransportReady.withLock { $0 = transport }
          return nil
        }
        if let waiter {
          hostTransportBox.withLock { $0 = nil }
          waiter.resume(returning: transport)
        }
      }
    )

    let offer = PeerOffer(
      system: clientSystem,
      label: .data,
      timeout: .seconds(10),
      send: { msg in
        hostAnswers.signal(msg)
      }
    )
    offerBox.withLock { $0 = offer }

    defer {
      offer.close()
      hostAnswers.close()
    }

    // 1. Wait for both sides of the real libdatachannel "kettu-data" DataChannel to open
    async let clientDcTask = offer.waitForOpen()
    async let hostDcTask: DataChannelTransport = withCheckedContinuation { continuation in
      if let already = hostTransportReady.withLock({ $0 }) {
        continuation.resume(returning: already)
      } else {
        hostTransportBox.withLock { $0 = continuation }
      }
    }

    let (clientTransport, hostTransport) = try await (clientDcTask, hostDcTask)

    // 2. Run Noise_IK (`hello.role = "data"`) + StreamMux responder on the host side
    let hostControlReceived = ControlLog()
    let hostServerTask = Task<Void, any Error> {
      var hs = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
      let msg1 = try await hostTransport.receive()
      _ = try hs.readMessage(msg1)
      try hostTransport.send(try hs.writeMessage())
      var hostChannel = NoiseChannel(ciphers: try hs.split())

      // Read `hello { role: "data" }`
      guard case .json(let hello)? = try hostChannel.open(try await hostTransport.receive()) else {
        throw TransportError.closed
      }
      #expect(hello["type"]?.stringValue == "hello")
      #expect(hello["role"]?.stringValue == "data")

      let welcome: JSONValue = [
        "type": "welcome",
        "protocol": 4,
        "host": ["name": "Loopback Mac", "platform": "macOS", "version": "1.0.0"],
        "features": ["data-lane", "p2p", "p2p-data"],
        "terminal": true,
        "addresses": [],
      ]
      for frame in try hostChannel.seal(.json(welcome)) {
        try hostTransport.send(frame)
      }

      let hostMuxTransport = NoiseStreamMuxTransport(transport: hostTransport, channel: hostChannel)
      let videoStreamBox = Mutex<MuxStream?>(nil)
      let hostMux = StreamMux(
        role: .responder,
        transport: hostMuxTransport,
        onIncoming: { req in
          guard case .plugin(let pluginId, let channelName) = req.target,
            pluginId == RemoteDesktopBinaryConstants.pluginId
          else {
            req.reject(HostRequestError(code: "unsupported", message: "unknown"))
            return
          }
          if channelName == RemoteDesktopBinaryConstants.controlChannel {
            let viewerId = req.meta?["viewerId"]?.stringValue ?? "rd_test"
            let stream = req.accept(initWindow: RemoteDesktopBinaryConstants.controlInitWindow)
            Task {
              let ready: JSONValue = [
                "type": "session.ready",
                "viewerId": .string(viewerId),
                "mode": "control",
                "displays": [
                  [
                    "id": 1, "index": 0, "name": "Built-in", "width": 1920, "height": 1080,
                    "scaleFactor": 2.0, "primary": true,
                  ]
                ],
                "activeDisplayIndex": 0,
                "codec": "h264",
                "hardware": true,
                "width": 1920,
                "height": 1080,
              ]
              if let bytes = try? RemoteDesktopBinaryCodec.encodeControlMessage(ready) {
                try? await stream.write(bytes)
              }
              var ctrlDecoder = RemoteDesktopControlDecoder()
              for await ev in stream.events {
                if case .data(let chunk) = ev {
                  stream.consume(chunk.count)
                  if let msgs = try? ctrlDecoder.push(chunk) {
                    for m in msgs {
                      hostControlReceived.messages.withLock { $0.append(m) }
                      if m["type"]?.stringValue == "session.ping", let id = m["id"]?.intValue,
                        let sent = m["sentAtMs"]?.intValue
                      {
                        let pong: JSONValue = [
                          "type": "session.pong",
                          "id": .int(id),
                          "sentAtMs": .int(sent),
                          "hostTimeMs": .int(sent + 2),
                        ]
                        if let encoded = try? RemoteDesktopBinaryCodec.encodeControlMessage(pong) {
                          try? await stream.write(encoded)
                        }
                      }
                    }
                  }
                }
              }
            }
          } else if channelName == RemoteDesktopBinaryConstants.videoChannel {
            let stream = req.accept(initWindow: RemoteDesktopBinaryConstants.videoInitWindow)
            videoStreamBox.withLock { $0 = stream }
            Task {
              let packet = RemoteDesktopVideoPacket(
                kind: .key,
                displayIndex: 0,
                cursorIncluded: false,
                hardwareEncoded: true,
                seq: 1,
                timestampUs: 55_555,
                width: 1920,
                height: 1080,
                payload: Data([0x00, 0x00, 0x00, 0x02, 0x65, 0x88])
              )
              if let encoded = try? RemoteDesktopBinaryCodec.encodeVideoPacket(packet) {
                try? await stream.write(encoded)
              }
            }
          }
        }
      )

      var recvChannel = hostChannel
      while !Task.isCancelled {
        let frame = try await hostTransport.receive()
        switch try recvChannel.open(frame) {
        case .json(let json)?:
          hostMux.handleJson(json)
        case .bytes(let sid, let bytes)?:
          hostMux.handleBytes(stream: sid, data: bytes)
        case nil:
          break
        }
      }
    }
    defer {
      hostServerTask.cancel()
      hostTransport.close()
    }

    // 3. Client handshakes Data Lane over real P2P DataChannel and opens RemoteDesktopBinarySession
    let lane = try await ClientDataLane.handshake(
      transport: clientTransport,
      hostKey: hostKey.publicKey,
      deviceKey: deviceKey,
      client: ClientInfo(version: "1.0.0", platform: "iOS 27.2"),
      routeKind: .p2p
    )
    defer { lane.close() }
    #expect(lane.routeKind == .p2p)

    let rdSession = RemoteDesktopBinarySession.attach(
      lane: lane,
      params: RemoteDesktopBinaryOpenParams(mode: .control, quality: .auto, localCursor: true)
    )
    defer { rdSession.close() }

    var sawReady = false
    var sawVideo = false
    var sawPong = false

    for await inbound in rdSession.events {
      switch inbound {
      case .control(.sessionReady(_, let mode, let displays, _, _, let hw, let w, let h, _, _, _)):
        sawReady = true
        #expect(mode == .control)
        #expect(displays.count == 1)
        #expect(hw == true)
        #expect(w == 1920 && h == 1080)
        rdSession.send(.sessionPing(id: 9, sentAtMs: 12_345))
        rdSession.send(.input(.mouseMove(x: 0.4, y: 0.6)))

      case .video(let pkt):
        sawVideo = true
        #expect(pkt.kind == .key)
        #expect(!pkt.cursorIncluded)
        #expect(pkt.hardwareEncoded)
        #expect(pkt.seq == 1)
        #expect(pkt.payload == Data([0x00, 0x00, 0x00, 0x02, 0x65, 0x88]))
        rdSession.send(.videoAck(seq: Int(pkt.seq), recvAtUs: 100_000, bytes: pkt.wireByteCount))

      case .control(.sessionPong(let id, let sent, _)):
        if id == 9 && sent == 12_345 { sawPong = true }

      case .error(let err):
        Issue.record("Unexpected binary RD session error: \(err)")
        break

      default:
        break
      }
      if sawReady && sawVideo && sawPong { break }
    }

    #expect(sawReady)
    #expect(sawVideo)
    #expect(sawPong)

    // Give host a brief moment to ingest final `video.ack`
    try await Task.sleep(for: .milliseconds(80))
    let receivedTypes = hostControlReceived.messages.withLock { $0.compactMap { $0["type"]?.stringValue } }
    #expect(receivedTypes.contains("session.ping"))
    #expect(receivedTypes.contains("input"))
    #expect(receivedTypes.contains("video.ack"))
  }

  @Test func peerAnswersEnforcesRateLimitSixPerSixtySeconds() {
    let clock = Mutex<Int64>(50_000)
    let replies = Mutex<[P2pMessage]>([])
    let answers = PeerAnswers(
      system: LibDataChannelPeerSystem { [] },
      maxOffersPerWindow: 6,
      rateLimitWindowMs: 60_000,
      nowMs: { clock.withLock { $0 } },
      send: { msg in replies.withLock { $0.append(msg) } },
      accept: { transport, _ in transport.close() }
    )
    defer { answers.close() }

    let validSdp =
      "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"

    for i in 1...6 {
      answers.signal(.offer(id: "offer-\(i)", sdp: validSdp))
    }
    answers.signal(.offer(id: "offer-7", sdp: validSdp))

    let gotRateLimited = replies.withLock { msgs in
      msgs.contains { msg in
        if case .close(let id, let reason) = msg {
          return id == "offer-7" && reason == .rateLimited
        }
        return false
      }
    }
    #expect(gotRateLimited)
  }

  @Test func controlLaneOnOfficialRelayUpgradesDataLaneViaRealP2pSignaling() async throws {
    let hostKey = NoiseKeyPair()
    let deviceKey = NoiseKeyPair()
    let clientSystem = LibDataChannelPeerSystem { [] }
    let hostSystem = LibDataChannelPeerSystem { [] }
    let officialMain = "https://relay.kettu.sh"
    let relayDialCount = Mutex(0)
    let sawHelloP2pFeatures = Mutex(false)

    let socket = OfficialRelayWithP2pHostSocket(
      hostKey: hostKey,
      hostSystem: hostSystem,
      onHelloFeatures: { features in
        if features.contains(P2PConstants.feature) && features.contains(P2PConstants.dataFeature) {
          sawHelloP2pFeatures.withLock { $0 = true }
        }
      }
    )

    let relayAccess = RemoteChannel.RelayAccess(
      main: officialMain,
      token: { _ in "valid-token" },
      open: { _, _ in
        relayDialCount.withLock { $0 += 1 }
        return socket
      }
    )
    let host = KnownHost(
      name: "P2P Mac",
      publicKey: hostKey.publicKey,
      addresses: [],
      relay: HostRelay(id: "abcdef0123456789abcdef0123456789", urls: [officialMain])
    )
    let channel = RemoteChannel(
      host: host,
      client: ClientInfo(version: "1.0.0", platform: "iOS 27.2"),
      deviceKey: { deviceKey },
      relay: relayAccess,
      peers: clientSystem,
      connect: { _ in throw TransportError.closed }
    )

    let messages = channel.messages()
    for await msg in messages {
      if case .state(.connected) = msg { break }
    }
    #expect(sawHelloP2pFeatures.withLock { $0 })
    #expect(relayDialCount.withLock { $0 } == 1)

    // Dial Data Lane with `.noOfficial`: must signal over Control Lane, punch real libdatachannel
    // `kettu-data`, complete Noise_IK `role: "data"`, and NEVER dial the official relay again!
    let lane = try await ClientDataLane.dial(via: channel, policy: .noOfficial)
    defer { lane.close() }
    #expect(lane.routeKind == .p2p)
    #expect(relayDialCount.withLock { $0 } == 1)

    await channel.stop()
    socket.close()
  }
}

private final class OfficialRelayWithP2pHostSocket: RelaySocket {
  private let hostKey: NoiseKeyPair
  private let hostSystem: LibDataChannelPeerSystem
  private let onHelloFeatures: @Sendable (Set<String>) -> Void
  private let inbox: AsyncStream<RelaySocketMessage>
  private let inboxCont: AsyncStream<RelaySocketMessage>.Continuation
  private let closed = Mutex(false)
  private let state = Mutex<(channel: NoiseChannel?, answers: PeerAnswers?)>((nil, nil))
  private let dataTasks = Mutex<[Task<Void, Never>]>([])

  init(
    hostKey: NoiseKeyPair,
    hostSystem: LibDataChannelPeerSystem,
    onHelloFeatures: @escaping @Sendable (Set<String>) -> Void
  ) {
    self.hostKey = hostKey
    self.hostSystem = hostSystem
    self.onHelloFeatures = onHelloFeatures
    (self.inbox, self.inboxCont) = AsyncStream.makeStream(of: RelaySocketMessage.self)
  }

  func open() async throws {}
  func drained(below limit: Int) async {}

  func send(_ message: RelaySocketMessage) {
    guard !closed.withLock({ $0 }) else { return }
    switch message {
    case .text:
      inboxCont.yield(.text(#"{"type":"joined"}"#))
    case .data(let frame):
      do {
        var outgoing: [Data] = []
        var inboundP2p: P2pMessage?
        try state.withLock { st in
          if st.channel == nil {
            var hs = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
            _ = try hs.readMessage(frame)
            outgoing.append(try hs.writeMessage())
            st.channel = NoiseChannel(ciphers: try hs.split())
            return
          }
          guard var ch = st.channel, case .json(let value)? = try ch.open(frame) else { return }
          if value["type"]?.stringValue == "hello" {
            if case .array(let items)? = value["features"] {
              onHelloFeatures(Set(items.compactMap(\.stringValue)))
            }
            let welcome: JSONValue = [
              "type": "welcome",
              "protocol": 4,
              "host": ["name": "P2P Mac", "platform": "macOS", "version": "1.0.0"],
              "features": ["data-lane", "p2p", "p2p-data"],
              "terminal": true,
              "addresses": [],
            ]
            outgoing.append(contentsOf: try ch.seal(.json(welcome)))
            st.channel = ch
            st.answers = PeerAnswers(
              system: hostSystem,
              send: { [weak self] msg in self?.sendJson(msg.json) },
              accept: { [weak self] dcTransport, label in
                guard label == .data, let self else {
                  dcTransport.close()
                  return
                }
                let t = Task {
                  await self.serveDataLane(dcTransport)
                }
                self.dataTasks.withLock { $0.append(t) }
              }
            )
            return
          }
          st.channel = ch
          if let p2p = P2pMessage(json: value) {
            inboundP2p = p2p
          }
        }
        for out in outgoing { inboxCont.yield(.data(out)) }
        if let inboundP2p {
          state.withLock { $0.answers }?.signal(inboundP2p)
        }
      } catch {
        close()
      }
    }
  }

  private func sendJson(_ value: JSONValue) {
    guard !closed.withLock({ $0 }) else { return }
    let frames: [Data] = state.withLock { st in
      guard var ch = st.channel, let sealed = try? ch.seal(.json(value)) else { return [] }
      st.channel = ch
      return sealed
    }
    for frame in frames { inboxCont.yield(.data(frame)) }
  }

  private func serveDataLane(_ transport: DataChannelTransport) async {
    do {
      var hs = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
      let msg1 = try await transport.receive()
      _ = try hs.readMessage(msg1)
      try transport.send(try hs.writeMessage())
      var ch = NoiseChannel(ciphers: try hs.split())
      guard case .json(let hello)? = try ch.open(try await transport.receive()),
        hello["type"]?.stringValue == "hello",
        hello["role"]?.stringValue == "data"
      else {
        transport.close()
        return
      }
      let welcome: JSONValue = [
        "type": "welcome",
        "protocol": 4,
        "host": ["name": "P2P Mac", "platform": "macOS", "version": "1.0.0"],
        "features": ["data-lane", "p2p", "p2p-data"],
        "terminal": true,
        "addresses": [],
      ]
      for frame in try ch.seal(.json(welcome)) {
        try transport.send(frame)
      }
    } catch {
      transport.close()
    }
  }

  func receive() async throws -> RelaySocketMessage {
    for await msg in inbox { return msg }
    throw RelaySocketClosed(code: 1000)
  }

  func close() {
    let first = closed.withLock { flag -> Bool in
      guard !flag else { return false }
      flag = true
      return true
    }
    guard first else { return }
    state.withLock { st in
      st.answers?.close()
      st.answers = nil
    }
    let tasks = dataTasks.withLock { list -> [Task<Void, Never>] in
      let copy = list
      list.removeAll()
      return copy
    }
    for t in tasks { t.cancel() }
    inboxCont.finish()
  }
}

private final class ControlLog: Sendable {
  let messages = Mutex<[JSONValue]>([])
}
