import Foundation
import Testing
import UniformTypeIdentifiers

@testable import KettuKit

@Suite("PickedFileReader and bounded image transfer")
struct PickedFileReaderTests {
  @Test("Theme byte caps match manifest and zip package limits")
  func themeLimits() {
    #expect(PickedFileLimits.themeBytes(forFileName: "my-theme.json") == KettuThemeConstants.maxBytes)
    #expect(PickedFileLimits.themeBytes(forFileName: "my-theme.JSON") == KettuThemeConstants.maxBytes)
    #expect(PickedFileLimits.themeBytes(forFileName: "bundle.zip") == KettuThemeConstants.maxPackageBytes)
    #expect(PickedFileLimits.themeBytes(forFileName: "BUNDLE.ZIP") == KettuThemeConstants.maxPackageBytes)
    #expect(PickedFileLimits.botSpaceBytes == ByteStreams.maxUpload)
    #expect(PickedFileLimits.workflowBytes == 256 * 1024)
    #expect(PickedFileLimits.sshPrivateKeyBytes == 64 * 1024)
  }

  @Test("readBytes accepts exact limit and rejects sparse oversized files without reading them")
  func readBytesBounds() throws {
    let dir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let exact = dir.appending(path: "theme.json")
    try Data(repeating: 0x61, count: PickedFileLimits.themeBytes(forFileName: "theme.json")).write(to: exact)
    let readExact = try PickedFileReader.readBytes(
      at: exact, maxBytes: PickedFileLimits.themeBytes(forFileName: "theme.json"))
    #expect(readExact.count == KettuThemeConstants.maxBytes)

    let huge = dir.appending(path: "huge.bin")
    try writeSparseFile(at: huge, byteCount: 100 * 1024 * 1024)
    #expect(throws: AttachmentFile.ReadFailure.tooLarge) {
      _ = try PickedFileReader.readBytes(at: huge, maxBytes: PickedFileLimits.botSpaceBytes)
    }
    #expect(throws: AttachmentFile.ReadFailure.tooLarge) {
      _ = try PickedFileReader.readBytes(at: huge, maxBytes: PickedFileLimits.themeBytes(forFileName: "huge.zip"))
    }
  }

  @Test("readUTF8Text enforces workflow and SSH private key byte caps and UTF-8 validation")
  func readUTF8TextBoundsAndValidation() throws {
    let dir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let keyFile = dir.appending(path: "id_ed25519")
    let keyContent = String(repeating: "A", count: PickedFileLimits.sshPrivateKeyBytes)
    try Data(keyContent.utf8).write(to: keyFile)
    let loadedKey = try PickedFileReader.readUTF8Text(at: keyFile, maxBytes: PickedFileLimits.sshPrivateKeyBytes)
    #expect(loadedKey == keyContent)

    let oversizedKey = dir.appending(path: "huge_key")
    try writeSparseFile(at: oversizedKey, byteCount: PickedFileLimits.sshPrivateKeyBytes + 1)
    #expect(throws: PickedTextFailure.tooLarge(maxBytes: PickedFileLimits.sshPrivateKeyBytes)) {
      _ = try PickedFileReader.readUTF8Text(at: oversizedKey, maxBytes: PickedFileLimits.sshPrivateKeyBytes)
    }

    let oversizedWorkflow = dir.appending(path: "huge.yaml")
    try writeSparseFile(at: oversizedWorkflow, byteCount: PickedFileLimits.workflowBytes + 1)
    #expect(throws: PickedTextFailure.tooLarge(maxBytes: PickedFileLimits.workflowBytes)) {
      _ = try PickedFileReader.readUTF8Text(at: oversizedWorkflow, maxBytes: PickedFileLimits.workflowBytes)
    }

    let invalidUTF8 = dir.appending(path: "bad.yaml")
    try Data([0xFF, 0xFE, 0xFD]).write(to: invalidUTF8)
    #expect(throws: PickedTextFailure.notUTF8) {
      _ = try PickedFileReader.readUTF8Text(at: invalidUTF8, maxBytes: PickedFileLimits.workflowBytes)
    }

    let nulBinary = dir.appending(path: "nul.key")
    try Data([0x41, 0x00, 0x42]).write(to: nulBinary)
    #expect(throws: PickedTextFailure.notUTF8) {
      _ = try PickedFileReader.readUTF8Text(at: nulBinary, maxBytes: PickedFileLimits.sshPrivateKeyBytes)
    }
  }

  @Test("readTransferredImage and PickedImageTransfer enforce maxUpload before reading into RAM")
  func pickedImageTransferBounds() async throws {
    let dir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let validFile = dir.appending(path: "photo.png")
    let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    try payload.write(to: validFile)

    let emptyFile = dir.appending(path: "empty.png")
    try Data().write(to: emptyFile)

    let hugeFile = dir.appending(path: "huge.png")
    try writeSparseFile(at: hugeFile, byteCount: ByteStreams.maxUpload + 1)

    #expect(PhotoLibraryAttachment.readTransferredImage(from: validFile) == .data(payload))
    #expect(PhotoLibraryAttachment.readTransferredImage(from: emptyFile) == .unreadable)
    #expect(
      PhotoLibraryAttachment.readTransferredImage(from: hugeFile)
        == .tooLarge(byteCount: Int64(ByteStreams.maxUpload + 1))
    )

    let validProvider = NSItemProvider()
    validProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.png.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(validFile, false, nil)
      return nil
    }
    let loadedValid = try await loadPickedImage(from: validProvider)
    #expect(loadedValid.outcome == .data(payload))

    let hugeProvider = NSItemProvider()
    hugeProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.png.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(hugeFile, false, nil)
      return nil
    }
    let loadedHuge = try await loadPickedImage(from: hugeProvider)
    #expect(loadedHuge.outcome == .tooLarge(byteCount: Int64(ByteStreams.maxUpload + 1)))
  }

  // MARK: - Helpers

  private func makeTempDir() -> URL {
    let url = URL.temporaryDirectory.appending(
      path: "PickedFileReaderTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func writeSparseFile(at url: URL, byteCount: Int) throws {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(byteCount))
  }

  private func loadPickedImage(from provider: NSItemProvider) async throws -> PickedImageTransfer {
    try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadTransferable(type: PickedImageTransfer.self) { result in
        continuation.resume(with: result)
      }
    }
  }
}
