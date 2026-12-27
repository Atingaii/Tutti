import CoreMedia
import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Valid 64x48 H.264 avcC configuration record and AVCC keyframe access unit for VideoToolbox tests.
private let rdAvcC = Data(base64Encoded: "AWQAC//hAAwnZAALrFaDDeBBhlABAAQo7jyw/fj4AA==")!
private let rdH264Key = Data(
  base64Encoded:
    "AAAANQYFLUdWStxcTEM/lO/FETzRQ6gBAAADAAEDAAADAAECAAHmAAsAAAMAAAMAAGQKDAORKwGAAAAAoiW4IB/V2fUD9eX4Kyu9UXCT34ybbNg3gNNC5IxSbzSj0UOlUy2t68RzxV1lvKSAglbj5n3Zjt0Hfw986gAiXSHUCNR/4I/3Vfr7me13Gzqm9VyC8/yZdy8V1uaJQg/lXhxtpl87VQR6/Ma32aQlzJLAprdH7AWu6kMGUzL02xmQAFwx3K9vp89h4BAoyrMV3+sP8tn4rvQAN2pg6e8CQsb/gA=="
)!

private final class RemoteDesktopStubChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) -> JSONValue
  private let recorded = Mutex<[(method: String, params: JSONValue)]>([])

  init(_ handler: @escaping @Sendable (String, JSONValue) -> JSONValue = { _, _ in .null }) {
    self.handler = handler
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0 }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite struct RemoteDesktopProtocolTests {
  @Test func saysNothingOfTheSpeedOnceTheScreenEnded() {
    func line(ended: Bool) -> String? {
      RemoteDesktopMetricsLine.text(ended: ended, rttMs: 12, decodeMs: 3, fps: 18)
    }
    #expect(line(ended: false) == "12 ms · 18 fps")
    #expect(line(ended: true) == nil)
    #expect(
      RemoteDesktopMetricsLine.text(
        ended: false, rttMs: nil, decodeMs: 0.2, fps: nil, connecting: "Connecting…", jpeg: true)
        == "1 ms · Connecting… · JPEG")
    #expect(RemoteDesktopMetricsLine.text(ended: false, rttMs: nil, decodeMs: nil, fps: 0) == nil)
    // Nor that the computer is locked; only what can be why it ended stays.
    #expect(!RemoteDesktopNoticeCode.screenLocked.staysAfterEnd)
    #expect(RemoteDesktopNoticeCode.permissionLost.staysAfterEnd)
  }

  @Test func doesNotReopenEndedStreamOnConnect() {
    for hasBinarySession in [false, true] {
      for hasViewerId in [false, true] {
        for hasRenderedFrame in [false, true] {
          for usingLegacyRpc in [false, true] {
            #expect(
              !RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
                started: true,
                ended: true,
                hasBinarySession: hasBinarySession,
                hasViewerId: hasViewerId,
                hasRenderedFrame: hasRenderedFrame,
                usingLegacyRpc: usingLegacyRpc
              ))
            #expect(
              !RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
                started: false,
                ended: false,
                hasBinarySession: hasBinarySession,
                hasViewerId: hasViewerId,
                hasRenderedFrame: hasRenderedFrame,
                usingLegacyRpc: usingLegacyRpc
              ))
          }
        }
      }
    }

    // Initial open when started before the host finished connecting.
    #expect(
      RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
        started: true, ended: false, hasBinarySession: false, hasViewerId: false,
        hasRenderedFrame: false, usingLegacyRpc: false))

    // Non-ended session without a binary session or rendered frame still opens on connect.
    #expect(
      RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
        started: true, ended: false, hasBinarySession: false, hasViewerId: true,
        hasRenderedFrame: false, usingLegacyRpc: false))

    // Non-ended legacy RPC stream still opens on connect.
    #expect(
      RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
        started: true, ended: false, hasBinarySession: false, hasViewerId: true,
        hasRenderedFrame: true, usingLegacyRpc: true))

    // Active binary session does not re-open on connect.
    #expect(
      !RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
        started: true, ended: false, hasBinarySession: true, hasViewerId: true,
        hasRenderedFrame: true, usingLegacyRpc: false))
  }

  @Test func keepsWhereThePointerIsDrawn() throws {
    let name = "kettu-pointer-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(RemoteDesktopPointerPreference.current(in: defaults))
    RemoteDesktopPointerPreference.store(false, in: defaults)
    #expect(!RemoteDesktopPointerPreference.current(in: defaults))
  }

  @Test func decodesStatusAndOpenResults() async throws {
    let channel = RemoteDesktopStubChannel { method, _ in
      switch method {
      case "remoteDesktop.status":
        return [
          "supported": true,
          "installed": true,
          "enabled": true,
          "permissions": ["screenRecording": true, "accessibility": false],
          "permissionsReady": false,
          "hardwareEncoder": true,
          "displays": [
            [
              "id": 1, "index": 0, "name": "Built-in Retina Display", "width": 2560, "height": 1440,
              "scaleFactor": 2.0, "primary": true,
            ]
          ],
          "activeController": [
            "viewerId": "v-other", "deviceId": "dev-2", "deviceName": "iPad Pro", "via": "direct",
          ],
          "viewerCount": 1,
          "agentOperator": ["sessionId": "s-1", "agentName": "Claude Code"],
        ]
      case "remoteDesktop.open":
        return [
          "viewerId": "v-1",
          "mode": "view",
          "displays": [
            [
              "id": 1, "index": 0, "name": "Built-in Retina Display", "width": 2560, "height": 1440,
              "scaleFactor": 2.0, "primary": true,
            ],
            [
              "id": 2, "index": 1, "name": "Studio Display", "width": 5120, "height": 2880,
              "scaleFactor": 2.0, "primary": false,
            ],
          ],
          "activeDisplayIndex": 0,
          "codec": "h264",
          "hardwareEncoder": true,
          "width": 2560,
          "height": 1440,
          "activeController": [
            "viewerId": "v-other", "deviceId": "dev-2", "deviceName": "iPad Pro", "via": "direct",
          ],
        ]
      case "remoteDesktop.takeOver":
        return [
          "mode": "control",
          "activeController": [
            "viewerId": "v-1", "deviceId": "dev-1", "deviceName": "iPhone", "via": "relay",
          ],
        ]
      case "remoteDesktop.setMode":
        return ["mode": "view", "activeController": nil]
      case "remoteDesktop.selectDisplay":
        return [
          "activeDisplayIndex": 1,
          "display": [
            "id": 2, "index": 1, "name": "Studio Display", "width": 5120, "height": 2880,
            "scaleFactor": 2.0, "primary": false,
          ],
        ]
      case "remoteDesktop.setQuality":
        return ["quality": "crisp"]
      case "remoteDesktop.pause":
        return ["paused": true]
      default:
        return ["ok": true]
      }
    }

    let client = RemoteDesktopClient(channel: channel)

    let status = try await client.status()
    #expect(status.supported && status.installed && status.enabled)
    #expect(status.permissions.screenRecording && !status.permissions.accessibility)
    #expect(!status.permissionsReady && status.needsHostSetup && !status.isReadyToConnect)
    #expect(status.displays.count == 1 && status.displays[0].logicalWidth == 1280)
    #expect(status.activeController?.deviceName == "iPad Pro" && status.activeController?.via == .direct)
    #expect(status.agentOperator == RemoteDesktopAgentOperator(sessionId: "s-1", agentName: "Claude Code"))

    let opened = try await client.open(
      mode: .control,
      takeOver: false,
      quality: .auto,
      codec: .h264,
      displayIndex: 0,
      mapPrimaryModifier: true
    )
    #expect(opened.viewerId == "v-1" && opened.mode == .view)
    #expect(opened.displays.count == 2 && opened.codec == .h264 && opened.hardwareEncoder)

    let tookOver = try await client.takeOver(viewerId: "v-1")
    #expect(tookOver.mode == .control && tookOver.activeController?.viewerId == "v-1")

    let viewMode = try await client.setMode(viewerId: "v-1", mode: .view)
    #expect(viewMode.mode == .view && viewMode.activeController == nil)

    let switched = try await client.selectDisplay(viewerId: "v-1", displayIndex: 1)
    #expect(switched.activeDisplayIndex == 1 && switched.display.name == "Studio Display")

    let quality = try await client.setQuality(viewerId: "v-1", quality: .crisp)
    #expect(quality == .crisp)

    let paused = try await client.pause(viewerId: "v-1", paused: true)
    #expect(paused)

    try await client.ack(viewerId: "v-1", seq: 42, decodeMs: 3.5)
    try await client.input(viewerId: "v-1", event: .text("你好世界"))
    try await client.close(viewerId: "v-1")

    #expect(
      channel.requests.map(\.method) == [
        "remoteDesktop.status",
        "remoteDesktop.open",
        "remoteDesktop.takeOver",
        "remoteDesktop.setMode",
        "remoteDesktop.selectDisplay",
        "remoteDesktop.setQuality",
        "remoteDesktop.pause",
        "remoteDesktop.ack",
        "remoteDesktop.input",
        "remoteDesktop.close",
      ])
    #expect(channel.requests[1].params["quality"] == "auto")
    #expect(channel.requests[1].params["mapPrimaryModifier"] == true)
    #expect(channel.requests[7].params == ["viewerId": "v-1", "seq": 42, "decodeMs": 3.5])
    #expect(channel.requests[8].params == ["viewerId": "v-1", "event": ["kind": "text", "text": "你好世界"]])
    #expect(channel.requests[9].params == ["viewerId": "v-1"])
  }

  @Test func serializesEveryInputEventKind() {
    #expect(RemoteDesktopInputEvent.mouseMove(x: 1.5, y: -0.2).json == ["kind": "mouseMove", "x": 1.0, "y": 0.0])
    #expect(
      RemoteDesktopInputEvent.mouseMoveRel(dx: 14.0, dy: -6.5).json == ["kind": "mouseMoveRel", "dx": 14.0, "dy": -6.5])
    #expect(
      RemoteDesktopInputEvent.mouseButton(
        button: .left, action: .click, x: 0.4, y: 0.6, modifiers: [.meta, .shift]
      ).json == [
        "kind": "mouseButton", "button": "left", "action": "click", "x": 0.4, "y": 0.6,
        "modifiers": ["meta", "shift"],
      ])
    #expect(
      RemoteDesktopInputEvent.mouseButton(button: .right, action: .click).json == [
        "kind": "mouseButton", "button": "right", "action": "click",
      ])
    #expect(
      RemoteDesktopInputEvent.wheel(deltaX: 0, deltaY: -40, x: 0.5, y: 0.5).json == [
        "kind": "wheel", "deltaX": 0.0, "deltaY": -40.0, "x": 0.5, "y": 0.5,
      ])
    #expect(
      RemoteDesktopInputEvent.key(code: "KeyC", action: .press, modifiers: [.meta]).json == [
        "kind": "key", "code": "KeyC", "action": "press", "modifiers": ["meta"],
      ])
    #expect(RemoteDesktopInputEvent.text("今天开会").json == ["kind": "text", "text": "今天开会"])
  }

  @Test func decodesBinaryBytesAndBase64FramePayloadsSeamlessly() throws {
    let bytesEvent = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.frame",
      "viewerId": "v-1",
      "kind": "config",
      "displayIndex": 0,
      "seq": 1,
      "timestampUs": 123_456,
      "width": 64,
      "height": 48,
      "cursorIncluded": false,
      "hardwareEncoded": true,
      "data": .bytes(rdAvcC),
    ])
    guard case .frame(let binFrame) = bytesEvent else {
      Issue.record("expected frame")
      return
    }
    #expect(binFrame.kind == .config && binFrame.data == rdAvcC && binFrame.seq == 1)
    #expect(!binFrame.cursorIncluded && binFrame.hardwareEncoded && binFrame.timestampUs == 123_456)

    let base64Event = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.frame",
      "viewerId": "v-1",
      "kind": "key",
      "displayIndex": 0,
      "seq": 2,
      "timestampUs": 140_000,
      "width": 64,
      "height": 48,
      "cursorIncluded": true,
      "hardwareEncoded": true,
      "data": .string(rdH264Key.base64EncodedString()),
    ])
    guard case .frame(let b64Frame) = base64Event else {
      Issue.record("expected frame")
      return
    }
    #expect(b64Frame.kind == .key && b64Frame.data == rdH264Key && b64Frame.seq == 2)

    // Invalid base64 or missing required fields throw Malformed.
    #expect(throws: RemoteDesktopEvent.Malformed.self) {
      try RemoteDesktopEvent(json: [
        "type": "remoteDesktop.frame", "viewerId": "v-1", "kind": "delta", "seq": 3, "data": "not-base64!!!",
      ])
    }
  }

  @Test func decodesCursorDisplaysModeNoticeClosedAndStatusEvents() throws {
    let cursor = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.cursor", "viewerId": "v-1", "x": 0.25, "y": 0.75, "visible": true, "shape": "ibeam",
    ])
    #expect(
      cursor
        == .cursor(viewerId: "v-1", cursor: RemoteDesktopCursorState(x: 0.25, y: 0.75, visible: true, shape: .ibeam)))

    let displays = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.displays",
      "viewerId": "v-1",
      "activeDisplayIndex": 1,
      "displays": [
        ["id": 1, "index": 0, "name": "Main", "width": 1920, "height": 1080, "scaleFactor": 1.0, "primary": true],
        ["id": 2, "index": 1, "name": "Side", "width": 2560, "height": 1440, "scaleFactor": 2.0, "primary": false],
      ],
    ])
    guard case .displays(let vid, let list, let activeIdx) = displays else {
      Issue.record("expected displays")
      return
    }
    #expect(vid == "v-1" && list.count == 2 && activeIdx == 1)

    let mode = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.modeChanged",
      "viewerId": "v-1",
      "mode": "view",
      "activeController": ["viewerId": "v-2", "deviceId": "d-2", "deviceName": "MacBook", "via": "direct"],
    ])
    guard case .modeChanged("v-1", .view, let controller?) = mode else {
      Issue.record("expected modeChanged")
      return
    }
    #expect(controller.deviceName == "MacBook")

    let notice = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.notice",
      "viewerId": "v-1",
      "code": "uipi_blocked",
      "message": "Elevated window active",
    ])
    #expect(
      notice == .notice(viewerId: "v-1", code: .uipiBlocked, rawCode: "uipi_blocked", message: "Elevated window active")
    )

    // A cleared notice takes away only the one it belongs to, and says nothing itself.
    typealias Code = RemoteDesktopNoticeCode
    #expect(Code.uipiBlocked.effect(on: nil, message: "") == .show)
    #expect(Code.uipiCleared.effect(on: .uipiBlocked, message: "") == .clear)
    #expect(Code.uipiCleared.effect(on: .permissionLost, message: "") == .keep)
    #expect(Code.uipiCleared.effect(on: nil, message: "") == .keep)
    #expect(Code.screenSaverCleared.effect(on: .screenSaverProtected, message: "") == .clear)
    #expect(Code.screenSaverCleared.effect(on: .uipiBlocked, message: "") == .keep)
    #expect(Code(rawValue: "screen_saver_active") == .screenSaverActive)
    #expect(Code.unknown.effect(on: .uipiBlocked, message: "") == .keep)
    #expect(Code.unknown.effect(on: nil, message: " ") == .keep)
    // One this version does not know stays for a while, and never in place of one it knows.
    #expect(Code.unknown.effect(on: nil, message: "Something new") == .showBriefly)
    #expect(Code.unknown.effect(on: .unknown, message: "More") == .showBriefly)
    #expect(Code.unknown.effect(on: .uipiBlocked, message: "Something new") == .keep)
    #expect(Code.unknown.effect(on: .displayWaiting, message: "Something new") == .keep)
    #expect(Code.screenLocked.effect(on: .unknown, message: "") == .show)

    #expect(Code(rawValue: "display_waiting") == .displayWaiting)
    #expect(Code(rawValue: "display_ready") == .displayReady)
    #expect(Code.displayWaiting.effect(on: nil, message: "Capture is set up again.") == .show)
    #expect(Code.displayReady.effect(on: .displayWaiting, message: "") == .clear)
    #expect(Code.displayReady.effect(on: .screenLocked, message: "") == .keep)
    #expect(Code.displayReady.effect(on: .unknown, message: "") == .keep)
    #expect(Code.displayWaiting.endsWithPicture)
    for code in [Code.screenLocked, .screenSaverProtected, .uipiBlocked, .permissionLost, .encoderFallback, .unknown] {
      #expect(!code.endsWithPicture)
    }

    let closed = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.closed",
      "viewerId": "v-1",
      "reason": "kicked_by_owner",
    ])
    #expect(closed == .closed(viewerId: "v-1", reason: .kickedByOwner, rawReason: "kicked_by_owner"))

    let status = try RemoteDesktopEvent(json: [
      "type": "remoteDesktop.status",
      "status": [
        "supported": true, "installed": true, "enabled": true,
        "permissions": ["screenRecording": true, "accessibility": true],
        "permissionsReady": true, "hardwareEncoder": true, "displays": [], "viewerCount": 0,
      ],
    ])
    guard case .status(let hostStatus) = status else {
      Issue.record("expected status")
      return
    }
    #expect(hostStatus.isReadyToConnect && !hostStatus.needsHostSetup)
    #expect(RemoteDesktopEvent.isRemoteDesktopEvent("remoteDesktop.frame"))
    #expect(!RemoteDesktopEvent.isRemoteDesktopEvent("device.frame"))
  }
}

