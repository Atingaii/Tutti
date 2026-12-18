import CoreMedia
import Foundation
import Synchronization
import Testing

@testable import KettuKit

// The device host's events and requests as the channel carries them, and its streams' records and
// access units as VideoToolbox's encoders write them: 64x48 frames, the key one led by an SEI.

private let avcC = Data(base64Encoded: "AWQAC//hAAwnZAALrFaDDeBBhlABAAQo7jyw/fj4AA==")!
private let h264Key = Data(
  base64Encoded:
    "AAAANQYFLUdWStxcTEM/lO/FETzRQ6gBAAADAAEDAAADAAECAAHmAAsAAAMAAAMAAGQKDAORKwGAAAAAoiW4IB/V2fUD9eX4Kyu9UXCT34ybbNg3gNNC5IxSbzSj0UOlUy2t68RzxV1lvKSAglbj5n3Zjt0Hfw986gAiXSHUCNR/4I/3Vfr7me13Gzqm9VyC8/yZdy8V1uaJQg/lXhxtpl87VQR6/Ma32aQlzJLAprdH7AWu6kMGUzL02xmQAFwx3K9vp89h4BAoyrMV3+sP8tn4rvQAN2pg6e8CQsb/gA=="
)!
private let hvcC = Data(
  base64Encoded:
    "AQFgAAAAsAAAAAAAHvAA/P34+AAACwOgAAEAGEABDAH//wFgAAADALAAAAMAAAMAHhcCQKEAAQAkQgEBAWAAAAMAsAAAAwAAAwAeoBQgQcGMTiBe5FkUv/Ln8T+iogABAAdEAcBy8FMk"
)!
private let hevcDelta = Data(
  base64Encoded:
    "AAAARgIB0AGsQiNP6+8Soo4lAab7KziQR+owejXuMSRvM/bucdRS5WMspbWbj0EMWQZrdqobAmkmQ13akCYj5spbTiEKSwAApoA="
)!

private let simulator: JSONValue = [
  "id": "ios-sim:1A2B", "platform": "ios", "kind": "simulator", "name": "iPhone 17 Pro", "osVersion": "26.5",
  "model": nil, "state": "booted", "connection": nil, "sessionId": "s1",
  "operator": ["sessionId": "s1", "agentName": "Claude Code", "user": false],
  "problems": ["apple-silicon-required", "a-problem-from-later"], "input": true,
]

@Suite struct MobileDeviceEvents {
  @Test func readsTheListAndLeavesOutADeviceItCannotRead() throws {
    let phone: JSONValue = [
      "id": "android:R5C", "platform": "android", "kind": "physical", "name": "Pixel 9", "osVersion": "15",
      "model": "Pixel 9", "state": "connected", "connection": "usb", "sessionId": nil, "operator": nil,
      "problems": [], "input": true,
    ]
    let later: JSONValue = ["id": "web:1", "platform": "web", "kind": "browser", "name": "Later", "state": "booted"]
    let event = try MobileDeviceEvent(json: ["type": "devices.changed", "devices": [simulator, later, phone]])
    guard case .changed(let devices) = event else { Issue.record("not a list"); return }
    #expect(devices.map(\.id) == ["ios-sim:1A2B", "android:R5C"])
    #expect(devices[0].operatedBy == MobileDeviceOperator(sessionId: "s1", agentName: "Claude Code", user: false))
    #expect(devices[0].problems == [.appleSiliconRequired])
    #expect(!devices[0].takesTwoFingers && devices[1].takesTwoFingers)
    #expect(devices[1].connection == .usb && devices[1].operatedBy == nil)
  }

