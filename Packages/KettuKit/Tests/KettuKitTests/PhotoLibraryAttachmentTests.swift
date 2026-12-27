import CoreTransferable
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import KettuKit

struct PhotoLibraryAttachmentTests {
  // MARK: - Media type detection

  @Test func classifiesStandardImagesAsImage() {
    #expect(PhotoLibraryAttachment.mediaKind(for: [.jpeg]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.png]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.heic]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.gif]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.webP]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.image]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: []) == .image)
  }

  @Test func classifiesLivePhotosAndMixedImageItemsAsImage() {
    #expect(PhotoLibraryAttachment.mediaKind(for: [.livePhoto]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.livePhoto, .jpeg]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.heic, .livePhoto]) == .image)
    // Live Photos may expose a paired QuickTime movie; they must still stay on the image path.
    #expect(PhotoLibraryAttachment.mediaKind(for: [.livePhoto, .heic, .quickTimeMovie]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.jpeg, .mpeg4Movie]) == .image)
  }

  @Test func classifiesMoviesAndVideosAsVideo() {
    #expect(PhotoLibraryAttachment.mediaKind(for: [.mpeg4Movie]) == .video)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.quickTimeMovie]) == .video)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.movie]) == .video)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.video]) == .video)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.avi]) == .video)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.data, .quickTimeMovie]) == .video)

    if let m4v = UTType(filenameExtension: "m4v") {
      #expect(PhotoLibraryAttachment.mediaKind(for: [m4v]) == .video)
    }
    if let webm = UTType(filenameExtension: "webm") {
      #expect(PhotoLibraryAttachment.mediaKind(for: [webm]) == .video)
    }
    if let mkv = UTType(filenameExtension: "mkv") {
      #expect(PhotoLibraryAttachment.mediaKind(for: [mkv]) == .video)
    }
  }

  @Test func doesNotMisclassifyAudioAsVideo() {
    #expect(PhotoLibraryAttachment.mediaKind(for: [.audio]) == .image)
    #expect(PhotoLibraryAttachment.mediaKind(for: [.mp3]) == .image)
  }

  // MARK: - Filename & extension normalization