@Suite struct RemoteDesktopVideoAndFlowTests {
  @Test func validatesAvcCAndAvccSampleBuffersWithFrameGateAndAcks() throws {
    var gate = RemoteDesktopFrameGate()
    var acks = RemoteDesktopAcks()

    // Deltas before config/keyframe are skipped while config configures and keyframe unlocks decoding.
    #expect(gate.admit(.delta) == .skip)
    #expect(gate.admit(.jpeg) == .jpeg)
    #expect(gate.admit(.config) == .configure)
    #expect(gate.admit(.delta) == .skip)
    #expect(gate.admit(.key) == .decode)
    #expect(gate.admit(.delta) == .decode)

    let format = try MobileDeviceVideoFormat(record: rdAvcC, codec: .h264)
    let cmFormat = try format.formatDescription()
    #expect(CMFormatDescriptionGetMediaSubType(cmFormat) == kCMVideoCodecType_H264)
    let sample = try format.sampleBuffer(rdH264Key, format: cmFormat)
    #expect(CMSampleBufferGetNumSamples(sample) == 1)

    // Corrupt AVCC length prefix fails cleanly and gate loss re-arms keyframe waiting.
    #expect(throws: MobileDeviceVideoFormat.Failure.malformedAccessUnit) {
      try format.sampleBuffer(rdH264Key.dropLast(), format: cmFormat)
    }
    gate.lost()
    #expect(gate.admit(.delta) == .skip)
    #expect(gate.admit(.key) == .decode)

