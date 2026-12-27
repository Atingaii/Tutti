import AVKit
import KettuKit
import QuartzCore
import SwiftUI
import Synchronization
import UIKit

/// The viewer's colors: dark in both themes, since pictures read best on dark, as the desktop's
/// viewer scrim is.
enum ViewerPalette {
  static let background = Color.black
  static let text = Color(hex: 0xEAEAEA)
  static let secondary = Color(hex: 0x979797)
}

/// Loading state for one picture inside `MediaViewer`.
private enum MediaPictureState {
  case loading
  case ready(LoadedPicture, file: URL)
  case failed(MediaFailure?, String)
}

/// Pictures and videos full screen, a conversation's or a folder's: swipe through them, pinch or
/// double-tap a picture to zoom, play a video and seek it, share a picture, or show a project's
/// file in Files.
struct MediaViewer: View {
  let host: HostModel
  let items: [MediaItem]
  /// Shows a project's file in the Files sheet, closing the viewer; nil where there is none.
  let showInFiles: ((String) -> Void)?
  /// Keeps the initially tapped item visible even when missing so the viewer can explain the error.
  private let initialSource: MediaItem.Source?
  /// Tracks the selected page by `MediaItem.Source` so pruning earlier unavailable entries never jumps pages.
  @State private var current: MediaItem.Source?
  /// Conversation file entries confirmed missing, forbidden, or non-media by background probing.
  @State private var gone: Set<MediaItem.Source> = []
  /// Whether background availability probing has finished (or had nothing to probe).
  @State private var probeFinished = false
  @State private var pictures: [MediaItem.Source: MediaPictureState] = [:]
  @State private var pictureTasks: [MediaItem.Source: PictureLoadTask] = [:]
  @State private var videos: [MediaItem.Source: VideoModel] = [:]
  /// Playback positions remembered when swiping away from a video and restored on return.
  @State private var videoTimes: [MediaItem.Source: CMTime] = [:]
  /// Temporary folders written for sharing, removed when the viewer closes.
  @State private var tempFolders: [URL] = []
  /// The screen's safe area and the bars' heights, so media sits between the bars and controls stay clear.
  @State private var safeArea = EdgeInsets()
  @State private var topBarHeight: CGFloat = 0
  @State private var bottomBarHeight: CGFloat = 0
  @State private var zoom: ZoomCommand?
  /// Token unlocking landscape rotation while a video is active (`ios#76`).
  @State private var orientationToken = UUID()
  @State private var landscapeUnlocked = false
  @State private var downloadingVideo = false
  @State private var videoDownloadProgress: Double?
  @State private var sharedVideo: SharedFileItem?
  @State private var videoExportError: String?
  @State private var savingPicture: MediaItem.Source?
  @State private var savedPicture: MediaItem.Source?
  @State private var savedResetTask: Task<Void, Never>?
  @State private var photoToast: MarketToast?
  @State private var photoPermissionDenied = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  /// True when the viewer is on a compact portrait-locked phone that benefits from a manual
  /// rotation override button (hidden on iPad and unfolded iPhone Duo where rotation is free).
  private var showsRotationButton: Bool {
    UIDevice.current.userInterfaceIdiom == .phone
      && !(horizontalSizeClass == .regular && verticalSizeClass == .regular)
  }

  init(host: HostModel, items: [MediaItem], start: Int, showInFiles: ((String) -> Void)? = nil) {
    self.host = host
    self.items = items
    self.showInFiles = showInFiles
    let initial = items.indices.contains(start) ? items[start].source : items.first?.source
    self.initialSource = initial
    _current = State(initialValue: initial)
  }

  /// Currently browsable items, hiding non-current conversation entries confirmed unavailable.
  private var visibleItems: [MediaItem] {
    MediaViewerOrder.visibleItems(
      from: items, id: \.source, initial: initialSource, current: current, gone: gone)
  }

  private var currentIndex: Int {
    guard let current else { return 0 }
    return visibleItems.firstIndex { $0.source == current } ?? 0
  }

  private var item: MediaItem? {
    guard let current else { return visibleItems.first }
    return visibleItems.first { $0.source == current } ?? visibleItems.first
  }

  private var pageInsets: UIEdgeInsets {
    UIEdgeInsets(
      top: safeArea.top + topBarHeight + 8,
      left: safeArea.leading,
      bottom: safeArea.bottom + bottomBarHeight,
      right: safeArea.trailing)
  }

