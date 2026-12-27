import Foundation
import Testing

@testable import KettuKit

struct AttachmentFileTests {
  @Test func smallTextFilesUseUtf8ValidationAndFallback() {
    let utf8Xml = Data("<root><item>ok</item></root>".utf8)
    #expect(AttachmentFile.mimeType(utf8Xml, name: "sample.xml") == "application/xml")

    let plainText = Data("hello world".utf8)
    #expect(AttachmentFile.mimeType(plainText, name: "notes.unknown") == "text/plain")

    // 小体积非 UTF-8 字节不得标为 text/*
    let nonUtf8 = Data([0xFF, 0xFE, 0x00, 0x41])
    #expect(AttachmentFile.mimeType(nonUtf8, name: "broken.xml") == "application/octet-stream")
  }

  @Test func largeFilesAboveEmbedThresholdSkipUtf8ScanAndKeepExtensionMime() {
    let largePayload = Data(repeating: 0x41, count: AttachmentLimits.embedBytes + 1024)
    #expect(AttachmentFile.mimeType(largePayload, name: "payload.xml") == "application/xml")
    #expect(AttachmentFile.mimeType(largePayload, name: "payload.json") == "application/json")
    #expect(AttachmentFile.mimeType(largePayload, name: "payload.unknown") == "application/octet-stream")
    #expect(AttachmentLimits.promptBytes == 20 * 1024 * 1024)
  }

  @Test func videoExtensionsResolveVideoMimeTypesEvenForSmallPayloads() {
    let mp4Header = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])
    let asciiPayload = Data("short-video-stub".utf8)

    #expect(AttachmentFile.mimeType(mp4Header, name: "clip.mp4") == "video/mp4")
    #expect(AttachmentFile.mimeType(mp4Header, name: "IMG_1234.MOV") == "video/quicktime")
    #expect(AttachmentFile.mimeType(mp4Header, name: "recording.m4v") == "video/x-m4v")
    #expect(AttachmentFile.mimeType(mp4Header, name: "demo.webm") == "video/webm")
    #expect(AttachmentFile.mimeType(mp4Header, name: "capture.mkv") == "video/x-matroska")
    #expect(AttachmentFile.mimeType(asciiPayload, name: "tiny.mp4") == "video/mp4")
    #expect(AttachmentFile.mimeType(asciiPayload, name: "tiny.mov") == "video/quicktime")
  }

  @Test func readBoundedBytesEnforcesLimitAndSupportsExactBoundary() throws {
    let dir = URL.temporaryDirectory.appending(
      path: "AttachmentFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let exactURL = dir.appending(path: "exact.mp4")
    let exactBytes = Data(repeating: 0x2A, count: 1024)
    try exactBytes.write(to: exactURL)
    #expect(try AttachmentFile.readBoundedBytes(at: exactURL, maxBytes: 1024) == exactBytes)

    let overURL = dir.appending(path: "over.mp4")
    try Data(repeating: 0x2A, count: 1025).write(to: overURL)
    #expect(throws: AttachmentFile.ReadFailure.tooLarge) {
      _ = try AttachmentFile.readBoundedBytes(at: overURL, maxBytes: 1024)
    }

    // Sparse oversized file (> 20 MiB) fails on pre-read size check without reading into RAM.
    let sparseURL = dir.appending(path: "huge.mov")
    FileManager.default.createFile(atPath: sparseURL.path, contents: nil)
    let handle = try FileHandle(forWritingTo: sparseURL)
    try handle.truncate(atOffset: UInt64(ByteStreams.maxUpload + 1))
    try handle.close()
    #expect(AttachmentFile.fileSize(at: sparseURL) == Int64(ByteStreams.maxUpload + 1))
    #expect(throws: AttachmentFile.ReadFailure.tooLarge) {
      _ = try AttachmentFile.readBoundedBytes(at: sparseURL, maxBytes: ByteStreams.maxUpload)
    }
  }
}