    // Coalesced ACKs retain only the newest sequence and decodeMs.
    #expect(acks.done(seq: 1, decodeMs: 4.0) == true)
    #expect(acks.done(seq: 2, decodeMs: 5.5) == false)
    #expect(acks.take() == RemoteDesktopAcks.Pending(seq: 2, decodeMs: 5.5))
    #expect(acks.take() == nil)
  }

  @Test func coalescesMovesAndWheelsWhilePreservingClicksAndKeys() {
    var queue = RemoteDesktopInputQueue()
    queue.add(.mouseMoveRel(dx: 5, dy: -2))
    queue.add(.mouseMoveRel(dx: 3, dy: 4))
    queue.add(.mouseButton(button: .left, action: .click))
    queue.add(.mouseMove(x: 0.2, y: 0.2))
    queue.add(.mouseMove(x: 0.6, y: 0.8))
    queue.add(.wheel(deltaX: 0, deltaY: -10))
    queue.add(.wheel(deltaX: 2, deltaY: -15))
    queue.add(.key(code: "Enter", action: .press))

    var drained: [RemoteDesktopInputEvent] = []
    while let next = queue.next() { drained.append(next) }

    #expect(
      drained == [
        .mouseMoveRel(dx: 8, dy: 2),
        .mouseButton(button: .left, action: .click),
        .mouseMove(x: 0.6, y: 0.8),
        .wheel(deltaX: 2, deltaY: -25),
        .key(code: "Enter", action: .press),
      ])
    #expect(queue.isEmpty)
  }
}