  var body: some View {
    let shown = visibleItems
    ZStack {
      ViewerPalette.background.ignoresSafeArea()
      MediaPager(
        items: shown,
        current: current,
        pictures: pictures,
        videos: videos,
        insets: pageInsets,
        zoomCommand: zoom,
        reduceMotion: reduceMotion,
        onSelect: { selected in
          if current != selected {
            current = selected
          }
        },
        onReveal: { revealed in
          ensurePictureLoaded(revealed)
        },
        onRetryPicture: { failedItem in
          retryPicture(failedItem)
        },
        onRetryVideo: { failedItem in
          retryVideo(failedItem)
        }
      )
      .ignoresSafeArea()
    }
    .overlay(alignment: .top) {
      topBar.onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: { next in
        if abs(topBarHeight - next) > 0.5 {
          topBarHeight = next
        }
      }
    }
    .overlay(alignment: .bottom) {
      VStack(spacing: 10) {
        if let photoToast {
          MarketToastView(toast: photoToast) { self.photoToast = nil }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
        bottomBar(shown: shown).onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: { next in
          if abs(bottomBarHeight - next) > 0.5 {
            bottomBarHeight = next
          }
        }
      }
      .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: photoToast?.id)
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .onGeometryChange(for: EdgeInsets.self) {
      $0.safeAreaInsets
    } action: { next in
      if abs(safeArea.top - next.top) > 0.5 || abs(safeArea.bottom - next.bottom) > 0.5
        || abs(safeArea.leading - next.leading) > 0.5 || abs(safeArea.trailing - next.trailing) > 0.5
      {
        safeArea = next
      }
    }
    .environment(\.colorScheme, .dark)
    .kettuVerticalBarDisabled()
    .task {
      await probeConversationFiles()
    }
    // Activate only the current video and schedule current/neighbor picture loads.
    .onChange(of: current, initial: true) {
      syncActiveVideo()
      syncOrientationLock()
      preloadAdjacentIfNeeded()
      pruneDistantPictures()
    }
    .onChange(of: gone) {
      preloadAdjacentIfNeeded()
      pruneDistantPictures()
    }
    .sheet(item: $sharedVideo) { file in
      ActivityShareSheet(url: file.url)
    }
    .failureAlert($videoExportError)
    .photosPermissionAlert($photoPermissionDenied)
    .onDisappear {
      savedResetTask?.cancel()
      savedResetTask = nil
      if landscapeUnlocked {
        OrientationLock.disallowLandscape(orientationToken)
        landscapeUnlocked = false
      }
      pictureTasks.values.forEach { $0.task.cancel() }
      pictureTasks = [:]
      videos.values.forEach { $0.stop() }
      videos = [:]
      videoTimes = [:]
      let folders = tempFolders
      tempFolders = []
      if !folders.isEmpty {
        Task.detached(priority: .utility) {
          for folder in folders { try? FileManager.default.removeItem(at: folder) }
        }
      }
    }
  }

  private var topBar: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        if let item {
          Text(item.name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ViewerPalette.text)
            .lineLimit(1)
            .truncationMode(.middle)
          if let details = details(item) {
            Text(verbatim: details)
              .font(.system(size: 12.5).monospacedDigit())
              .foregroundStyle(ViewerPalette.secondary)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let item, item.kind == .video {
        if showsRotationButton {
          Button {
            OrientationLock.toggleOrientation()
          } label: {
            Image(icon: .screenRotate).font(Typography.icon(20)).frame(width: 40, height: 40)
          }
          .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
          .accessibilityLabel("Rotate screen")
        }
        Button {
          Task { await exportCurrentVideo(item) }
        } label: {
          Group {
            if downloadingVideo {
              if let progress = videoDownloadProgress {
                Text("\(Int(progress * 100))%")
                  .font(.system(size: 11, weight: .semibold).monospacedDigit())
              } else {
                ProgressView().tint(ViewerPalette.text)
              }
            } else {
              Image(icon: .download).font(Typography.icon(20))
            }
          }
          .frame(width: 40, height: 40)
        }
        .disabled(downloadingVideo)
        .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
        .accessibilityLabel("Save or share video")
      } else if let item, case .ready(let picture, let file) = pictures[item.source] {
        let isSaving = savingPicture == item.source
        let isSaved = savedPicture == item.source
        Button {
          Task { await saveCurrentPicture(picture, item: item) }
        } label: {
          Group {
            if isSaving {
              ProgressView().tint(ViewerPalette.text)
            } else if isSaved {
              Image(icon: .check)
                .font(Typography.icon(20, .semibold))
                .foregroundStyle(Palette.online)
            } else {
              Image(icon: .download).font(Typography.icon(20))
            }
          }
          .frame(width: 40, height: 40)
        }
        .disabled(savingPicture != nil)
        .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
        .accessibilityLabel(isSaved ? Text("Saved to Photos") : Text("Save to Photos"))
        ShareLink(item: file) {
          Image(icon: .share).font(Typography.icon(20)).frame(width: 40, height: 40)
        }
        .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
        .accessibilityLabel("Share")
      }
      Button {
        dismiss()
      } label: {
        Image(icon: .close).font(Typography.icon(20)).frame(width: 40, height: 40)
      }
      .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
      .accessibilityLabel("Close")
    }
    .foregroundStyle(ViewerPalette.text)
    .padding(.leading, 20)
    .padding(.trailing, 12)
    .padding(.top, 6)
    .kettuClearsWindowControls()
  }

  /// Show in Files for a project's picture, then one strip: the previous and next item with the
  /// count, and a picture's zoom.
  private func bottomBar(shown: [MediaItem]) -> some View {
    let index = currentIndex
    return VStack(spacing: 10) {
      if let showInFiles, let path = item?.projectFile {
        Button {
          showInFiles(path)
        } label: {
          HStack(spacing: 6) {
            Image(icon: .folder).font(Typography.icon(16)).accessibilityHidden(true)
            Text("Show in Files").font(.callout.weight(.medium))
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 40)
        }
        .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
        .foregroundStyle(ViewerPalette.text)
      }
      let picture = item.map { if case .ready = pictures[$0.source] { true } else { false } } ?? false
      if shown.count > 1 || picture {
        HStack(spacing: 2) {
          if shown.count > 1 {
            stripButton(.chevronLeft, Text("Previous")) {
              if index > 0 { current = shown[index - 1].source }
            }
            .disabled(index == 0)
            Text(verbatim: "\(index + 1) / \(shown.count)")
              .font(.system(size: 13, weight: .medium).monospacedDigit())
              .frame(minWidth: 44)
              .accessibilityLabel(Text("\(index + 1) of \(shown.count)"))
            stripButton(.chevronRight, Text("Next")) {
              if index + 1 < shown.count { current = shown[index + 1].source }
            }
            .disabled(index >= shown.count - 1)
          }
          if shown.count > 1 && picture {
            Rectangle().fill(.white.opacity(0.2)).frame(width: 0.5, height: 20).padding(.horizontal, 6)
          }
          if picture {
            stripButton(.zoomOut, Text("Zoom out")) { zoom = ZoomCommand(action: .zoomOut) }
            Button {
              zoom = ZoomCommand(action: .fit)
            } label: {
              Text("Fit").font(.system(size: 13, weight: .medium)).frame(minWidth: 44, minHeight: 40)
            }
            .buttonStyle(.plain)
            stripButton(.zoomIn, Text("Zoom in")) { zoom = ZoomCommand(action: .zoomIn) }
          }
        }
        .foregroundStyle(ViewerPalette.text)
        .padding(.horizontal, 6)
        .kettuGlass(in: Capsule(), fallback: .darkOverlay)
      }
    }
    .padding(.bottom, 12)
  }

  private func stripButton(_ icon: ImageResource, _ label: Text, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon).font(Typography.icon(19)).frame(width: 40, height: 40).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  /// "1280 × 800 · 214 KB" for a picture, the size for a video.
  private func details(_ item: MediaItem) -> String? {
    if item.kind == .video { return videos[item.source]?.size.map(FilePreview.bytes) }
    guard case .ready(let picture, _) = pictures[item.source] else { return nil }
    let image = picture.image
    let width = picture.media?.width ?? Int(image.size.width * image.scale)
    let height = picture.media?.height ?? Int(image.size.height * image.scale)
    return "\(width) × \(height) · \(FilePreview.bytes(picture.media?.size ?? picture.data.count))"
  }

  /// Keeps only the active video streaming, saving playback time when swiping away.
  private func syncActiveVideo() {
    let activeSource = item?.source
    for (source, video) in Array(videos) where source != activeSource {
      let time = video.player.currentTime()
      if time.isNumeric && time.seconds > 0 { videoTimes[source] = time }
      video.stop()
      videos.removeValue(forKey: source)
    }
    guard let active = item, active.kind == .video, videos[active.source] == nil else { return }
    videos[active.source] = VideoModel(item: active, client: host.client, resumeAt: videoTimes[active.source])
  }

  /// Unlocks landscape orientation on iPhone whenever a video is in view (`ios#76`).
  private func syncOrientationLock() {
    let wantsLandscape = item?.kind == .video
    if wantsLandscape && !landscapeUnlocked {
      OrientationLock.allowLandscape(orientationToken)
      landscapeUnlocked = true
    } else if !wantsLandscape && landscapeUnlocked {
      OrientationLock.disallowLandscape(orientationToken)
      landscapeUnlocked = false
    }
  }

  /// Downloads the active video to a temp file via `file.read` (falling back to `media.read`) and
  /// opens the iOS share sheet so users can Save Video to Photos or Save to Files (`ios#76`).
  private func exportCurrentVideo(_ media: MediaItem) async {
    downloadingVideo = true
    videoDownloadProgress = 0
    defer {
      downloadingVideo = false
      videoDownloadProgress = nil
    }
    do {
      let fileURL: URL
      switch media.source {
      case .file(let projectPath, let path, let sessionId):
        if let downloaded = try? await host.client.downloadFileToTemp(
          path: path,
          projectPath: projectPath,
          onProgress: { received, total in
            guard total > 0 else { return }
            let ratio = min(1, Double(received) / Double(total))
            Task { @MainActor in self.videoDownloadProgress = ratio }
          }
        ) {
          fileURL = downloaded.url
        } else {
          // Fallback to `media.read` for hosts prior to `file.read`.
          let first = try await host.client.readMediaResolvingFallback(
            projectPath: projectPath, path: path, sessionId: sessionId, offset: 0, length: 2 * 1024 * 1024)
          guard case .granted(let info, _, _, let firstBytes) = first.read else {
            throw HostRequestError(code: "unavailable", message: String(localized: "Couldn't download this video."))
          }
          let resolvedPath = first.resolvedPath ?? path
          let folder = FileManager.default.temporaryDirectory.appending(
            path: "kettu-vid-\(UUID().uuidString)", directoryHint: .isDirectory)
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
          let url = folder.appending(path: media.name)
          FileManager.default.createFile(atPath: url.path, contents: nil)
          let handle = try FileHandle(forWritingTo: url)
          defer { try? handle.close() }
          if !firstBytes.isEmpty { try handle.write(contentsOf: firstBytes) }
          var received = firstBytes.count
          while received < info.size {
            try Task.checkCancellation()
            let next = try await host.client.readMedia(
              projectPath: projectPath, path: resolvedPath, sessionId: sessionId,
              offset: received, length: 2 * 1024 * 1024)
            guard case .granted(_, _, let got, let bytes) = next, got > 0 else { break }
            try handle.write(contentsOf: bytes)
            received += got
            if info.size > 0 { videoDownloadProgress = min(1, Double(received) / Double(info.size)) }
          }
          fileURL = url
        }
      case .blob(let sessionId, let hash):
        let blob = try await host.client.blob(sessionId, hash: hash)
        fileURL = try TemporaryFiles.write(blob.bytes, name: media.name)
      case .carried(let key):
        guard let bytes = await CarriedBytes.dataAsync(key) else {
          throw MediaFailure.unreadable
        }
        fileURL = try TemporaryFiles.write(bytes, name: media.name)
      }
      tempFolders.append(fileURL.deletingLastPathComponent())
      sharedVideo = SharedFileItem(url: fileURL, name: media.name)
    } catch is CancellationError {
    } catch {
      videoExportError = error.localizedDescription
    }
  }

  /// Saves the loaded picture directly to Photos and displays brief button and toast feedback.
  private func saveCurrentPicture(_ picture: LoadedPicture, item: MediaItem) async {
    guard savingPicture == nil else { return }
    savingPicture = item.source
    defer { savingPicture = nil }
    do {
      try await PhotoSaver.save(imageData: picture.data, fallback: picture.image, filename: item.name)
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      savedPicture = item.source
      photoToast = MarketToast(text: String(localized: "Saved to Photos"), ok: true)
      savedResetTask?.cancel()
      let source = item.source
      savedResetTask = Task {
        try? await Task.sleep(for: .seconds(1.8))
        guard !Task.isCancelled else { return }
        if savedPicture == source { savedPicture = nil }
      }
    } catch is CancellationError {
    } catch PhotoSaver.Failure.denied {
      photoPermissionDenied = true
    } catch {
      videoExportError = error.localizedDescription
    }
  }

  /// Retries a failed video by clearing cached availability and rebuilding its player.
  private func retryVideo(_ item: MediaItem) {
    MediaLoading.invalidateAvailability(for: item, host: host)
    videos.removeValue(forKey: item.source)?.stop()
    videos[item.source] = VideoModel(item: item, client: host.client, resumeAt: videoTimes[item.source])
  }

  /// Retries a failed picture by clearing cached bytes/availability and starting a fresh load.
  private func retryPicture(_ item: MediaItem) {
    MediaLoading.invalidateItem(item, host: host)
    pictureTasks.removeValue(forKey: item.source)?.task.cancel()
    pictures[item.source] = nil
    ensurePictureLoaded(item, forceRevalidate: true)
  }

  /// Loads the current picture unconditionally and preloads confirmed adjacent pictures.
  private func preloadAdjacentIfNeeded() {
    let shown = visibleItems
    guard let active = item else { return }
    ensurePictureLoaded(active)
    guard let range = MediaViewerOrder.windowRange(count: shown.count, center: currentIndex, radius: 1) else {
      return
    }
    for index in range {
      let entry = shown[index]
      guard entry.source != active.source, entry.kind != .video else { continue }
      let isSessionFile: Bool =
        if case .file(_, _, _?) = entry.source { true } else { false }
      let cached = MediaLoading.cachedAvailability(for: entry, host: host)
      guard
        MediaViewerOrder.shouldPreloadNeighbor(
          isSessionFile: isSessionFile, cachedAvailability: cached, probeFinished: probeFinished)
      else { continue }
      ensurePictureLoaded(entry)
    }
  }

  private struct PictureLoadTask {
    let token: UUID
    let task: Task<Void, Never>
  }

  private func ensurePictureLoaded(_ item: MediaItem, forceRevalidate: Bool = false) {
    guard item.kind != .video else { return }
    switch pictures[item.source] {
    case .ready, .loading: return
    default: break
    }
    guard pictureTasks[item.source] == nil else { return }
    let token = UUID()
    let task = Task {
      await loadPicture(item, forceRevalidate: forceRevalidate)
      if pictureTasks[item.source]?.token == token {
        pictureTasks.removeValue(forKey: item.source)
      }
    }
    pictureTasks[item.source] = PictureLoadTask(token: token, task: task)
  }

  /// Releases decoded bitmaps and cancels pending fetches far from the active page.
  private func pruneDistantPictures() {
    let shown = visibleItems
    guard let range = MediaViewerOrder.windowRange(count: shown.count, center: currentIndex, radius: 3) else {
      return
    }
    let keepPicture = Set(range.map { shown[$0].source })
    for source in Array(pictures.keys) where !keepPicture.contains(source) {
      pictures.removeValue(forKey: source)
    }
    for source in Array(pictureTasks.keys) where !keepPicture.contains(source) {
      pictureTasks.removeValue(forKey: source)?.task.cancel()
    }
  }

  /// Value-type probe target passed across concurrency boundaries under strict Swift 6 checking.
  private struct ProbeTarget: Sendable {
    let index: Int
    let projectPath: String
    let path: String
    let sessionId: String
    let observedEpoch: UInt64
  }

  /// Batches newly discovered unavailable sources so background probing does not churn viewer state
  /// on every individual response.
  private final class ProbeBatcher {
    private static let flushInterval: Duration = .milliseconds(180)
    private var pending: Set<MediaItem.Source> = []
    private var lastFlush: ContinuousClock.Instant = .now

    func recordGone(_ source: MediaItem.Source) -> Set<MediaItem.Source>? {
      pending.insert(source)
      guard lastFlush.duration(to: .now) >= Self.flushInterval else { return nil }
      return drain()
    }

    func drain() -> Set<MediaItem.Source>? {
      guard !pending.isEmpty else { return nil }
      let flushed = pending
      pending.removeAll(keepingCapacity: true)
      lastFlush = .now
      return flushed
    }
  }

  /// Probes other conversation file entries nearest-first with `length = 0` (up to 4 concurrent)
  /// to silently prune deleted temp files and non-existent text mentions.
  private func probeConversationFiles() async {
    guard items.count > 1 else {
      probeFinished = true
      return
    }
    let startIndex = initialSource.flatMap { source in items.firstIndex { $0.source == source } } ?? 0
    let ordered = MediaViewerOrder.probeOrder(in: items, around: startIndex)
    var cachedGone: Set<MediaItem.Source> = []
    var toProbe: [ProbeTarget] = []
    for (orderedIndex, entry) in ordered.enumerated() {
      guard case .file(let projectPath, let path, let sessionId?) = entry.source else { continue }
      if let cached = MediaLoading.cachedAvailability(for: entry, host: host) {
        if cached == .gone {
          cachedGone.insert(entry.source)
          continue
        }
        if !MediaLoading.needsRevalidation(entry, host: host) {
          continue
        }
      }
      toProbe.append(
        ProbeTarget(
          index: orderedIndex,
          projectPath: projectPath,
          path: path,
          sessionId: sessionId,
          observedEpoch: MediaLoading.currentEpoch(for: entry, host: host)))
    }
    if !cachedGone.isEmpty {
      gone.formUnion(cachedGone)
    }
    guard !toProbe.isEmpty else {
      probeFinished = true
      preloadAdjacentIfNeeded()
      return
    }
    let client = host.client
    let batcher = ProbeBatcher()
    let probeReads = Mutex<[Int: MediaRead]>([:])
    await MediaViewerOrder.probeAvailability(
      items: toProbe,
      maxConcurrency: 4,
      probe: { target in
        do {
          let read = try await client.readMediaWithFallback(
            projectPath: target.projectPath, path: target.path, sessionId: target.sessionId, length: 0)
          probeReads.withLock { $0[target.index] = read }
          return MediaAvailability(read)
        } catch {
          return .unknown
        }
      },
      onResult: { target, availability in
        let read = probeReads.withLock { $0.removeValue(forKey: target.index) }
        await MainActor.run {
          let entry = ordered[target.index]
          if let read {
            MediaLoading.recordProbe(read, for: entry, host: host, observedEpoch: target.observedEpoch)
          } else {
            MediaLoading.recordAvailability(availability, for: entry, host: host)
          }
          if availability == .gone {
            if let batch = batcher.recordGone(entry.source) {
              gone.formUnion(batch)
            }
          } else if availability == .available {
            preloadAdjacentIfNeeded()
          }
        }
      })
    guard !Task.isCancelled else { return }
    if let remaining = batcher.drain() {
      gone.formUnion(remaining)
    }
    probeFinished = true
    preloadAdjacentIfNeeded()
  }

  private func loadPicture(_ item: MediaItem, forceRevalidate: Bool = false) async {
    switch pictures[item.source] {
    case .ready, .loading: return
    default: break
    }
    pictures[item.source] = .loading
    do {
      let policy: MediaRevalidationPolicy = (forceRevalidate || item.source == initialSource) ? .force : .standard
      let picture = try await MediaLoading.picture(item, host: host, revalidation: policy)
      // Write the shareable temporary file off the main thread so large images never stall UI.
      let file = try await MediaLoading.shareableAsync(picture, name: item.name)
      guard !Task.isCancelled else {
        let folder = file.deletingLastPathComponent()
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
        return
      }
      tempFolders.append(file.deletingLastPathComponent())
      pictures[item.source] = .ready(picture, file: file)
    } catch is CancellationError {
      if case .loading = pictures[item.source] {
        pictures[item.source] = nil
      }
    } catch {
      pictures[item.source] = .failed(error as? MediaFailure, error.localizedDescription)
    }
  }
}

// MARK: - Native Pager

/// UIKit paging container for `MediaViewer`. Unlike SwiftUI's paged `TabView`, pruning off-screen
/// entries or updating sibling picture states never crossfades or recreates the active
/// `ZoomingScrollView`, preserving active zoom and pan without flicker.
private struct MediaPager: UIViewControllerRepresentable {
  let items: [MediaItem]
  let current: MediaItem.Source?
  let pictures: [MediaItem.Source: MediaPictureState]
  let videos: [MediaItem.Source: VideoModel]
  let insets: UIEdgeInsets
  let zoomCommand: ZoomCommand?
  let reduceMotion: Bool
  let onSelect: (MediaItem.Source) -> Void
  let onReveal: (MediaItem) -> Void
  let onRetryPicture: (MediaItem) -> Void
  let onRetryVideo: (MediaItem) -> Void