  @Test func readsAFramesBase64Data() throws {
    for kind in ["description", "key", "delta", "seed"] {
      let event = try MobileDeviceEvent(json: [
        "type": "device.frame", "deviceId": "ios-sim:1A2B", "seq": 7, "kind": .string(kind),
        "data": .string(avcC.base64EncodedString()),
      ])
      #expect(
        event
          == .frame(
            MobileDeviceFrame(deviceId: "ios-sim:1A2B", seq: 7, kind: .init(rawValue: kind)!, data: avcC)))
    }
  }

  @Test func refusesAFrameItCannotRead() {
    let frame: JSONObject = [
      "type": "device.frame", "deviceId": "ios-sim:1A2B", "seq": 7, "kind": "key", "data": "AAAA",
    ]
    var notBase64 = frame
    notBase64["data"] = "not base64!"
    var unknownKind = frame
    unknownKind["kind"] = "audio"
    var noSeq = frame
    noSeq["seq"] = nil
    for json in [notBase64, unknownKind, noSeq] {
      #expect(throws: MobileDeviceEvent.Malformed.self) { try MobileDeviceEvent(json: .object(json)) }
    }
  }

  @Test func readsTheScreenTheStreamAndAnOpening() throws {
    let screen = try MobileDeviceEvent(json: [
      "type": "device.screen", "deviceId": "ios-sim:1A2B",
      "screen": ["width": 1206, "height": 2622, "orientation": "portrait", "codec": "avc1.640033"],
    ])
    #expect(
      screen
        == .screen(
          deviceId: "ios-sim:1A2B",
          screen: MobileDeviceScreen(width: 1206, height: 2622, orientation: "portrait", codec: "avc1.640033")))
    let stream = try MobileDeviceEvent(json: [
      "type": "device.stream", "deviceId": "ios-sim:1A2B", "state": "error", "error": "The helper quit",
    ])
    #expect(stream == .stream(deviceId: "ios-sim:1A2B", state: .error, error: "The helper quit"))
    let opened = try MobileDeviceEvent(json: ["type": "device.opened", "deviceId": "ios-sim:1A2B", "sessionId": "s1"])
    #expect(opened == .opened(deviceId: "ios-sim:1A2B", sessionId: "s1"))
    #expect(try MobileDeviceEvent(json: ["type": "devices.restarted"]) == .restarted)
    #expect(try MobileDeviceEvent(json: ["type": "device.later"]) == .other(type: "device.later"))
    #expect(MobileDeviceEvent.isDeviceEvent("devices.changed") && !MobileDeviceEvent.isDeviceEvent("terminal.data"))
  }

  @Test func readsTheDeviceFrameWithItsPictures() throws {
    let body = Data([0x89, 0x50, 0x4e, 0x47, 1, 2, 3])
    let button = Data([0x89, 0x50, 0x4e, 0x47, 9])
    let result: JSONValue = [
      "frame": [
        "width": 454, "height": 908.5, "screen": ["x": 22, "y": 21.5, "width": 410, "height": 865],
        "radii": [55, 55, 55.5, 55],
        "images": [
          ["x": -4, "y": 160, "width": 16, "height": 34, "png": .string(button.base64EncodedString())],
          ["x": 0, "y": 0, "width": 454, "height": 908.5, "png": .string(body.base64EncodedString())],
        ],
      ]
    ]
    let chrome = try #require(try MobileDeviceChrome.read(result))
    #expect(chrome.width == 454 && chrome.height == 908.5)
    #expect(chrome.screen == MobileDeviceChrome.Rect(x: 22, y: 21.5, width: 410, height: 865))
    #expect(chrome.radii == [55, 55, 55.5, 55])
    #expect(chrome.pictures.map(\.png) == [button, body])
    #expect(chrome.pictures[0].rect == MobileDeviceChrome.Rect(x: -4, y: 160, width: 16, height: 34))
    #expect(try MobileDeviceChrome.read(["frame": nil]) == nil)
  }

  @Test func refusesADeviceFrameItCannotRead() throws {
    let frame: JSONObject = [
      "width": 454, "height": 908, "screen": ["x": 22, "y": 21, "width": 410, "height": 865],
      "radii": [55, 55, 55, 55], "images": [["x": 0, "y": 0, "width": 454, "height": 908, "png": "iVBORw=="]],
    ]
    #expect(try MobileDeviceChrome.read(["frame": .object(frame)])?.pictures.count == 1)
    var threeCorners = frame
    threeCorners["radii"] = [55, 55, 55]
    var notBase64 = frame
    notBase64["images"] = [["x": 0, "y": 0, "width": 454, "height": 908, "png": "not base64!"]]
    var noScreen = frame
    noScreen["screen"] = nil
    for bad: JSONValue in [
      ["frame": .object(threeCorners)], ["frame": .object(notBase64)], ["frame": .object(noScreen)], [:],
    ] {
      #expect(throws: MobileDeviceChrome.Malformed.self) { try MobileDeviceChrome.read(bad) }
    }
  }

  @Test func writesInputsAsTheHostValidatesThem() {
    #expect(
      MobileDeviceInput.touch(.move, x: 1.2, y: 0.25, finger: 1).json == [
        "type": "touch", "phase": "move", "x": 1.0, "y": 0.25, "finger": 1,
      ])
    #expect(
      MobileDeviceInput.key(.down, code: "Backspace").json == ["type": "key", "phase": "down", "code": "Backspace"])
    #expect(MobileDeviceInput.text("你好").json == ["type": "text", "text": "你好"])
    #expect(MobileDeviceInput.button(.volumeUp).json == ["type": "button", "button": "volumeUp"])
    #expect(MobileDeviceButton.of(.ios).contains(.back) == false && MobileDeviceButton.of(.android).contains(.back))
  }

  @Test func cutsTextAsTheHostTakesIt() {
    #expect(MobileDeviceFlow.textPieces("a\u{7}b\tc\nd\u{1b}") == ["ab\tc\nd"])
    let long = String(repeating: "x", count: MobileDeviceFlow.maxText - 1) + "😀y"
    let pieces = MobileDeviceFlow.textPieces(long)
    #expect(pieces.count == 2 && pieces[1] == "😀y")
    #expect(pieces.allSatisfy { $0.utf16.count <= MobileDeviceFlow.maxText })
    #expect(MobileDeviceFlow.textPieces("\u{0}") == [])
  }
}