@Suite struct RemoteDesktopStickyModifiersTests {
  @Test func singleTapArmsAndAutoReleasesWhileDoubleTapLocks() {
    var sticky = RemoteDesktopStickyModifiers()

    // Single tap arms Meta and auto-releases on consume.
    sticky.tap(.meta, at: 10.0)
    #expect(sticky.state(for: .meta) == .armed)
    #expect(sticky.activeModifiers == [.meta])
    let consumed1 = sticky.consumeForInput()
    #expect(consumed1 == [.meta])
    #expect(sticky.state(for: .meta) == .off)
    #expect(!sticky.hasActiveModifiers)

    // Double tap within 0.35s locks Shift across multiple inputs until tapped again.
    sticky.tap(.shift, at: 20.0)
    sticky.tap(.shift, at: 20.2)
    #expect(sticky.state(for: .shift) == .locked)
    sticky.tap(.ctrl, at: 21.0)
    #expect(sticky.activeModifiers == [.ctrl, .shift])

    // Consuming releases armed Ctrl while keeping locked Shift.
    #expect(sticky.consumeForInput() == [.ctrl, .shift])
    #expect(sticky.state(for: .ctrl) == .off)
    #expect(sticky.state(for: .shift) == .locked)
    #expect(sticky.consumeForInput() == [.shift])

    // Tapping a locked modifier turns it off.
    sticky.tap(.shift, at: 22.0)
    #expect(sticky.state(for: .shift) == .off)

    // Slow second tap (> doubleTapWindow) disarms instead of locking.
    sticky.tap(.alt, at: 30.0)
    #expect(sticky.state(for: .alt) == .armed)
    sticky.tap(.alt, at: 31.0)
    #expect(sticky.state(for: .alt) == .off)
  }
}

