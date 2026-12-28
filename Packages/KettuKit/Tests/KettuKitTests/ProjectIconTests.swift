import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("ProjectIcon")
struct ProjectIconTests {
  private static let sampleFile = "0123456789abcdef.png"
  private static let sampleLongFile = String(repeating: "a", count: 64) + ".webp"
  private static let sampleSvgFile = "fedcba9876543210.svg"
  private static let samplePngEnvelopeUrl = "data:image/png;base64,iVBORw0KGgo="
  private static let sampleSvgEnvelopeUrl = "data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="

  // MARK: - Helpers for minimal valid raster headers

  private static func makePNG(width: UInt32, height: UInt32, extraBytes: Int = 0) -> Data {
    var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    // IHDR chunk length (13) + "IHDR"
    data.append(contentsOf: [0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
    var w = width.bigEndian
    var h = height.bigEndian
    withUnsafeBytes(of: &w) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: &h) { data.append(contentsOf: $0) }
    // Bit depth, color type, compression, filter, interlace
    data.append(contentsOf: [0x08, 0x06, 0x00, 0x00, 0x00])
    if extraBytes > 0 {
      data.append(Data(repeating: 0x00, count: extraBytes))
    }
    return data
  }

  private static func makeWebPVP8(width: UInt16, height: UInt16) -> Data {
    var data = Data("RIFF".utf8)
    data.append(contentsOf: [0x1A, 0x00, 0x00, 0x00])
    data.append(contentsOf: "WEBP".utf8)
    data.append(contentsOf: "VP8 ".utf8)
    data.append(contentsOf: [0x0A, 0x00, 0x00, 0x00])
    // 3-byte frame tag + VP8 start code (0x9D 0x01 0x2A)
    data.append(contentsOf: [0x00, 0x00, 0x00, 0x9D, 0x01, 0x2A])
    let w = width & 0x3FFF
    let h = height & 0x3FFF
    data.append(contentsOf: [UInt8(w & 0xFF), UInt8(w >> 8), UInt8(h & 0xFF), UInt8(h >> 8)])
    return data
  }

  private static func makeWebPVP8L(width: Int, height: Int) -> Data {
    var data = Data("RIFF".utf8)
    data.append(contentsOf: [0x15, 0x00, 0x00, 0x00])
    data.append(contentsOf: "WEBP".utf8)
    data.append(contentsOf: "VP8L".utf8)
    data.append(contentsOf: [0x05, 0x00, 0x00, 0x00])
    let wMinus1 = UInt32(width - 1) & 0x3FFF
    let hMinus1 = UInt32(height - 1) & 0x3FFF
    let bits = wMinus1 | (hMinus1 << 14)
    data.append(0x2F)  // VP8L signature byte
    data.append(UInt8(bits & 0xFF))
    data.append(UInt8((bits >> 8) & 0xFF))
    data.append(UInt8((bits >> 16) & 0xFF))
    data.append(UInt8((bits >> 24) & 0xFF))
    return data
  }

  private static func makeWebPVP8X(width: Int, height: Int) -> Data {
    var data = Data("RIFF".utf8)
    data.append(contentsOf: [0x16, 0x00, 0x00, 0x00])
    data.append(contentsOf: "WEBP".utf8)
    data.append(contentsOf: "VP8X".utf8)
    data.append(contentsOf: [0x0A, 0x00, 0x00, 0x00])
    // 4 bytes flags
    data.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
    let wMinus1 = width - 1
    let hMinus1 = height - 1
    data.append(contentsOf: [
      UInt8(wMinus1 & 0xFF), UInt8((wMinus1 >> 8) & 0xFF), UInt8((wMinus1 >> 16) & 0xFF),
      UInt8(hMinus1 & 0xFF), UInt8((hMinus1 >> 8) & 0xFF), UInt8((hMinus1 >> 16) & 0xFF),
    ])
    return data
  }

  private static func dataUrl(_ mime: String, _ bytes: Data) -> String {
    "data:\(mime);base64,\(bytes.base64EncodedString())"
  }

  // MARK: - Filename & Data URL validation

  @Test func validatesCachedImageFilenames() {
    #expect(ProjectIcon.isValidImageFile(Self.sampleFile))
    #expect(ProjectIcon.isValidImageFile(Self.sampleLongFile))
    #expect(ProjectIcon.isValidImageFile(Self.sampleSvgFile))
    #expect(ProjectIcon.isValidImageFile("0123456789abcdef.webp"))

    #expect(!ProjectIcon.isValidImageFile(""))
    #expect(!ProjectIcon.isValidImageFile("0123456789abcde.png"))  // 15 hex chars
    #expect(!ProjectIcon.isValidImageFile(String(repeating: "a", count: 65) + ".png"))  // 65 hex chars
    #expect(!ProjectIcon.isValidImageFile("ABCDEF0123456789.png"))  // uppercase hex
    #expect(!ProjectIcon.isValidImageFile("0123456789abcdef.PNG"))  // uppercase ext
    #expect(!ProjectIcon.isValidImageFile("0123456789abcdef.ico"))
    #expect(!ProjectIcon.isValidImageFile("0123456789abcdef.jpg"))
    #expect(!ProjectIcon.isValidImageFile("../0123456789abcdef.png"))
    #expect(!ProjectIcon.isValidImageFile("/etc/passwd"))
    #expect(!ProjectIcon.isValidImageFile("nested/0123456789abcdef.png"))
    #expect(!ProjectIcon.isValidImageFile("logo.png"))
    #expect(!ProjectIcon.isValidImageFile(Self.samplePngEnvelopeUrl))
  }

  @Test func validatesImageDataUrlEnvelopeAndExactByteLimits() {
    #expect(ProjectIcon.isValidImageDataUrl(Self.samplePngEnvelopeUrl))
    #expect(ProjectIcon.isValidImageDataUrl(Self.sampleSvgEnvelopeUrl))
    #expect(ProjectIcon.isValidImageDataUrl(Self.dataUrl("image/webp", Self.makeWebPVP8(width: 16, height: 16))))

    // Exact raw byte limits: <= 32 KiB for PNG/WebP, <= 16 KiB for SVG.
    let exactMaxPng = Self.dataUrl("image/png", Data(repeating: 0x41, count: ProjectIcon.imageMaxBytes))
    let overMaxPng = Self.dataUrl("image/png", Data(repeating: 0x41, count: ProjectIcon.imageMaxBytes + 1))
    let exactMaxWebp = Self.dataUrl("image/webp", Data(repeating: 0x42, count: ProjectIcon.imageMaxBytes))
    let overMaxWebp = Self.dataUrl("image/webp", Data(repeating: 0x42, count: ProjectIcon.imageMaxBytes + 1))
    let exactMaxSvg = Self.dataUrl("image/svg+xml", Data(repeating: 0x20, count: ProjectIcon.svgMaxBytes))
    let overMaxSvg = Self.dataUrl("image/svg+xml", Data(repeating: 0x20, count: ProjectIcon.svgMaxBytes + 1))
    #expect(ProjectIcon.isValidImageDataUrl(exactMaxPng))
    #expect(!ProjectIcon.isValidImageDataUrl(overMaxPng))
    #expect(ProjectIcon.isValidImageDataUrl(exactMaxWebp))
    #expect(!ProjectIcon.isValidImageDataUrl(overMaxWebp))
    #expect(ProjectIcon.isValidImageDataUrl(exactMaxSvg))
    #expect(!ProjectIcon.isValidImageDataUrl(overMaxSvg))

    // Malformed envelopes, unsupported MIME types, invalid base64, padding, or whitespace.
    #expect(!ProjectIcon.isValidImageDataUrl(""))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:text/html;base64,PHNjcmlwdD48L3NjcmlwdD4="))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/jpeg;base64,/9j/4AAQ"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/svg+xml;charset=utf-8;base64,PHN2Zz48L3N2Zz4="))
    #expect(!ProjectIcon.isValidImageDataUrl("DATA:image/png;base64,iVBORw0KGgo="))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,not-valid-base64!"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,abc"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,A==="))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,===="))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,A=AA"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,AAAA\nBBBB"))
    #expect(!ProjectIcon.isValidImageDataUrl("data:image/png;base64,iVBORw0KGgo= "))
  }

  // MARK: - Strict validate(_:) and lenient parse(_:)

  @Test func strictlyValidatesIconsEmojisAndImages() {
    #expect(
      ProjectIcon.validate(["kind": "icon", "value": "rocket", "color": "blue"])
        == .valid(.icon(.rocket, color: .blue))
    )
    #expect(
      ProjectIcon.validate(["kind": "emoji", "value": " 🦊 "])
        == .valid(.emoji("🦊"))
    )
    #expect(
      ProjectIcon.validate(["kind": "image", "value": .string(Self.sampleFile)])
        == .valid(.image(value: Self.sampleFile, dataUrl: nil))
    )
    #expect(
      ProjectIcon.validate(["kind": "image", "value": .string(Self.sampleFile), "dataUrl": .null])
        == .valid(.image(value: Self.sampleFile, dataUrl: nil))
    )
    #expect(
      ProjectIcon.validate(["kind": "image", "value": "", "dataUrl": .string(Self.samplePngEnvelopeUrl)])
        == .valid(.image(value: "", dataUrl: Self.samplePngEnvelopeUrl))
    )
    #expect(
      ProjectIcon.validate([
        "kind": "image",
        "value": .string(Self.sampleSvgFile),
        "dataUrl": .string(Self.sampleSvgEnvelopeUrl),
      ])
        == .valid(.image(value: Self.sampleSvgFile, dataUrl: Self.sampleSvgEnvelopeUrl))
    )

    // Invalid image payloads must be rejected.
    let invalidPayloads: [JSONValue] = [
      ["kind": "image", "value": "../secret.png"],
      ["kind": "image", "value": "/etc/passwd"],
      ["kind": "image", "value": "nested/icon.png"],
      ["kind": "image", "value": .string(Self.samplePngEnvelopeUrl)],
      ["kind": "image", "value": ""],
      ["kind": "image", "value": .string(Self.sampleFile), "color": "red"],
      ["kind": "image", "value": "", "dataUrl": "data:text/html;base64,PHNjcmlwdD48L3NjcmlwdD4="],
      ["kind": "image", "value": "", "dataUrl": "data:image/jpeg;base64,/9j/4AAQ"],
      ["kind": "image", "value": .string(Self.sampleFile), "dataUrl": 42],
      [
        "kind": "image",
        "value": "",
        "dataUrl": .string(Self.dataUrl("image/png", Data(repeating: 0x01, count: ProjectIcon.imageMaxBytes + 1))),
      ],
      ["kind": "unknown", "value": "x"],
      .string("not-an-object"),
    ]
    for payload in invalidPayloads {
      if case .valid = ProjectIcon.validate(payload) {
        Issue.record("Expected invalid result for payload: \(payload)")
      }
    }
  }

  @Test func lenientlyParsesImagesAndDegradesMalformedDataUrlsSafely() {
    // Hydrated image icon retains both filename and dataUrl.
    #expect(
      ProjectIcon.parse([
        "kind": "image",
        "value": .string(Self.sampleFile),
        "dataUrl": .string(Self.samplePngEnvelopeUrl),
      ])
        == .image(value: Self.sampleFile, dataUrl: Self.samplePngEnvelopeUrl)
    )

    // Unhydrated image icon (omitted or null dataUrl) still preserves filename.
    #expect(
      ProjectIcon.parse(["kind": "image", "value": .string(Self.sampleFile)])
        == .image(value: Self.sampleFile, dataUrl: nil)
    )
    #expect(
      ProjectIcon.parse(["kind": "image", "value": .string(Self.sampleFile), "dataUrl": .null])
        == .image(value: Self.sampleFile, dataUrl: nil)
    )

    // Malformed or oversized dataUrl drops only dataUrl while keeping valid cached filename.
    #expect(
      ProjectIcon.parse([
        "kind": "image",
        "value": .string(Self.sampleFile),
        "dataUrl": "data:text/html;base64,PHNjcmlwdD4=",
      ])
        == .image(value: Self.sampleFile, dataUrl: nil)
    )
    #expect(
      ProjectIcon.parse([
        "kind": "image",
        "value": .string(Self.sampleSvgFile),
        "dataUrl": .string(Self.dataUrl("image/svg+xml", Data(repeating: 0x20, count: ProjectIcon.svgMaxBytes + 1))),
      ])
        == .image(value: Self.sampleSvgFile, dataUrl: nil)
    )

    // Draft upload with empty filename + valid dataUrl is preserved.
    #expect(
      ProjectIcon.parse(["kind": "image", "value": "", "dataUrl": .string(Self.samplePngEnvelopeUrl)])
        == .image(value: "", dataUrl: Self.samplePngEnvelopeUrl)
    )

    // Unsafe filenames or empty filename without valid dataUrl drop to nil.
    #expect(ProjectIcon.parse(["kind": "image", "value": "../escape.png"]) == nil)
    #expect(
      ProjectIcon.parse([
        "kind": "image",
        "value": "../escape.png",
        "dataUrl": .string(Self.samplePngEnvelopeUrl),
      ]) == nil
    )
    #expect(ProjectIcon.parse(["kind": "image", "value": "logo.png"]) == nil)
    #expect(ProjectIcon.parse(["kind": "image", "value": ""]) == nil)
    #expect(ProjectIcon.parse(["kind": "unknown", "value": "x"]) == nil)
  }

  // MARK: - Lossless Codable roundtrip, equality, and normalization

  @Test func roundtripsImageIconsThroughCodableAndStripsDataUrl() throws {
    let hydrated = ProjectIcon.image(value: Self.sampleFile, dataUrl: Self.samplePngEnvelopeUrl)
    let unhydrated = ProjectIcon.image(value: Self.sampleFile, dataUrl: nil)
    let draftUpload = ProjectIcon.image(value: "", dataUrl: Self.sampleSvgEnvelopeUrl)

    #expect(hydrated != unhydrated)
    #expect(hydrated.strippingDataUrl == unhydrated)
    #expect(ProjectIcon.icon(.rocket, color: .blue).strippingDataUrl == .icon(.rocket, color: .blue))
    #expect(ProjectIcon.emoji("🚀").strippingDataUrl == .emoji("🚀"))

    // Hydrated roundtrip preserves dataUrl.
    let hydratedJson = try JSONValue(encoding: hydrated)
    #expect(
      hydratedJson == [
        "kind": "image", "value": .string(Self.sampleFile), "dataUrl": .string(Self.samplePngEnvelopeUrl),
      ])
    #expect(hydratedJson == hydrated.jsonValue)
    #expect(try hydratedJson.decode(as: ProjectIcon.self) == hydrated)

    // Unhydrated roundtrip omits dataUrl key completely.
    let unhydratedJson = try JSONValue(encoding: unhydrated)
    #expect(unhydratedJson == ["kind": "image", "value": .string(Self.sampleFile)])
    #expect(unhydratedJson["dataUrl"] == nil)
    #expect(unhydratedJson == unhydrated.jsonValue)
    #expect(try unhydratedJson.decode(as: ProjectIcon.self) == unhydrated)

    // Draft upload with empty filename roundtrips losslessly.
    let draftJson = try JSONValue(encoding: draftUpload)
    #expect(try draftJson.decode(as: ProjectIcon.self) == draftUpload)
  }

  @Test func projectDecodingPreservesHydratedImageIconsAndDegradesMalformedOnes() throws {
    let hydratedProjectJSON: JSONValue = [
      "path": "/Users/dev/app",
      "name": "App",
      "icon": [
        "kind": "image",
        "value": .string(Self.sampleFile),
        "dataUrl": .string(Self.samplePngEnvelopeUrl),
      ],
      "missing": false,
      "lastOpenedAt": 100,
    ]
    let project = try hydratedProjectJSON.decode(as: Project.self)
    #expect(project.icon == .image(value: Self.sampleFile, dataUrl: Self.samplePngEnvelopeUrl))

    // Roundtrip through local cache JSON encoding preserves dataUrl.
    let reencoded = try JSONValue(encoding: project)
    let reloaded = try reencoded.decode(as: Project.self)
    #expect(reloaded.icon == project.icon)

    // Malformed icon does not fail Project decoding.
    let malformedIconProjectJSON: JSONValue = [
      "path": "/Users/dev/bad",
      "name": "Bad",
      "icon": ["kind": "image", "value": "../traversal.png"],
      "missing": false,
      "lastOpenedAt": 101,
    ]
    let badProject = try malformedIconProjectJSON.decode(as: Project.self)
    #expect(badProject.icon == nil)
  }

  // MARK: - ProjectIconImagePayload decoding & security bounds

  @Test func decodesValidPngWebpAndSvgPayloadsAndRejectsInvalidOnes() throws {
    let png64 = Self.dataUrl("image/png", Self.makePNG(width: 64, height: 32))
    let decodedPng = try #require(ProjectIconImagePayload.decode(dataUrl: png64))
    #expect(decodedPng.mimeType == .png)
    #expect(decodedPng.pixelWidth == 64)
    #expect(decodedPng.pixelHeight == 32)
    #expect(!decodedPng.isSVG)
    #expect(decodedPng.svgMarkup == nil)

    let vp8 = Self.dataUrl("image/webp", Self.makeWebPVP8(width: 48, height: 64))
    let decodedVp8 = try #require(ProjectIconImagePayload.decode(dataUrl: vp8))
    #expect(decodedVp8.mimeType == .webp)
    #expect(decodedVp8.pixelWidth == 48)
    #expect(decodedVp8.pixelHeight == 64)

    let vp8l = Self.dataUrl("image/webp", Self.makeWebPVP8L(width: 64, height: 64))
    let decodedVp8l = try #require(ProjectIconImagePayload.decode(dataUrl: vp8l))
    #expect(decodedVp8l.pixelWidth == 64)
    #expect(decodedVp8l.pixelHeight == 64)

    let vp8x = Self.dataUrl("image/webp", Self.makeWebPVP8X(width: 32, height: 64))
    let decodedVp8x = try #require(ProjectIconImagePayload.decode(dataUrl: vp8x))
    #expect(decodedVp8x.pixelWidth == 32)
    #expect(decodedVp8x.pixelHeight == 64)

    let svgMarkup =
      #"<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><circle cx="32" cy="32" r="24"/></svg>"#
    let svgUrl = Self.dataUrl("image/svg+xml", Data(svgMarkup.utf8))
    let decodedSvg = try #require(ProjectIconImagePayload.decode(dataUrl: svgUrl))
    #expect(decodedSvg.mimeType == .svg)
    #expect(decodedSvg.isSVG)
    #expect(decodedSvg.svgMarkup == svgMarkup)

    // Pixel bounds (> 64px) rejected for PNG and all WebP variants.
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/png", Self.makePNG(width: 65, height: 64))) == nil)
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/png", Self.makePNG(width: 64, height: 65))) == nil)
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/webp", Self.makeWebPVP8(width: 65, height: 64)))
        == nil)
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/webp", Self.makeWebPVP8L(width: 64, height: 65)))
        == nil)
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/webp", Self.makeWebPVP8X(width: 128, height: 64)))
        == nil)

    // Magic-byte / MIME mismatches rejected.
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/webp", Self.makePNG(width: 32, height: 32))) == nil)
    #expect(
      ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/png", Self.makeWebPVP8(width: 32, height: 32))) == nil
    )
    #expect(ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/png", Data(svgMarkup.utf8))) == nil)
    // Truncated PNG header without IHDR.
    #expect(ProjectIconImagePayload.decode(dataUrl: Self.samplePngEnvelopeUrl) == nil)

    // Invalid SVG payloads (non-SVG HTML, NUL bytes, invalid UTF-8) rejected.
    #expect(ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/svg+xml", Data("<html></html>".utf8))) == nil)
    #expect(ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/svg+xml", Data("<svg>\0</svg>".utf8))) == nil)
    #expect(ProjectIconImagePayload.decode(dataUrl: Self.dataUrl("image/svg+xml", Data([0xFF, 0xFE, 0x3C]))) == nil)
  }

  // MARK: - Edit overwrite protection & HostClient.updateProject wire behavior

  @Test func iconPatchPreservesUnchangedCustomImageAndAppliesExplicitChanges() {
    let hydratedImage = ProjectIcon.image(value: Self.sampleFile, dataUrl: Self.samplePngEnvelopeUrl)
    let unhydratedImage = ProjectIcon.image(value: Self.sampleFile, dataUrl: nil)

    // Unchanged icons produce .unchanged so projects.update omits the icon field.
    #expect(ProjectIcon.iconPatch(initial: hydratedImage, draft: hydratedImage) == .unchanged)
    #expect(ProjectIcon.iconPatch(initial: unhydratedImage, draft: unhydratedImage) == .unchanged)
    #expect(ProjectIcon.iconPatch(initial: nil, draft: nil) == .unchanged)
    #expect(ProjectIcon.iconPatch(initial: .icon(.code, color: .blue), draft: .icon(.code, color: .blue)) == .unchanged)

    // Explicit clear or replacement produces .set(...).
    #expect(ProjectIcon.iconPatch(initial: hydratedImage, draft: nil) == .set(nil))
    #expect(
      ProjectIcon.iconPatch(initial: hydratedImage, draft: .icon(.rocket, color: .purple))
        == .set(.icon(.rocket, color: .purple))
    )
    #expect(ProjectIcon.iconPatch(initial: hydratedImage, draft: .emoji("🚀")) == .set(.emoji("🚀")))

    // Switching to an already-cached image file strips hydrated dataUrl to avoid re-upload.
    #expect(
      ProjectIcon.iconPatch(initial: .icon(.folder, color: nil), draft: hydratedImage)
        == .set(.image(value: Self.sampleFile, dataUrl: nil))
    )

    // New image upload (empty filename) keeps dataUrl intact.
    let newUpload = ProjectIcon.image(value: "", dataUrl: Self.samplePngEnvelopeUrl)
    #expect(ProjectIcon.iconPatch(initial: nil, draft: newUpload) == .set(newUpload))
  }

  @Test func updateProjectRPCOmitsIconWhenUnchangedAndAvoidsReuploadingHydratedDataUrl() async throws {
    let recordedParams = Mutex<[JSONValue]>([])
    let hydratedIcon = ProjectIcon.image(value: Self.sampleFile, dataUrl: Self.samplePngEnvelopeUrl)
    let projectResponse: JSONValue = [
      "path": "/Users/dev/app",
      "name": "Renamed App",
      "customName": true,
      "icon": [
        "kind": "image",
        "value": .string(Self.sampleFile),
        "dataUrl": .string(Self.samplePngEnvelopeUrl),
      ],
      "missing": false,
      "lastOpenedAt": 200,
    ]
    let channel = CapturingProjectChannel { method, params in
      if method == "projects.update" {
        recordedParams.withLock { $0.append(params) }
      }
      return projectResponse
    }
    let client = HostClient(channel: channel)

    // 1. Editing name only while preserving image icon sends no "icon" key.
    let updated = try await client.updateProject(
      "/Users/dev/app",
      name: .set("Renamed App"),
      folders: .set(["/Users/dev/app"]),
      icon: ProjectIcon.iconPatch(initial: hydratedIcon, draft: hydratedIcon)
    )
    #expect(updated.icon == hydratedIcon)

    // 2. Explicitly resetting icon sends "icon": null.
    _ = try await client.updateProject(
      "/Users/dev/app",
      icon: ProjectIcon.iconPatch(initial: hydratedIcon, draft: nil)
    )

    // 3. Explicitly passing a cached image with hydrated dataUrl strips dataUrl on the wire.
    _ = try await client.updateProject(
      "/Users/dev/app",
      icon: .set(hydratedIcon)
    )

    // 4. Explicitly uploading a new image (empty value) preserves dataUrl on the wire.
    _ = try await client.updateProject(
      "/Users/dev/app",
      icon: .set(.image(value: "", dataUrl: Self.sampleSvgEnvelopeUrl))
    )

    let sent = recordedParams.withLock { $0 }
    #expect(sent.count == 4)
    #expect(sent[0]["name"] == .string("Renamed App"))
    #expect(sent[0]["icon"] == nil)
    #expect(sent[1]["icon"] == .null)
    #expect(sent[2]["icon"] == ["kind": "image", "value": .string(Self.sampleFile)])
    #expect(sent[2]["icon"]?["dataUrl"] == nil)
    #expect(
      sent[3]["icon"] == ["kind": "image", "value": "", "dataUrl": .string(Self.sampleSvgEnvelopeUrl)]
    )
  }
}

private struct CapturingProjectChannel: HostChannel {
  let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