  func makeUIViewController(context: Context) -> MediaPagerViewController {
    MediaPagerViewController()
  }

  func updateUIViewController(_ controller: MediaPagerViewController, context: Context) {
    controller.onSelect = onSelect
    controller.onReveal = onReveal
    controller.onRetryPicture = onRetryPicture
    controller.onRetryVideo = onRetryVideo
    controller.apply(
      items: items,
      current: current,
      pictures: pictures,
      videos: videos,
      insets: insets,
      zoomCommand: zoomCommand,
      reduceMotion: reduceMotion)
  }
}

/// Horizontal paging scroll view that yields vertical drags to the system zoom-dismiss gesture.
private final class HorizontalPagingScrollView: UIScrollView {
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === panGestureRecognizer {
      let velocity = panGestureRecognizer.velocity(in: self)
      if abs(velocity.y) > abs(velocity.x) {
        return false
      }
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }
}

private final class MediaPagerViewController: UIViewController, UIScrollViewDelegate {
  private let scrollView = HorizontalPagingScrollView()
  private var items: [MediaItem] = []
  private var currentSource: MediaItem.Source?
  private var lastExternalCurrent: MediaItem.Source?
  private var pendingItems: [MediaItem]?
  private var slots: [MediaItem.Source: MediaPageSlot] = [:]
  private var pictures: [MediaItem.Source: MediaPictureState] = [:]
  private var videos: [MediaItem.Source: VideoModel] = [:]
  private var pageInsets: UIEdgeInsets = .zero
  private var lastCommand: UUID?
  private var reduceMotion = false
  private var lastBoundsSize: CGSize = .zero
  private var isProgrammaticScroll = false