@Suite struct RemoteDesktopTrackpadAndViewportTests {
  @Test func trackpadAccelerationRampsSmoothlyAndPreservesDirection() {
    let slow = RemoteDesktopTrackpadMath.acceleratedDelta(dx: 1.0, dy: 0.0, dt: 0.05)  // 20 pt/s -> low gain
    let medium = RemoteDesktopTrackpadMath.acceleratedDelta(dx: 8.0, dy: 0.0, dt: 0.016)  // 500 pt/s -> mid gain
    let fast = RemoteDesktopTrackpadMath.acceleratedDelta(dx: 20.0, dy: 0.0, dt: 0.016)  // 1250 pt/s -> max gain

    let slowGain = slow.dx / 1.0
    let mediumGain = medium.dx / 8.0
    let fastGain = fast.dx / 20.0

    #expect(abs(slowGain - 0.9) < 0.001)
    #expect(mediumGain > slowGain && mediumGain < fastGain)
    #expect(abs(fastGain - 3.0) < 0.001)

    // Direction ratio preserved for diagonal movement.
    let diag = RemoteDesktopTrackpadMath.acceleratedDelta(dx: 6.0, dy: -8.0, dt: 0.016)
    #expect(abs((diag.dx / diag.dy) - (6.0 / -8.0)) < 0.0001)

    // Cursor projection clamps safely within [0, 1].
    let clamped = RemoteDesktopTrackpadMath.advanceCursor(
      x: 0.98, y: 0.02, dx: 500, dy: -500, logicalWidth: 1920, logicalHeight: 1080
    )
    #expect(clamped.x == 1.0 && clamped.y == 0.0)
  }

  @Test func directTouchMapsNormalizedCoordinatesAndPinchZoomClampsAndFollowsCursor() {
    let video = RemoteDesktopViewport.Size(width: 1920, height: 1080)
    let container = RemoteDesktopViewport.Size(width: 400, height: 800)  // portrait phone

    var viewport = RemoteDesktopViewport()
    let fit = viewport.videoRect(videoSize: video, containerSize: container)
    #expect(abs(fit.width - 400) < 0.01)
    #expect(abs(fit.height - 225) < 0.01)
    #expect(abs(fit.y - 287.5) < 0.01)

    // Direct touch at center maps to (0.5, 0.5); touch on letterbox returns nil when unclamped, clamped when enabled.
    let centerNorm = viewport.normalizedPoint(
      for: .init(x: 200, y: 400), videoSize: video, containerSize: container, clampToBounds: false
    )
    #expect(centerNorm != nil && abs(centerNorm!.x - 0.5) < 0.001 && abs(centerNorm!.y - 0.5) < 0.001)

    let letterboxUnclamped = viewport.normalizedPoint(
      for: .init(x: 200, y: 10), videoSize: video, containerSize: container, clampToBounds: false
    )
    #expect(letterboxUnclamped == nil)

    let letterboxClamped = viewport.normalizedPoint(
      for: .init(x: 200, y: 10), videoSize: video, containerSize: container, clampToBounds: true
    )
    #expect(letterboxClamped == .init(x: 0.5, y: 0.0))

    // Pinch zoom clamps strictly to [1.0, 4.0] and keeps anchor pixel fixed.
    let anchor = RemoteDesktopViewport.Point(x: 300, y: 400)
    let beforeAnchorNorm = viewport.normalizedPoint(for: anchor, videoSize: video, containerSize: container)!
    viewport.zoom(to: 2.5, anchor: anchor, videoSize: video, containerSize: container)
    #expect(abs(viewport.scale - 2.5) < 0.001)
    let afterAnchorNorm = viewport.normalizedPoint(for: anchor, videoSize: video, containerSize: container)!
    #expect(abs(beforeAnchorNorm.x - afterAnchorNorm.x) < 0.01)

    viewport.zoom(to: 9.0, anchor: anchor, videoSize: video, containerSize: container)
    #expect(viewport.scale == RemoteDesktopViewport.maxScale)
    viewport.zoom(to: 0.2, anchor: anchor, videoSize: video, containerSize: container)
    #expect(viewport.scale == RemoteDesktopViewport.minScale && viewport.panX == 0 && viewport.panY == 0)

    // Automatic edge-follow pans zoomed viewport to keep trackpad cursor inside visible margin.
    viewport.zoom(to: 3.0, anchor: .init(x: 200, y: 400), videoSize: video, containerSize: container)
    let panBefore = viewport.panX
    // Move cursor near right edge (x = 0.98) while viewport is centered.
    viewport.autoPanToKeepCursorVisible(
      cursorX: 0.98, cursorY: 0.5, videoSize: video, containerSize: container, edgeMarginFraction: 0.14
    )
    #expect(viewport.panX < panBefore)
    let cursorScreenAfter = viewport.viewPoint(forNormalized: 0.98, y: 0.5, videoSize: video, containerSize: container)
    #expect(cursorScreenAfter.x <= container.width)
  }