@Suite struct MobileDeviceFlowControl {
  @Test func acknowledgesTheLatestFrameOnce() {
    var acks = MobileDeviceAcks()
    let scheduled = [acks.done(3), acks.done(4), acks.done(5)]
    #expect(scheduled == [true, false, false])
    let taken = [acks.take(), acks.take()]
    #expect(taken == [5, nil])
    // A stream that started again counts from 1, which is acknowledged as it is.
    let again = acks.done(1)
    let restarted = acks.take()
    #expect(again && restarted == 1)
    _ = acks.done(9)
    acks.reset()
    let reset = acks.take()
    #expect(reset == nil)
  }

  @Test func decodesFromAKeyframeAfterADescriptionOrALoss() {
    var gate = MobileDeviceFrameGate()
    let start = [gate.admit(.delta), gate.admit(.seed), gate.admit(.description), gate.admit(.delta)]
    #expect(start == [.skip, .seed, .configure, .skip])
    let keyed = [gate.admit(.key), gate.admit(.delta)]
    #expect(keyed == [.decode, .decode])
    gate.lost()
    let afterLoss = [gate.admit(.delta), gate.admit(.key), gate.admit(.description), gate.admit(.delta)]
    #expect(afterLoss == [.skip, .decode, .configure, .skip])
  }

  @Test func sendsOnlyTheLatestWaitingMoveOfAFinger() {
    var queue = MobileDeviceInputQueue()
    queue.add(.touch(.begin, x: 0.1, y: 0.1, finger: 0))
    queue.add(.touch(.move, x: 0.2, y: 0.2, finger: 0))
    queue.add(.touch(.move, x: 0.5, y: 0.5, finger: 1))
    queue.add(.touch(.move, x: 0.3, y: 0.3, finger: 0))
    queue.add(.touch(.end, x: 0.3, y: 0.3, finger: 0))
    queue.add(.touch(.move, x: 0.6, y: 0.6, finger: 1))
    var sent: [MobileDeviceInput] = []
    while let input = queue.next() { sent.append(input) }
    #expect(
      sent == [
        .touch(.begin, x: 0.1, y: 0.1, finger: 0), .touch(.move, x: 0.3, y: 0.3, finger: 0),
        .touch(.move, x: 0.5, y: 0.5, finger: 1), .touch(.end, x: 0.3, y: 0.3, finger: 0),
        .touch(.move, x: 0.6, y: 0.6, finger: 1),
      ])
    #expect(queue.isEmpty)
  }
}

@Suite struct MobileDeviceVideo {
  @Test func readsTheCodecFromWebCodecsStrings() {
    #expect(MobileDeviceCodec(webCodecs: "avc1.640033") == .h264)
    #expect(MobileDeviceCodec(webCodecs: "hvc1.1.6.L153.B0") == .hevc)
    #expect(MobileDeviceCodec(webCodecs: "hev1.2.4.L120.B0") == .hevc)
    #expect(MobileDeviceCodec(webCodecs: "vp09.00.10.08") == nil)
  }

  @Test func makesAnH264FormatFromItsAvcC() throws {
    let video = try MobileDeviceVideoFormat(record: avcC, codec: .h264)
    #expect(video.parameterSets.count == 2 && video.lengthSize == 4)
    let format = try video.formatDescription()
    #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264)
    let size = CMVideoFormatDescriptionGetDimensions(format)
    #expect(size.width == 64 && size.height == 48)
  }