  var onSelect: ((MediaItem.Source) -> Void)?
  var onReveal: ((MediaItem) -> Void)?
  var onRetryPicture: ((MediaItem) -> Void)?
  var onRetryVideo: ((MediaItem) -> Void)?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    scrollView.isPagingEnabled = true
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.showsVerticalScrollIndicator = false
    scrollView.contentInsetAdjustmentBehavior = .never
    scrollView.bounces = true
    scrollView.alwaysBounceHorizontal = false
    scrollView.alwaysBounceVertical = false
    scrollView.delaysContentTouches = false
    scrollView.backgroundColor = .clear
    scrollView.delegate = self
    view.addSubview(scrollView)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let size = view.bounds.size
    guard size.width > 0, size.height > 0 else { return }
    guard size != lastBoundsSize else { return }
    lastBoundsSize = size
    let targetIndex = currentIndex(in: items, source: currentSource) ?? 0
    repositionWithoutFlicker(indexChanged: true, targetIndex: targetIndex)
  }

  func apply(
    items nextItems: [MediaItem],
    current nextCurrent: MediaItem.Source?,
    pictures nextPictures: [MediaItem.Source: MediaPictureState],
    videos nextVideos: [MediaItem.Source: VideoModel],
    insets nextInsets: UIEdgeInsets,
    zoomCommand: ZoomCommand?,
    reduceMotion: Bool
  ) {
    self.pictures = nextPictures
    self.videos = nextVideos
    self.reduceMotion = reduceMotion

    let insetsChanged = Self.insetsDiffer(pageInsets, nextInsets)
    if insetsChanged {
      pageInsets = nextInsets
      for slot in slots.values {
        slot.updateInsets(nextInsets)
      }
    }

    let externalSelectionChanged = nextCurrent != nil && nextCurrent != lastExternalCurrent
    let sourcesChanged = nextItems.map(\.source) != items.map(\.source)

    if sourcesChanged {
      let activeSource = currentSource ?? nextCurrent
      let oldIndex = currentIndex(in: items, source: activeSource)
      let newIndex = currentIndex(in: nextItems, source: activeSource)
      let pagerBusy = scrollView.isDragging || scrollView.isDecelerating || isProgrammaticScroll
      let zoomBusy = activeSource.flatMap { slots[$0]?.isInteracting } ?? false
      let needsDefer = !externalSelectionChanged && (pagerBusy || (oldIndex != newIndex && zoomBusy))
      if needsDefer {
        pendingItems = nextItems
      } else {
        commitItems(nextItems, preferredCurrent: nextCurrent, externalSelectionChanged: externalSelectionChanged)
      }
    } else {
      pendingItems = nil
      if currentSource == nil, let nextCurrent {
        currentSource = nextCurrent
        lastExternalCurrent = nextCurrent
      } else if externalSelectionChanged, let nextCurrent {
        lastExternalCurrent = nextCurrent
        if nextCurrent != currentSource {
          scrollTo(source: nextCurrent, animated: !reduceMotion)
        }
      }
    }

    refreshMountedSlots()

    if let zoomCommand, zoomCommand.id != lastCommand {
      lastCommand = zoomCommand.id
      if let currentSource {
        slots[currentSource]?.performZoom(zoomCommand.action)
      }
    }
  }