  @Test func cursorOverlayScalesWithDesktopDisplaySizeWithinBounds() {
    // A whole 1920 pt desktop on a 402 pt phone: clearly smaller than the old fixed size.
    let whole = RemoteDesktopCursorMetrics.scale(videoRectWidth: 402, desktopLogicalWidth: 1920)
    #expect(whole > 0.6 && whole < 0.65)
    // Zooming in 2.5x makes the pointer visibly bigger, not pinned at the floor.
    let zoomed = RemoteDesktopCursorMetrics.scale(videoRectWidth: 1005, desktopLogicalWidth: 1920)
    #expect(zoomed > whole + 0.1 && zoomed < 1)
    // At real size on screen the pointer is drawn at real size.
    #expect(RemoteDesktopCursorMetrics.scale(videoRectWidth: 1440, desktopLogicalWidth: 1440) == 1)
    // Zoomed far past real size: clamp to the ceiling.
    #expect(RemoteDesktopCursorMetrics.scale(videoRectWidth: 4000, desktopLogicalWidth: 1000) == 1.25)
    // A desktop drawn very small stops at the floor.
    #expect(RemoteDesktopCursorMetrics.scale(videoRectWidth: 100, desktopLogicalWidth: 3840) == 0.6)
    // Invalid inputs fall back to real size.
    #expect(RemoteDesktopCursorMetrics.scale(videoRectWidth: 0, desktopLogicalWidth: 1440) == 1)
    #expect(RemoteDesktopCursorMetrics.scale(videoRectWidth: 400, desktopLogicalWidth: .nan) == 1)
    #expect(RemoteDesktopCursorMetrics.clamp(.infinity) == 1)

    // Strokes never get thinner than 1 pt, and follow the scale once it is large enough.
    #expect(RemoteDesktopCursorMetrics.lineWidth(base: 1.6, scale: 0.6) == 1.0)
    #expect(abs(RemoteDesktopCursorMetrics.lineWidth(base: 1.6, scale: 1.25) - 2.0) < 1e-9)
  }

  @Test func cursorOverlayFramePutsHotspotOnTheProjectedPointForEveryShapeAndScale() {
    let shapes: [RemoteDesktopCursorState.Shape] = [
      .arrow, .ibeam, .pointingHand, .crosshair, .resizeHorizontal, .resizeVertical,
    ]
    let point = RemoteDesktopViewport.Point(x: 187.5, y: 311.25)
    for shape in shapes {
      for scale in [0.2, 0.6, 0.9, 1.0, 1.25, 3.0] {
        let frame = RemoteDesktopCursorMetrics.frame(hotspotAt: point, shape: shape, scale: scale)
        let applied = RemoteDesktopCursorMetrics.clamp(scale)
        let hotspot = RemoteDesktopCursorMetrics.artHotspot(for: shape)
        // The hotspot, scaled inside the frame, lands exactly on the projected point.
        #expect(abs(frame.x + hotspot.x * applied - point.x) < 1e-9)
        #expect(abs(frame.y + hotspot.y * applied - point.y) < 1e-9)
        #expect(abs(frame.width - 32 * applied) < 1e-9 && frame.width == frame.height)
      }
    }
    // Scale 1 keeps the previous layout: 32 pt box with the arrow tip at (6, 5).
    let legacy = RemoteDesktopCursorMetrics.frame(hotspotAt: point, shape: .arrow, scale: 1)
    #expect(legacy == RemoteDesktopViewport.Rect(x: 181.5, y: 306.25, width: 32, height: 32))
  }

  /// The computer's own close ends the screen, which clears the buffer the event came out of. While
  /// events were handled from inside `push` and `resolve`, that crashed the app.
  @Test func endsTheScreenFromAnEventOfItsOwnBuffer() {
    final class Screen {
      var buffer = RemoteDesktopOpenEventBuffer()
      var ended = 0
      func handle(_ event: RemoteDesktopEvent) {
        guard case .closed = event else { return }
        ended += 1
        buffer.clear()
      }
    }
    let closed = RemoteDesktopEvent.closed(viewerId: "v-1", reason: .disabled, rawReason: "disabled")

    let open = Screen()
    #expect(open.buffer.resolve(viewerId: "v-1").isEmpty)
    for _ in 0..<2 {
      if let event = open.buffer.push(closed) { open.handle(event) }
    }
    #expect(open.ended == 1)

    let opening = Screen()
    #expect(opening.buffer.push(closed) == nil)
    for event in opening.buffer.resolve(viewerId: "v-1") { opening.handle(event) }
    #expect(opening.ended == 1)
  }

  @Test func requestKeyframeSendsViewerIdAndOpenEventBufferReplaysMatchingPreOpenEvents() async throws {
    let channel = RemoteDesktopStubChannel { _, _ in ["ok": true] }
    let client = RemoteDesktopClient(channel: channel)
    try await client.requestKeyframe(viewerId: "v-42")
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "remoteDesktop.requestKeyframe")
    #expect(channel.requests[0].params == ["viewerId": "v-42"])

    var buffer = RemoteDesktopOpenEventBuffer(maxBuffered: 4)
    var delivered: [RemoteDesktopEvent] = []

    // Host-wide status passes through immediately while open is in flight.
    let statusEvent = RemoteDesktopEvent.status(
      RemoteDesktopHostStatus(
        supported: true, installed: true, enabled: true,
        permissions: .init(screenRecording: true, accessibility: true),
        permissionsReady: true, hardwareEncoder: true
      )
    )
    if let event = buffer.push(statusEvent) { delivered.append(event) }
    #expect(delivered.count == 1)
    #expect(buffer.pendingCount == 0)

    // Viewer-scoped frames arriving before open resolves are buffered in order.
    let cfg = RemoteDesktopEvent.frame(
      RemoteDesktopFrame(
        viewerId: "v-1", kind: .config, displayIndex: 0, seq: 1, timestampUs: 100, width: 64, height: 48, data: rdAvcC)
    )
    let otherViewer = RemoteDesktopEvent.frame(
      RemoteDesktopFrame(
        viewerId: "v-other", kind: .key, displayIndex: 0, seq: 1, timestampUs: 150, width: 64, height: 48,
        data: rdH264Key)
    )
    let key = RemoteDesktopEvent.frame(
      RemoteDesktopFrame(
        viewerId: "v-1", kind: .key, displayIndex: 0, seq: 2, timestampUs: 200, width: 64, height: 48, data: rdH264Key)
    )
    if let event = buffer.push(cfg) { delivered.append(event) }
    if let event = buffer.push(otherViewer) { delivered.append(event) }
    if let event = buffer.push(key) { delivered.append(event) }
    #expect(delivered.count == 1)
    #expect(buffer.pendingCount == 3)

