import AVFoundation
import KettuKit
import Observation
import UniformTypeIdentifiers

/// Feeds the player a video on the host range by range: each range the player asks for is read
/// with `media.read`, a part at a time, and given up when the player cancels it, as it does when
/// it seeks away, or when the viewer closes.
nonisolated final class VideoLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
  typealias Read = @Sendable (_ offset: Int, _ length: Int) async throws -> MediaRead

  enum Event: Sendable {
    /// What the host said of the file, on the first read.
    case learned(MediaFile)
    /// 读取失败：附带结构化失败原因（网络/主机异常时为 nil）与展示文案。
    case failed(MediaFailure?, String)
  }

  /// The most one read asks for, so a seek waits for little.
  static let part = 1024 * 1024
  /// The scheme the asset's URL has, which only this loader serves.
  static let scheme = "kettu-video"

  let queue = DispatchQueue(label: "sh.kettu.video-loader")
  private let read: Read
  private let kind: MediaKind
  private let fileExtension: String
  private let events: AsyncStream<Event>.Continuation
  /// 正在执行的请求与对应任务，仅在 `queue` 上访问，确保取消时也能优雅结束未完成的 AVFoundation 请求。
  private var loads: [ObjectIdentifier: PendingLoad] = [:]

  private struct PendingLoad {
    let request: Request
    let task: Task<Void, Never>
  }

  /// A request, answered on `queue` only, which is how AVFoundation hands it over.
  private struct Request: @unchecked Sendable {
    let value: AVAssetResourceLoadingRequest
  }

  init(
    kind: MediaKind,
    fileExtension: String = "",
    read: @escaping Read,
    events: AsyncStream<Event>.Continuation
  ) {
    self.kind = kind
    self.fileExtension = fileExtension
    self.read = read
    self.events = events
  }

  /// A URL for the asset that the player resolves through this loader alone.
  static func url(name: String) -> URL {
    var components = URLComponents()
    components.scheme = scheme
    components.host = "media"
    components.path = "/" + (name.isEmpty ? "video" : name)
    return components.url ?? URL(string: "\(scheme)://media/video")!
  }

  /// 取消所有在途读取，并主动以取消错误收尾尚未完成的 AVFoundation 请求，避免播放器永久挂起。
  func cancelAll() {
    queue.async {
      let active = self.loads.values
      self.loads = [:]
      for pending in active {
        pending.task.cancel()
        let request = pending.request.value
        if !request.isCancelled && !request.isFinished {
          request.finishLoading(with: CocoaError(.userCancelled))
        }
      }
    }
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    let key = ObjectIdentifier(request)
    // 在 AVFoundation 代理队列上同步提取范围规格，避免并发 Task 跨线程访问请求对象。
    let spec = VideoRangeRequest.make(
      requestedOffset: request.dataRequest?.requestedOffset,
      requestedLength: request.dataRequest?.requestedLength,
      requestsAllDataToEnd: request.dataRequest?.requestsAllDataToEndOfResource ?? false,
      wantsInformation: request.contentInformationRequest != nil)
    let boxed = Request(value: request)
    let task = Task {
      await self.load(boxed, spec: spec)
      self.queue.async { self.loads[key] = nil }
    }
    loads[key] = PendingLoad(request: boxed, task: task)
    return true
  }

  func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
    loads.removeValue(forKey: ObjectIdentifier(request))?.task.cancel()
  }

  /// 按分片应答单次资源请求：先用首次响应补齐内容元信息，再按 1 MiB 块流式回传字节直至满足范围。
  private func load(_ pending: Request, spec: VideoRangeRequest) async {
    var offset = spec.offset
    var informed = !spec.wantsInformation
    do {
      while let length = spec.nextChunkLength(at: offset, informed: informed, partSize: Self.part) {
        if Task.isCancelled { return }
        let answer = try await read(offset, length)
        if Task.isCancelled { return }
        guard case .granted(let media, _, let got, let bytes) = answer else {
          let failure = MediaFailure(answer, kind: kind) ?? .unsupported
          events.yield(.failed(failure, failure.localizedDescription))
          return finish(pending, error: failure)
        }
        if !informed {
          informed = true
          events.yield(.learned(media))
          let contentType = Self.contentType(mimeType: media.mimeType, fileExtension: fileExtension)
          let size = media.size
          queue.async {
            let request = pending.value
            guard let information = request.contentInformationRequest, !request.isCancelled else { return }
            information.contentType = contentType
            information.contentLength = Int64(size)
            information.isByteRangeAccessSupported = true
          }
        }
        if !spec.hasDataRequest { break }
        if !bytes.isEmpty {
          queue.async {
            guard !pending.value.isCancelled else { return }
            pending.value.dataRequest?.respond(with: bytes)
          }
        }
        offset += got
        if got == 0 || offset >= media.size || (spec.end.map { offset >= $0 } ?? false) { break }
      }
      if Task.isCancelled { return }
      finish(pending, error: nil)
    } catch is CancellationError {
      // 播放器放弃了该请求，或查看器已关闭/切页。
    } catch {
      guard !Task.isCancelled else { return }
      events.yield(.failed(nil, error.localizedDescription))
      finish(pending, error: error)
    }
  }

  /// 优先用主机嗅探出的 MIME 解析 UTType，失败时回退到文件扩展名。
  private static func contentType(mimeType: String, fileExtension: String) -> String? {
    if let identifier = UTType(mimeType: mimeType)?.identifier { return identifier }
    guard !fileExtension.isEmpty else { return nil }
    return UTType(filenameExtension: fileExtension)?.identifier
  }

  private func finish(_ pending: Request, error: (any Error)?) {
    queue.async {
      let request = pending.value
      guard !request.isCancelled, !request.isFinished else { return }
      if let error { request.finishLoading(with: error) } else { request.finishLoading() }
    }
  }
}