  private func commitItems(
    _ nextItems: [MediaItem],
    preferredCurrent: MediaItem.Source?,
    externalSelectionChanged: Bool
  ) {
    pendingItems = nil
    let previousIndex = currentIndex(in: items, source: currentSource)
    items = nextItems
    let resolved = MediaViewerOrder.reconcileSelection(
      in: items, id: \.source, current: currentSource, initial: preferredCurrent)
    let anchoredSource = resolved?.id
    let anchoredIndex = resolved?.index ?? 0
    currentSource = anchoredSource

    if externalSelectionChanged, let preferredCurrent {
      lastExternalCurrent = preferredCurrent
      if preferredCurrent != anchoredSource, items.contains(where: { $0.source == preferredCurrent }) {
        repositionWithoutFlicker(indexChanged: previousIndex != anchoredIndex, targetIndex: anchoredIndex)
        scrollTo(source: preferredCurrent, animated: !reduceMotion)
        return
      }
    } else if lastExternalCurrent == nil {
      lastExternalCurrent = preferredCurrent ?? anchoredSource
    }

    repositionWithoutFlicker(indexChanged: previousIndex != anchoredIndex, targetIndex: anchoredIndex)
  }

  private func flushPendingItemsIfPossible() {
    guard let pending = pendingItems else { return }
    guard !scrollView.isDragging, !scrollView.isDecelerating, !isProgrammaticScroll else { return }
    let oldIndex = currentIndex(in: items, source: currentSource)
    let newIndex = currentIndex(in: pending, source: currentSource)
    let zoomBusy = currentSource.flatMap { slots[$0]?.isInteracting } ?? false
    if oldIndex != newIndex, zoomBusy { return }
    commitItems(pending, preferredCurrent: currentSource, externalSelectionChanged: false)
    refreshMountedSlots()
  }

