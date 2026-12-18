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
}
