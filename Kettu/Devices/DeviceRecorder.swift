import AVFoundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

/// Records a device's screen as the phone shows it: each decoded frame is encoded again into an
/// H.264 movie at the time it arrived, since the host records nothing itself. Used on the
/// decoder's queue only.
nonisolated final class DeviceRecorder: @unchecked Sendable {
  enum Failure: LocalizedError {
    case noFrames
    case writer(String)

    var errorDescription: String? {
      switch self {
      case .noFrames: String(localized: "Nothing was recorded: the screen sent no picture.")
      case .writer(let message): message
      }
    }
  }

  let url: URL
  private var writer: AVAssetWriter?
  private var input: AVAssetWriterInput?
  private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var failure: Failure?

  init() {
    url = FileManager.default.temporaryDirectory.appendingPathComponent("Kettu recording \(UUID().uuidString).mp4")
  }

  func append(_ image: CVImageBuffer) {
    guard failure == nil else { return }
    let now = CMClockGetTime(CMClockGetHostTimeClock())
    if writer == nil {
      do {
        try start(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image), at: now)
      } catch {
        failure = .writer(error.localizedDescription)
        return
      }
    }
    // A frame the encoder has no room for is dropped; the next one shows what changed.
    guard let input, input.isReadyForMoreMediaData, let adaptor else { return }
    adaptor.append(image, withPresentationTime: now)
  }

  private func start(width: Int, height: Int, at time: CMTime) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width & ~1, AVVideoHeightKey: height & ~1,
      ])
    input.expectsMediaDataInRealTime = true
    guard writer.canAdd(input) else { throw Failure.writer(String(localized: "The recording couldn't start.")) }
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    guard writer.startWriting() else {
      throw Failure.writer(writer.error?.localizedDescription ?? String(localized: "The recording couldn't start."))
    }
    writer.startSession(atSourceTime: time)
    self.writer = writer
    self.input = input
    self.adaptor = adaptor
  }

  /// Ends the movie at this moment, so a screen that stayed still counts, and gives its file.
  func finish(_ done: @escaping @Sendable (Result<URL, Failure>) -> Void) {
    if let failure { return done(.failure(failure)) }
    guard let writer, let input else { return done(.failure(.noFrames)) }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
    let url = url
    writer.finishWriting {
      if writer.status == .completed {
        done(.success(url))
      } else {
        done(
          .failure(.writer(writer.error?.localizedDescription ?? String(localized: "The recording couldn't be saved.")))
        )
      }
    }
  }
}

/// Saves pictures, device screenshots, and recordings into Photos, asking only to add.
///
/// Must remain `nonisolated`: the app builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, and
/// `PHPhotoLibrary.performChanges(_:)` invokes its change block on PhotoKit's private background
/// queue. An implicitly `@MainActor`-isolated closure traps in `swift_task_reportUnexpectedExecutor`
/// and crashes immediately when saving.
nonisolated enum PhotoSaver {
  enum Failure: LocalizedError {
    case denied

    var errorDescription: String? {
      String(localized: "Tutti can't add to Photos. Allow it in Settings › Apps › Tutti › Photos.")
    }
  }

  /// Image formats that Photos ingests losslessly as raw photo resources.
  private static let nativePhotoTypes: Set<String> = [
    UTType.jpeg.identifier,
    UTType.png.identifier,
    UTType.heic.identifier,
    UTType.heif.identifier,
    UTType.gif.identifier,
    UTType.tiff.identifier,
    UTType.bmp.identifier,
  ]

  static func save(image: UIImage) async throws {
    try await allowed()
    try await PHPhotoLibrary.shared().performChanges {
      PHAssetCreationRequest.creationRequestForAsset(from: image)
    }
  }

  /// Saves raw picture bytes losslessly when Photos supports the format natively (preserving
  /// original encoding, alpha, and GIF animation), falling back to the rendered `UIImage`
  /// for SVG, WebP, or any format Photos declines to ingest directly.
  static func save(imageData: Data, fallback: UIImage, filename: String) async throws {
    try await allowed()
    if let typeIdentifier = rawPhotoTypeIdentifier(imageData) {
      let cleanName = sanitizedFilename(filename)
      do {
        try await PHPhotoLibrary.shared().performChanges {
          let options = PHAssetResourceCreationOptions()
          options.uniformTypeIdentifier = typeIdentifier
          if let cleanName { options.originalFilename = cleanName }
          let request = PHAssetCreationRequest.forAsset()
          request.addResource(with: .photo, data: imageData, options: options)
        }
        return
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // Fall through to rendered UIImage if Photos declines the raw bytes.
      }
    }
    try await PHPhotoLibrary.shared().performChanges {
      PHAssetCreationRequest.creationRequestForAsset(from: fallback)
    }
  }

  private static func rawPhotoTypeIdentifier(_ data: Data) -> String? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let typeIdentifier = CGImageSourceGetType(source) as String?,
      nativePhotoTypes.contains(typeIdentifier)
    else { return nil }
    return typeIdentifier
  }

  private static func sanitizedFilename(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let leaf = (trimmed as NSString).lastPathComponent
    guard !leaf.isEmpty, leaf != ".", leaf != "..", leaf != "/" else { return nil }
    return leaf
  }

  /// Saves the movie and deletes its file.
  static func save(video url: URL) async throws {
    defer { try? FileManager.default.removeItem(at: url) }
    try await allowed()
    try await PHPhotoLibrary.shared().performChanges {
      _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
    }
  }

  private static func allowed() async throws {
    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    guard status == .authorized || status == .limited else { throw Failure.denied }
  }
}