  private func repositionWithoutFlicker(indexChanged: Bool, targetIndex: Int) {
    let width = view.bounds.width
    let height = view.bounds.height
    scrollView.isScrollEnabled = items.count > 1
    guard width > 0, height > 0 else { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    isProgrammaticScroll = true
    defer {
      isProgrammaticScroll = false
      CATransaction.commit()
    }

    if scrollView.frame != view.bounds {
      scrollView.frame = view.bounds
    }

    let targetContentSize = CGSize(width: CGFloat(max(1, items.count)) * width, height: height)
    if scrollView.contentSize != targetContentSize {
      scrollView.contentSize = targetContentSize
    }

    syncMountedSlots(around: targetIndex, width: width, height: height)

    // Move the paging offset in lockstep with the active slot's x-origin so its on-screen position
    // and zoom state remain completely undisturbed.
    let targetOffset = CGPoint(x: CGFloat(targetIndex) * width, y: 0)
    if indexChanged || abs(scrollView.contentOffset.x - targetOffset.x) > 0.5 {
      scrollView.contentOffset = targetOffset
    }
  }

  private func scrollTo(source: MediaItem.Source, animated: Bool) {
    guard let targetIndex = items.firstIndex(where: { $0.source == source }) else { return }
    currentSource = source
    let width = view.bounds.width
    let height = view.bounds.height
    guard width > 0, height > 0 else { return }

    ensureSlotMounted(at: targetIndex, width: width, height: height)
    let targetOffset = CGPoint(x: CGFloat(targetIndex) * width, y: 0)
    guard abs(scrollView.contentOffset.x - targetOffset.x) > 0.5 else {
      resetInactiveZooms()
      syncMountedSlots(around: targetIndex, width: width, height: height)
      flushPendingItemsIfPossible()
      return
    }

    if animated {
      isProgrammaticScroll = true
      scrollView.setContentOffset(targetOffset, animated: true)
    } else {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      isProgrammaticScroll = true
      scrollView.contentOffset = targetOffset
      isProgrammaticScroll = false
      CATransaction.commit()
      resetInactiveZooms()
      syncMountedSlots(around: targetIndex, width: width, height: height)
      flushPendingItemsIfPossible()
    }
  }

  private func resetInactiveZooms() {
    for (source, slot) in slots where source != currentSource {
      slot.resetZoom()
    }
  }

  private func syncMountedSlots(around centerIndex: Int, width: CGFloat, height: CGFloat) {
    guard width > 0, height > 0,
      let range = MediaViewerOrder.windowRange(count: items.count, center: centerIndex, radius: 1)
    else {
      for slot in slots.values { slot.detach() }
      slots.removeAll()
      return
    }

    let wantedSources = Set(range.map { items[$0].source })
    for (source, slot) in Array(slots) where !wantedSources.contains(source) {
      slot.detach()
      slots.removeValue(forKey: source)
    }
    for index in range {
      ensureSlotMounted(at: index, width: width, height: height)
    }
  }

  private func ensureSlotMounted(at index: Int, width: CGFloat, height: CGFloat) {
    guard items.indices.contains(index), width > 0, height > 0 else { return }
    let item = items[index]
    let frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
    if let existing = slots[item.source] {
      existing.setPageFrame(frame, insets: pageInsets)
      return
    }
    let slot = MediaPageSlot(
      item: item,
      onInteractionEnded: { [weak self] in
        self?.flushPendingItemsIfPossible()
      })
    slot.setPageFrame(frame, insets: pageInsets)
    scrollView.addSubview(slot.containerView)
    slots[item.source] = slot
    configure(slot)
  }

  private func refreshMountedSlots() {
    for slot in slots.values {
      configure(slot)
    }
  }

  private func configure(_ slot: MediaPageSlot) {
    let item = slot.item
    if item.kind == .video {
      slot.updateVideo(
        videos[item.source],
        parent: self,
        onRetry: { [weak self] in
          self?.onRetryVideo?(item)
        })
    } else {
      slot.updatePicture(
        pictures[item.source],
        animates: !reduceMotion,
        onRetry: { [weak self] in
          self?.onRetryPicture?(item)
        })
    }
  }

  private func currentIndex(in list: [MediaItem], source: MediaItem.Source?) -> Int? {
    guard let source else { return nil }
    return list.firstIndex { $0.source == source }
  }

  private func settleInteractiveScroll() {
    let width = view.bounds.width
    let height = view.bounds.height
    guard width.isFinite, width > 0, !items.isEmpty else {
      flushPendingItemsIfPossible()
      return
    }
    let clampedIndex = GeometrySafety.safeInt(scrollView.contentOffset.x / width, in: 0...(items.count - 1))
    let nextSource = items[clampedIndex].source
    let previousSource = currentSource

    if nextSource != previousSource {
      if let previousSource {
        slots[previousSource]?.resetZoom()
      }
      currentSource = nextSource
      lastExternalCurrent = nextSource
      syncMountedSlots(around: clampedIndex, width: width, height: height)
      onSelect?(nextSource)
    } else {
      syncMountedSlots(around: clampedIndex, width: width, height: height)
    }
    flushPendingItemsIfPossible()
  }

  // MARK: UIScrollViewDelegate

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    if isProgrammaticScroll {
      isProgrammaticScroll = false
    }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !isProgrammaticScroll else { return }
    let width = view.bounds.width
    let height = view.bounds.height
    guard width.isFinite, height.isFinite, width > 0, height > 0, !items.isEmpty else { return }
    let progress = scrollView.contentOffset.x / width
    guard progress.isFinite else { return }
    let lower = GeometrySafety.safeInt(progress, rounding: .down, in: 0...(items.count - 1))
    let upper = GeometrySafety.safeInt(progress, rounding: .up, in: 0...(items.count - 1))
    let interactive = scrollView.isDragging || scrollView.isDecelerating
    for index in lower...upper {
      let item = items[index]
      ensureSlotMounted(at: index, width: width, height: height)
      if interactive, item.kind != .video, item.source != currentSource, pictures[item.source] == nil {
        onReveal?(item)
      }
    }
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate {
      settleInteractiveScroll()
    }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
    settleInteractiveScroll()
  }

  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
    isProgrammaticScroll = false
    resetInactiveZooms()
    if let index = currentIndex(in: items, source: currentSource) {
      syncMountedSlots(around: index, width: view.bounds.width, height: view.bounds.height)
    }
    flushPendingItemsIfPossible()
  }

  private static func insetsDiffer(_ lhs: UIEdgeInsets, _ rhs: UIEdgeInsets) -> Bool {
    abs(lhs.top - rhs.top) > 0.5 || abs(lhs.left - rhs.left) > 0.5 || abs(lhs.bottom - rhs.bottom) > 0.5
      || abs(lhs.right - rhs.right) > 0.5
  }
}