    // Resolving replays only matching viewerId events synchronously.
    let replayed = buffer.resolve(viewerId: "v-1")
    delivered += replayed
    #expect(replayed.count == 2)
    #expect(buffer.pendingCount == 0)
    #expect(delivered == [statusEvent, cfg, key])

    // Subsequent events for active viewer forward immediately; other viewers are ignored.
    let delta = RemoteDesktopEvent.frame(
      RemoteDesktopFrame(
        viewerId: "v-1", kind: .delta, displayIndex: 0, seq: 3, timestampUs: 300, width: 64, height: 48,
        data: Data([1, 2]))
    )
    if let event = buffer.push(delta) { delivered.append(event) }
    if let event = buffer.push(otherViewer) { delivered.append(event) }
    #expect(delivered == [statusEvent, cfg, key, delta])

    // Clear stops forwarding until reset re-arms the buffer for a reconnect.
    buffer.clear()
    if let event = buffer.push(delta) { delivered.append(event) }
    #expect(delivered.count == 4)

    buffer.reset()
    if let event = buffer.push(cfg) { delivered.append(event) }
    #expect(buffer.pendingCount == 1)
    let replayedAfterReset = buffer.resolve(viewerId: "v-1")
    delivered += replayedAfterReset
    #expect(replayedAfterReset.count == 1)
    #expect(delivered.count == 5)
  }

  @Test func trackpadCursorSyncAdoptsInitialHostCursorAndScalesWithZoomWithoutDrift() {
    var sync = RemoteDesktopTrackpadCursorSync()

    // Before local input, the host's real cursor position is adopted immediately.
    let initialOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.2, y: 0.8, visible: true, shape: .ibeam),
      at: 1.0,
      rttMs: 25,
      canControl: true
    )
    #expect(initialOutcome == .applied)
    #expect(sync.cursor == RemoteDesktopCursorState(x: 0.2, y: 0.8, visible: true, shape: .ibeam))

    // Trackpad deltas advance normalized coordinates directly and scale inversely with viewport zoom.
    var unzoomed = RemoteDesktopTrackpadCursorSync(
      cursor: RemoteDesktopCursorState(x: 0.5, y: 0.5, visible: true, shape: .arrow)
    )
    var zoomed = RemoteDesktopTrackpadCursorSync(
      cursor: RemoteDesktopCursorState(x: 0.5, y: 0.5, visible: true, shape: .arrow)
    )
    let target1x = unzoomed.applyTrackpadDelta(
      dx: 10, dy: -6, dt: 0.016, logicalWidth: 1600, logicalHeight: 900, zoomScale: 1.0, at: 2.0
    )!
    let target2x = zoomed.applyTrackpadDelta(
      dx: 10, dy: -6, dt: 0.016, logicalWidth: 1600, logicalHeight: 900, zoomScale: 2.0, at: 2.0
    )!
    #expect(abs((target1x.x - 0.5) - 2.0 * (target2x.x - 0.5)) < 1e-9)
    #expect(abs((target1x.y - 0.5) - 2.0 * (target2x.y - 0.5)) < 1e-9)

    // Repeated tiny sub-pixel deltas accumulate accurately with zero rounding loss and clamp cleanly at bounds.
    var fine = RemoteDesktopTrackpadCursorSync(
      cursor: RemoteDesktopCursorState(x: 0.1, y: 0.1, visible: true, shape: .arrow)
    )
    for i in 0..<200 {
      _ = fine.applyTrackpadDelta(
        dx: 0.4, dy: 0.2, dt: 0.016, logicalWidth: 1920, logicalHeight: 1080, zoomScale: 1.0,
        at: 3.0 + Double(i) * 0.016
      )
    }
    let expectedDx = (0.4 * 0.9 * 200.0) / 1920.0
    let expectedDy = (0.2 * 0.9 * 200.0) / 1080.0
    #expect(abs(fine.cursor.x - (0.1 + expectedDx)) < 1e-6)
    #expect(abs(fine.cursor.y - (0.1 + expectedDy)) < 1e-6)

    // Pushing past the edge clamps at 1.0 and reversing immediately moves back inside bounds.
    let pushed = fine.applyTrackpadDelta(
      dx: 5000, dy: 0, dt: 0.016, logicalWidth: 1920, logicalHeight: 1080, zoomScale: 1.0, at: 10.0
    )!
    #expect(pushed.x == 1.0)
    let reversed = fine.applyTrackpadDelta(
      dx: -20, dy: 0, dt: 0.016, logicalWidth: 1920, logicalHeight: 1080, zoomScale: 1.0, at: 10.016
    )!
    #expect(reversed.x < 1.0)
  }

  @Test func trackpadCursorSyncSuppressesStaleHighRttEchoesAndReconcilesClampsOrExternalMoves() {
    var sync = RemoteDesktopTrackpadCursorSync(
      cursor: RemoteDesktopCursorState(x: 0.2, y: 0.5, visible: true, shape: .arrow)
    )

    // Dynamic RTT-aware hold-off expands above the 180ms minimum on high-RTT paths and caps at 1.2s.
    #expect(RemoteDesktopTrackpadCursorSync.holdOffDuration(rttMs: nil) == 0.18)
    #expect(RemoteDesktopTrackpadCursorSync.holdOffDuration(rttMs: 20) == 0.18)
    #expect(abs(RemoteDesktopTrackpadCursorSync.holdOffDuration(rttMs: 300) - 0.53) < 0.001)
    #expect(RemoteDesktopTrackpadCursorSync.holdOffDuration(rttMs: 2000) == 1.2)

    // During an active drag, delayed host echoes update shape/visibility without pulling coordinates backwards.
    sync.beginInteraction()
    let moved = sync.applyTrackpadDelta(
      dx: 120, dy: 0, dt: 0.016, logicalWidth: 1000, logicalHeight: 1000, zoomScale: 1.0, at: 10.0
    )!
    #expect(moved.x > 0.5)
    let midDragOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.25, y: 0.5, visible: true, shape: .pointingHand),
      at: 10.05,
      rttMs: 300,
      canControl: true
    )
    #expect(midDragOutcome == .suppressed)
    #expect(sync.cursor.x == moved.x)
    #expect(sync.cursor.shape == .pointingHand)

    // After finger-up on a 300ms RTT link, stale mid-drag echo at +200ms (< 530ms hold-off) is deferred, not snapped.
    sync.endInteraction(at: 10.1)
    let staleOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.35, y: 0.5, visible: true, shape: .arrow),
      at: 10.3,
      rttMs: 300,
      canControl: true
    )
    guard case .deferredReconciliation(let delay) = staleOutcome else {
      Issue.record("expected deferredReconciliation for stale in-flight echo")
      return
    }
    #expect(delay > 0.3 && delay < 0.35)
    #expect(sync.cursor.x == moved.x)

    // When the confirming echo arrives within convergence tolerance (e.g. macOS (W-1)/W quantization),
    // settling finishes cleanly without jittering local coordinates.
    let confirmOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: moved.x - 0.002, y: 0.5, visible: true, shape: .ibeam),
      at: 10.42,
      rttMs: 300,
      canControl: true
    )
    #expect(confirmOutcome == .suppressed)
    #expect(sync.cursor.x == moved.x)
    #expect(sync.cursor.shape == .ibeam)
    #expect(sync.pendingRemoteReconciliation == nil)

    // A shape-only change at the same converged spot (e.g. Windows cursor hotspot offset) does not shift cursor.
    let shapeOnlyOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: moved.x - 0.005, y: 0.5, visible: true, shape: .crosshair),
      at: 11.5,
      rttMs: 300,
      canControl: true
    )
    #expect(shapeOnlyOutcome == .suppressed)
    #expect(sync.cursor.x == moved.x && sync.cursor.shape == .crosshair)

    // Genuine external physical-mouse movement after settling is adopted immediately.
    let externalOutcome = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.12, y: 0.88, visible: true, shape: .arrow),
      at: 12.0,
      rttMs: 300,
      canControl: true
    )
    #expect(externalOutcome == .applied)
    #expect(abs(sync.cursor.x - 0.12) < 1e-9 && abs(sync.cursor.y - 0.88) < 1e-9)

    // If the host truly clamps/blocks a move and sends no confirming echo, deferred reconciliation
    // aligns local cursor to the host position once hold-off expires.
    _ = sync.applyDirectPosition(x: 0.95, y: 0.95, at: 15.0)
    let clampedEcho = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.4, y: 0.4, visible: true, shape: .arrow),
      at: 15.05,
      rttMs: 40,
      canControl: true
    )
    guard case .deferredReconciliation = clampedEcho else {
      Issue.record("expected deferredReconciliation for divergent host echo")
      return
    }
    let reconciledEarly = sync.reconcilePendingIfReady(at: 15.10, rttMs: 40)
    #expect(!reconciledEarly)
    #expect(sync.remainingHoldOff(at: 15.10, rttMs: 40) != nil)
    let reconciledAfterHoldOff = sync.reconcilePendingIfReady(at: 15.20, rttMs: 40)
    #expect(reconciledAfterHoldOff)
    #expect(abs(sync.cursor.x - 0.4) < 1e-9 && abs(sync.cursor.y - 0.4) < 1e-9)
  }

  @Test func trackpadCursorSyncResetsOnDisplaySwitchAndReadOnlyDemotion() {
    var sync = RemoteDesktopTrackpadCursorSync()
    _ = sync.applyDirectPosition(x: 0.85, y: 0.15, at: 5.0)
    #expect(sync.hasLocalControl)

    // Switching display resets local cursor and allows immediate adoption of the new display's cursor.
    sync.resetForDisplayChange()
    #expect(!sync.hasLocalControl && sync.cursor.x == 0.5 && sync.cursor.y == 0.5)
    let postSwitch = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.3, y: 0.7, visible: true, shape: .arrow),
      at: 5.02,
      rttMs: 20,
      canControl: true
    )
    #expect(postSwitch == .applied)
    #expect(sync.cursor.x == 0.3 && sync.cursor.y == 0.7)

    // Read-only demotion releases local suppression while preserving current position until host updates.
    _ = sync.applyDirectPosition(x: 0.9, y: 0.9, at: 6.0)
    sync.releaseLocalControl()
    #expect(!sync.hasLocalControl && sync.cursor.x == 0.9 && sync.cursor.y == 0.9)
    let readOnlyUpdate = sync.receiveHostCursor(
      RemoteDesktopCursorState(x: 0.1, y: 0.2, visible: true, shape: .arrow),
      at: 6.01,
      rttMs: 20,
      canControl: false
    )
    #expect(readOnlyUpdate == .applied)
    #expect(sync.cursor.x == 0.1 && sync.cursor.y == 0.2)
  }
}