/// A video in the viewer: its player, fed by a loader, and why it does not play when it does not.
@Observable
final class VideoModel {
  /// 视频加载或播放失败的结构化信息，用于在界面展示错误文案并决定是否提供重试入口。
  struct Failure: Equatable {
    let kind: MediaFailure?
    let message: String

    /// 除明确的权限拒绝或非媒体类型外，其余失败（缺失、传输抖动、解码异常）均允许用户重试。
    var retries: Bool { kind?.retries ?? true }
  }

  let player: AVPlayer
  private(set) var failure: Failure?
  /// The whole file's bytes, once the first read says.
  private(set) var size: Int?
  @ObservationIgnored private let loader: VideoLoader
  @ObservationIgnored private var listening: [Task<Void, Never>] = []

  init(item: MediaItem, client: HostClient, resumeAt: CMTime? = nil) {
    let source = item.source
    // 使用带候选路径缓存的分片读取器，首次回退匹配编码/未编码路径后，后续分片直接命中缓存路径。
    let reader: MediaRangeReader? =
      if case .file(let projectPath, let path, let sessionId) = source {
        MediaRangeReader(client: client, projectPath: projectPath, path: path, sessionId: sessionId)
      } else {
        nil
      }
    let read: VideoLoader.Read = { offset, length in
      guard let reader else { return .notMedia }
      return try await reader.read(offset: offset, length: length)
    }
    let fileExtension = (item.name as NSString).pathExtension.lowercased()
    let (events, continuation) = AsyncStream<VideoLoader.Event>.makeStream()
    loader = VideoLoader(kind: item.kind, fileExtension: fileExtension, read: read, events: continuation)
    let asset: AVURLAsset
    var carriedSize: Int?
    if case .carried(let key) = source {
      // The thread holds the whole clip, so the player reads it from a file of its own.
      asset = AVURLAsset(url: CarriedBytes.file(key, name: item.name) ?? VideoLoader.url(name: item.name))
      carriedSize = CarriedBytes.data(key)?.count
    } else {
      asset = AVURLAsset(url: VideoLoader.url(name: item.name))
      asset.resourceLoader.setDelegate(loader, queue: loader.queue)
    }
    let playerItem = AVPlayerItem(asset: asset)
    player = AVPlayer(playerItem: playerItem)
    if let resumeAt, resumeAt.isNumeric, resumeAt.seconds > 0 {
      player.seek(to: resumeAt, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    size = carriedSize
    listening.append(
      Task { [weak self] in
        for await event in events {
          switch event {
          case .learned(let media): self?.size = media.size
          case .failed(let kind, let message):
            self?.failure = Failure(kind: kind, message: message)
          }
        }
      })
    listening.append(
      Task { [weak self, playerItem] in
        for await status in playerItem.publisher(for: \.status).values where status == .failed {
          guard let self, self.failure == nil else { continue }
          self.failure = Failure(kind: nil, message: String(localized: "This video can't be played here."))
        }
      })
  }

  /// 仅暂停播放，不中断挂起中的资源请求；离开页面时由 `stop()` 统一停止并回收流。
  func pause() {
    player.pause()
  }

  func stop() {
    player.pause()
    loader.cancelAll()
    listening.forEach { $0.cancel() }
    listening = []
    player.replaceCurrentItem(with: nil)
  }
}