/// Manages one persistent page slot inside `MediaPagerViewController`.
private final class MediaPageSlot {
  let item: MediaItem
  let containerView = UIView()
  private let contentView = UIView()
  private let onInteractionEnded: () -> Void
  private var insets: UIEdgeInsets = .zero

  private var zoomView: ZoomingScrollView?
  private var spinner: UIActivityIndicatorView?
  private var failureView: MediaFailureView?

  private var videoHost: UIHostingController<MediaVideoPageView>?
  private var hasConfiguredVideo = false
  private weak var lastVideo: VideoModel?

  init(item: MediaItem, onInteractionEnded: @escaping () -> Void) {
    self.item = item
    self.onInteractionEnded = onInteractionEnded
    containerView.backgroundColor = .clear
    containerView.clipsToBounds = true
    contentView.backgroundColor = .clear
    containerView.addSubview(contentView)
  }

  var isInteracting: Bool {
    zoomView?.isInteracting ?? false
  }

  func setPageFrame(_ frame: CGRect, insets: UIEdgeInsets) {
    self.insets = insets
    if containerView.frame != frame {
      containerView.frame = frame
    }
    layoutContent()
  }

  func updateInsets(_ insets: UIEdgeInsets) {
    self.insets = insets
    layoutContent()
  }

  func performZoom(_ action: ZoomCommand.Action) {
    zoomView?.perform(action)
  }

  func resetZoom() {
    zoomView?.resetZoom(animated: false)
  }