  @Test func normalizesVideoFilenamesAndPreservesMeaningfulNames() {
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "IMG_0123.MOV",
        supportedContentTypes: [.quickTimeMovie],
        fallbackBaseName: "Video 1"
      ) == "IMG_0123.MOV"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "screen-recording.mp4",
        supportedContentTypes: [.mpeg4Movie],
        fallbackBaseName: "Video 1"
      ) == "screen-recording.mp4"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "clip.mkv",
        supportedContentTypes: [.movie],
        fallbackBaseName: "Video 1"
      ) == "clip.mkv"
    )
  }

  @Test func replacesSyntheticPhotosUINamesAndInfersMissingExtensions() {
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "version=1&uuid=6F9B1E4C-1234-5678-90AB-CDEF12345678&mode=compatible.mov",
        supportedContentTypes: [.quickTimeMovie],
        fallbackBaseName: "Video 2"
      ) == "Video 2.mov"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "6F9B1E4C-1234-5678-90AB-CDEF12345678.MP4",
        supportedContentTypes: [.mpeg4Movie],
        fallbackBaseName: "Video 3"
      ) == "Video 3.mp4"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "screen_capture",
        supportedContentTypes: [.mpeg4Movie],
        fallbackBaseName: "Video 1"
      ) == "screen_capture.mp4"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "screen_capture.tmp",
        supportedContentTypes: [.quickTimeMovie],
        fallbackBaseName: "Video 1"
      ) == "screen_capture.mov"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "demo.v2",
        supportedContentTypes: [.mpeg4Movie],
        fallbackBaseName: "Video 1"
      ) == "demo.v2.mp4"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "../escape/evil.mp4",
        supportedContentTypes: [.mpeg4Movie],
        fallbackBaseName: "Video 1"
      ) == "Video 1.mp4"
    )
  }

  @Test func sniffsContainerHeaderWhenContentTypeIsGenericMovie() {
    let mp4Header = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])
    let movHeader = Data([0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20])
    let webmHeader = Data([0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81])

    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "untitled",
        supportedContentTypes: [.movie],
        fallbackBaseName: "Video 1",
        headerBytes: mp4Header
      ) == "untitled.mp4"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "untitled",
        supportedContentTypes: [.movie],
        fallbackBaseName: "Video 1",
        headerBytes: movHeader
      ) == "untitled.mov"
    )
    #expect(
      PhotoLibraryAttachment.normalizedVideoFileName(
        sourceFileName: "untitled",
        supportedContentTypes: [.movie],
        fallbackBaseName: "Video 1",
        headerBytes: webmHeader
      ) == "untitled.webm"
    )
    #expect(
      PhotoLibraryAttachment.defaultVideoFileName(baseName: "Video 1", contentTypes: [.mpeg4Movie]) == "Video 1.mp4"
    )
    #expect(
      PhotoLibraryAttachment.defaultVideoFileName(baseName: "Video 1", contentTypes: [.movie]) == "Video 1.mov"
    )
  }

  // MARK: - Staging, size pre-check, symlink safety, finalization & cleanup

  @Test func stageTransferredVideoCopiesOutOfSourceAndCleansUpAtomically() throws {
    let root = makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let sourceDir = root.appending(path: "source", directoryHint: .isDirectory)
    let stagingRoot = root.appending(path: "staging", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

    let payload = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, 0xAA, 0xBB])
    let sourceURL = sourceDir.appending(path: "version=1&uuid=ABC&mode=compatible")
    try payload.write(to: sourceURL)

    let rawOutcome = PhotoLibraryAttachment.stageTransferredVideo(
      from: sourceURL,
      maxBytes: 1024,
      temporaryRoot: stagingRoot
    )
    // Simulate PhotosUI deleting the temporary file immediately after `importing` returns.
    try FileManager.default.removeItem(at: sourceURL)

    let finalized = PhotoLibraryAttachment.finalizeVideoTransfer(
      rawOutcome,
      supportedContentTypes: [.movie],
      fallbackBaseName: "Video 1"
    )

    guard case .staged(let staged) = finalized else {
      Issue.record("Expected staged video, got \(finalized)")
      return
    }
    #expect(staged.url.lastPathComponent == "Video 1.mp4")
    #expect(FileManager.default.fileExists(atPath: staged.url.path))
    #expect(try AttachmentFile.readBoundedBytes(at: staged.url, maxBytes: 1024) == payload)
    #expect(AttachmentFile.mimeType(payload, name: staged.url.lastPathComponent) == "video/mp4")

    staged.cleanup()
    #expect(!FileManager.default.fileExists(atPath: staged.directory.path))
    // Idempotent second cleanup must not fail.
    staged.cleanup()
  }

  @Test func stageTransferredVideoRejectsOversizedVideoWithoutCopying() throws {
    let root = makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let stagingRoot = root.appending(path: "staging", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

    let hugeURL = root.appending(path: "ScreenRecording.mov")
    try writeSparseFile(at: hugeURL, byteCount: ByteStreams.maxUpload + 4096)

    let rawOutcome = PhotoLibraryAttachment.stageTransferredVideo(
      from: hugeURL,
      maxBytes: ByteStreams.maxUpload,
      temporaryRoot: stagingRoot
    )
    let finalized = PhotoLibraryAttachment.finalizeVideoTransfer(
      rawOutcome,
      supportedContentTypes: [.quickTimeMovie],
      fallbackBaseName: "Video 1"
    )

    #expect(
      finalized == .tooLarge(fileName: "ScreenRecording.mov", byteCount: Int64(ByteStreams.maxUpload + 4096))
    )
    let stagingContents = try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path)
    #expect(stagingContents.isEmpty)
  }

  @Test func stageTransferredVideoResolvesSymlinksForBothSizeCheckAndCopy() throws {
    let root = makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let stagingRoot = root.appending(path: "staging", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

    // Symlink to oversized target must be rejected before copy.
    let hugeTarget = root.appending(path: "huge-target.mp4")
    try writeSparseFile(at: hugeTarget, byteCount: 2048)
    let hugeLink = root.appending(path: "huge-link.mp4")
    try FileManager.default.createSymbolicLink(at: hugeLink, withDestinationURL: hugeTarget)

    let hugeOutcome = PhotoLibraryAttachment.stageTransferredVideo(
      from: hugeLink,
      maxBytes: 1024,
      temporaryRoot: stagingRoot
    )
    #expect(hugeOutcome == .tooLarge(fileName: "huge-link.mp4", byteCount: 2048))
    #expect(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)

    // Symlink to valid target must copy actual file contents so deleting the target leaves it intact.
    let validTarget = root.appending(path: "real-clip.mov")
    let payload = Data([0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20])
    try payload.write(to: validTarget)
    let validLink = root.appending(path: "linked-clip.mov")
    try FileManager.default.createSymbolicLink(at: validLink, withDestinationURL: validTarget)

    let validOutcome = PhotoLibraryAttachment.stageTransferredVideo(
      from: validLink,
      maxBytes: 1024,
      temporaryRoot: stagingRoot
    )
    try FileManager.default.removeItem(at: validTarget)
    try FileManager.default.removeItem(at: validLink)

    guard case .staged(let staged) = validOutcome else {
      Issue.record("Expected staged copy from symlink, got \(validOutcome)")
      return
    }
    defer { staged.cleanup() }
    #expect(try Data(contentsOf: staged.url) == payload)
  }

  @Test func stageTransferredVideoRejectsEmptyAndMissingFilesCleanly() throws {
    let root = makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let stagingRoot = root.appending(path: "staging", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

    let emptyURL = root.appending(path: "empty.mp4")
    FileManager.default.createFile(atPath: emptyURL.path, contents: Data())
    #expect(
      PhotoLibraryAttachment.stageTransferredVideo(
        from: emptyURL,
        maxBytes: 1024,
        temporaryRoot: stagingRoot
      ) == .unreadable
    )

    let missingURL = root.appending(path: "does-not-exist.mov")
    let missingOutcome = PhotoLibraryAttachment.stageTransferredVideo(
      from: missingURL,
      maxBytes: 1024,
      temporaryRoot: stagingRoot
    )
    if case .failed = missingOutcome {
      // expected
    } else {
      Issue.record("Expected .failed for missing file, got \(missingOutcome)")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)
  }

  // MARK: - CoreTransferable PickedVideoTransfer end-to-end

  @Test func pickedVideoTransferLoadsValidAndOversizedVideosViaItemProvider() async throws {
    let root = makeTempRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let token = String(UUID().uuidString.prefix(8))

    // 1. Valid MP4 transferred via NSItemProvider -> PickedVideoTransfer.
    let validPayload = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, 0x01, 0x02])
    let validFile = root.appending(path: "IMG_\(token).mp4")
    try validPayload.write(to: validFile)

    let validProvider = NSItemProvider()
    validProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.mpeg4Movie.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(validFile, false, nil)
      return nil
    }

    let transferredValid = try await loadPickedVideo(from: validProvider)
    guard case .staged(let staged) = transferredValid.outcome else {
      Issue.record("Expected staged transfer, got \(transferredValid.outcome)")
      return
    }
    defer { staged.cleanup() }
    #expect(staged.url.lastPathComponent.hasPrefix("IMG_\(token)"))
    #expect(staged.url.pathExtension.lowercased() == "mp4")
    #expect(try Data(contentsOf: staged.url) == validPayload)

    // 2. Oversized MOV (> ByteStreams.maxUpload) returns `.tooLarge` instead of TransferableSupportError.
    let hugeFile = root.appending(path: "HugeClip_\(token).mov")
    try writeSparseFile(at: hugeFile, byteCount: ByteStreams.maxUpload + 1)

    let hugeProvider = NSItemProvider()
    hugeProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.quickTimeMovie.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(hugeFile, false, nil)
      return nil
    }

    let transferredHuge = try await loadPickedVideo(from: hugeProvider)
    guard case .tooLarge(let fileName, let byteCount) = transferredHuge.outcome else {
      Issue.record("Expected .tooLarge outcome, got \(transferredHuge.outcome)")
      return
    }
    #expect(fileName.hasPrefix("HugeClip_\(token)"))
    #expect((fileName as NSString).pathExtension.lowercased() == "mov")
    #expect(byteCount == Int64(ByteStreams.maxUpload + 1))
  }

  // MARK: - Helpers

  private func makeTempRoot() -> URL {
    let url = URL.temporaryDirectory.appending(
      path: "PhotoLibraryAttachmentTests-\(UUID().uuidString)",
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

  private func loadPickedVideo(from provider: NSItemProvider) async throws -> PickedVideoTransfer {
    try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadTransferable(type: PickedVideoTransfer.self) { result in
        continuation.resume(with: result)
      }
    }
  }
}