  @Test func makesAnHEVCFormatFromItsHvcC() throws {
    let video = try MobileDeviceVideoFormat(record: hvcC, codec: .hevc)
    #expect(video.parameterSets.count == 3 && video.lengthSize == 4)
    let format = try video.formatDescription()
    #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC)
    let size = CMVideoFormatDescriptionGetDimensions(format)
    #expect(size.width == 64 && size.height == 48)
  }

  @Test func tellsTheRecordsApartWithoutACodec() throws {
    #expect(try MobileDeviceVideoFormat(record: avcC, codec: nil).codec == .h264)
    #expect(try MobileDeviceVideoFormat(record: hvcC, codec: nil).codec == .hevc)
    #expect(throws: MobileDeviceVideoFormat.Failure.malformedRecord) {
      try MobileDeviceVideoFormat(record: hvcC, codec: .h264)
    }
    #expect(throws: MobileDeviceVideoFormat.Failure.malformedRecord) {
      try MobileDeviceVideoFormat(record: avcC.prefix(12), codec: nil)
    }
  }

  @Test func makesASampleOfAnAccessUnit() throws {
    for (record, unit) in [(avcC, h264Key), (hvcC, hevcDelta)] {
      let video = try MobileDeviceVideoFormat(record: record, codec: nil)
      let format = try video.formatDescription()
      let sample = try video.sampleBuffer(unit, format: format)
      #expect(CMSampleBufferGetNumSamples(sample) == 1)
      #expect(CMSampleBufferGetTotalSampleSize(sample) == unit.count)
      #expect(CMSampleBufferGetFormatDescription(sample) == format)
    }
  }

  @Test func refusesAnAccessUnitWhoseLengthsDoNotFillIt() throws {
    let video = try MobileDeviceVideoFormat(record: avcC, codec: .h264)
    let format = try video.formatDescription()
    for unit in [h264Key.dropLast(), h264Key + Data([0, 0]), Data(), Data([0, 0, 0, 0])] {
      #expect(throws: MobileDeviceVideoFormat.Failure.malformedAccessUnit) {
        try video.sampleBuffer(Data(unit), format: format)
      }
    }
  }
}

private final class DeviceCallChannel: HostChannel {
  private let result: JSONValue
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ result: JSONValue = .null) {
    self.result = result
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return result
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct MobileDeviceScreenshots {
  @Test func readsTheScreenshotsBase64PNG() async throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    let channel = DeviceCallChannel(["png": .string(png.base64EncodedString())])
    let client = MobileDeviceClient(channel: channel)
    #expect(try await client.screenshot("ios-sim:1A2B", sessionId: "s1") == png)
    #expect(channel.requests.map(\.method) == ["devices.screenshot"])
    #expect(channel.requests.first?.params == ["deviceId": "ios-sim:1A2B", "sessionId": "s1"])
  }

  @Test func refusesAScreenshotWithoutAPicture() async {
    let client = MobileDeviceClient(channel: DeviceCallChannel(["png": nil]))
    await #expect(throws: HostRequestError.self) { try await client.screenshot("ios-sim:1A2B", sessionId: "s1") }
  }
}

/// The host serves a device only to the session holding it, so every call after open names it.
@Suite struct MobileDeviceSessionCalls {
  @Test func namesTheSessionOnEveryCallOnAHeldDevice() async throws {
    let channel = DeviceCallChannel()
    let client = MobileDeviceClient(channel: channel)
    _ = try await client.watch("ios-sim:1", sessionId: "s1")
    // An empty answer is no frame; only the request matters here.
    _ = try? await client.chrome("ios-sim:1", sessionId: "s1")
    try await client.ack("ios-sim:1", sessionId: "s1", seq: 7)
    try await client.input("ios-sim:1", sessionId: "s1", .text("hi"))
    try await client.handBack("ios-sim:1", sessionId: "s1")
    try await client.stopAgent("ios-sim:1", sessionId: "s1")
    try await client.unwatch("ios-sim:1", sessionId: "s1")
    #expect(
      channel.requests.map(\.method) == [
        "devices.watch", "devices.frame", "devices.ack", "devices.input", "devices.handBack", "devices.stopAgent",
        "devices.unwatch",
      ])
    for request in channel.requests {
      #expect(request.params["deviceId"] == "ios-sim:1", "\(request.method)")
      #expect(request.params["sessionId"] == "s1", "\(request.method)")
    }
    #expect(channel.requests[2].params["seq"] == 7)
    #expect(channel.requests[3].params["input"] == MobileDeviceInput.text("hi").json)
  }
}