  func updatePicture(_ state: MediaPictureState?, animates: Bool, onRetry: @escaping () -> Void) {
    switch state {
    case .ready(let picture, _):
      hideSpinner()
      failureView?.isHidden = true
      let zoom: ZoomingScrollView
      if let existing = zoomView {
        zoom = existing
      } else {
        let created = ZoomingScrollView()
        created.frame = contentView.bounds
        created.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        created.onInteractionEnded = onInteractionEnded
        contentView.addSubview(created)
        zoomView = created
        zoom = created
      }
      zoom.animates = animates
      zoom.show(picture.image, label: item.name)
    case .failed(let failure, let text):
      removeZoomView()
      hideSpinner()
      let view: MediaFailureView
      if let existing = failureView {
        view = existing
      } else {
        let created = MediaFailureView()
        created.frame = contentView.bounds
        created.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(created)
        failureView = created
        view = created
      }
      view.isHidden = false
      view.configure(message: text, retries: failure?.retries ?? true, onRetry: onRetry)
    case .loading, nil:
      removeZoomView()
      failureView?.isHidden = true
      showSpinner()
    }
  }

  func updateVideo(_ video: VideoModel?, parent: UIViewController, onRetry: @escaping () -> Void) {
    if let host = videoHost {
      guard !hasConfiguredVideo || lastVideo !== video else { return }
      hasConfiguredVideo = true
      lastVideo = video
      host.rootView = MediaVideoPageView(item: item, video: video, onRetry: onRetry)
      return
    }
    hasConfiguredVideo = true
    lastVideo = video
    let host = UIHostingController(rootView: MediaVideoPageView(item: item, video: video, onRetry: onRetry))
    host.view.backgroundColor = .clear
    host.safeAreaRegions = []
    parent.addChild(host)
    host.view.frame = contentView.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    contentView.addSubview(host.view)
    host.didMove(toParent: parent)
    videoHost = host
  }

  func detach() {
    if let host = videoHost {
      host.willMove(toParent: nil)
      host.view.removeFromSuperview()
      host.removeFromParent()
      videoHost = nil
    }
    removeZoomView()
    spinner?.stopAnimating()
    containerView.removeFromSuperview()
  }

  private func layoutContent() {
    let next = Self.insetRect(containerView.bounds, by: insets)
    if contentView.frame != next {
      contentView.frame = next
    }
    if let zoomView, zoomView.frame != contentView.bounds {
      zoomView.frame = contentView.bounds
    }
    if let failureView, failureView.frame != contentView.bounds {
      failureView.frame = contentView.bounds
    }
    if let videoHost, videoHost.view.frame != contentView.bounds {
      videoHost.view.frame = contentView.bounds
    }
    if let spinner {
      spinner.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
    }
  }

  private func showSpinner() {
    let indicator: UIActivityIndicatorView
    if let existing = spinner {
      indicator = existing
    } else {
      let created = UIActivityIndicatorView(style: .medium)
      created.color = UIColor(ViewerPalette.text)
      created.hidesWhenStopped = true
      contentView.addSubview(created)
      spinner = created
      indicator = created
    }
    indicator.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
    if !indicator.isAnimating {
      indicator.startAnimating()
    }
  }

  private func hideSpinner() {
    spinner?.stopAnimating()
  }

  private func removeZoomView() {
    zoomView?.removeFromSuperview()
    zoomView = nil
  }

  private static func insetRect(_ bounds: CGRect, by insets: UIEdgeInsets) -> CGRect {
    let width = max(0, bounds.width - insets.left - insets.right)
    let height = max(0, bounds.height - insets.top - insets.bottom)
    return CGRect(x: insets.left, y: insets.top, width: width, height: height)
  }
}

/// Native error state for a picture page matching the viewer's typography and spacing.
private final class MediaFailureView: UIView {
  private let stack = UIStackView()
  private let label = UILabel()
  private let retryButton = UIButton(type: .system)
  private var onRetry: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear

    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false

    label.font = .preferredFont(forTextStyle: .subheadline)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = UIColor(ViewerPalette.secondary)
    label.numberOfLines = 0
    label.textAlignment = .center

    retryButton.setTitle(String(localized: "Try again"), for: .normal)
    retryButton.setTitleColor(UIColor(ViewerPalette.text), for: .normal)
    retryButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
    retryButton.titleLabel?.adjustsFontForContentSizeCategory = true
    retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

    stack.addArrangedSubview(label)
    stack.addArrangedSubview(retryButton)
    addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func configure(message: String, retries: Bool, onRetry: @escaping () -> Void) {
    self.onRetry = onRetry
    if label.text != message {
      label.text = message
    }
    retryButton.isHidden = !retries
  }

  @objc private func handleRetry() {
    onRetry?()
  }
}

/// Hosted SwiftUI video page so `AVKit.VideoPlayer` observes `VideoModel` directly.
private struct MediaVideoPageView: View {
  let item: MediaItem
  let video: VideoModel?
  let onRetry: () -> Void

  var body: some View {
    ZStack {
      Color.clear
      if let video {
        if let failure = video.failure {
          VStack(spacing: 14) {
            Text(failure.message)
              .font(.subheadline)
              .foregroundStyle(ViewerPalette.secondary)
              .multilineTextAlignment(.center)
              .padding(32)
            if failure.retries {
              Button("Try again", action: onRetry)
                .foregroundStyle(ViewerPalette.text)
            }
          }
        } else {
          VideoPlayer(player: video.player)
            .accessibilityLabel(Text(item.name))
        }
      } else {
        ProgressView().tint(ViewerPalette.text)
      }
    }
    .environment(\.colorScheme, .dark)
    .kettuVerticalBarDisabled()
  }
}

extension View {
  /// Prompts the user to enable Photos add-only access in Settings when saving an image is denied.
  func photosPermissionAlert(_ isPresented: Binding<Bool>) -> some View {
    modifier(PhotosPermissionAlertModifier(isPresented: isPresented))
  }
}

private struct PhotosPermissionAlertModifier: ViewModifier {
  @Binding var isPresented: Bool
  @Environment(\.openURL) private var openURL

  func body(content: Content) -> some View {
    content.alert("Photos access needed", isPresented: $isPresented) {
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          openURL(url)
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(PhotoSaver.Failure.denied.errorDescription ?? "")
    }
  }
}
