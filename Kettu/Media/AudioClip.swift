import AVFoundation
import KettuKit
import SwiftUI

/// A sound a conversation carries or names, and where its bytes come from.
struct AudioSource: Hashable, Identifiable {
  enum Origin: Hashable {
    /// Base64 the thread carries, kept in `CarriedBytes`.
    case carried(key: String)
    /// A file the thread names, read with `media.read`.
    case file(projectPath: String, path: String, sessionId: String)
  }

  let origin: Origin
  /// The file's name, or the kind's word for a sound without one.
  let name: String

  var id: Origin { origin }

  /// A sound the thread carries; nil for any other content.
  init?(ref: ContentRef, sessionId: String, entryId: String, index: Int) {
    guard case .audio(let mimeType, let data, _, let name) = ref else { return nil }
    let key = CarriedBytes.key(sessionId: sessionId, entryId: entryId, index: index)
    CarriedBytes.keep(key, base64: data, mimeType: mimeType)
    origin = .carried(key: key)
    self.name =
      name ?? String(localized: "Audio file name", defaultValue: "Sound") + "."
      + (CarriedBytes.fileExtension(mimeType) ?? "m4a")
  }

  /// A sound file a reply names.
  init(path: String, projectPath: String, sessionId: String) {
    origin = .file(projectPath: projectPath, path: path, sessionId: sessionId)
    name = MediaReferences.displayName(for: path)
  }
}

/// A sound ready to play: its file on this device, how long it lasts and its loudness per bar.
struct LoadedAudio {
  let file: URL
  let duration: TimeInterval
  let peaks: [Float]
}

/// Why a sound shows as a file instead of a player.
nonisolated enum AudioTrouble: Error, Equatable {
  /// The phone can't play its format; the file is still there to share.
  case unsupported(URL)
  case tooLarge
  case forbidden
  case notFound
  case notMedia
  case failed(String)
}

enum AudioLoading {
  /// The largest sound read whole.
  static let limit = 32 * 1024 * 1024
  /// The waveform's bars.
  nonisolated static let bars = 36

  private static var loaded: [AudioSource.Origin: LoadedAudio] = [:]

  static func kept(_ source: AudioSource) -> LoadedAudio? { loaded[source.origin] }

  /// Reads the sound once, writes it to a file under its own name and measures it; a format the
  /// phone can't decode comes back as `unsupported` with that file.
  static func load(_ source: AudioSource, host: HostModel) async -> Result<LoadedAudio, AudioTrouble> {
    if let kept = loaded[source.origin] { return .success(kept) }
    let file: URL
    switch source.origin {
    case .carried(let key):
      guard let url = CarriedBytes.file(key, name: source.name) else { return .failure(.failed(unreadable)) }
      file = url
    case .file(let projectPath, let path, let sessionId):
      do {
        let read = try await host.client.readMediaWithFallback(
          projectPath: projectPath, path: path, sessionId: sessionId, length: limit)
        guard case .granted(let media, _, _, let bytes) = read else {
          switch read {
          case .forbidden: return .failure(.forbidden)
          case .notFound: return .failure(.notFound)
          case .notMedia: return .failure(.notMedia)
          default: return .failure(.failed(MediaFailure(read, kind: .audio)?.localizedDescription ?? unreadable))
          }
        }
        guard media.size <= bytes.count else { return .failure(.tooLarge) }
        file = try TemporaryFiles.write(bytes, name: source.name)
      } catch is CancellationError {
        return .failure(.failed(""))
      } catch {
        return .failure(.failed(error.localizedDescription))
      }
    }
    let measured = await Task.detached(priority: .utility) { try? Self.measure(file) }.value
    guard let measured else { return .failure(.unsupported(file)) }
    let audio = LoadedAudio(file: file, duration: measured.duration, peaks: measured.peaks)
    loaded[source.origin] = audio
    return .success(audio)
  }

  private static var unreadable: String { String(localized: "This sound can't be read.") }

  /// The sound's length and its loudest sample per bar, scaled so the loudest bar is full.
  nonisolated static func measure(_ url: URL) throws -> (duration: TimeInterval, peaks: [Float]) {
    let file = try AVAudioFile(forReading: url)
    _ = try AVAudioPlayer(contentsOf: url)
    let format = file.processingFormat
    let frames = Int(file.length)
    guard frames > 0, format.sampleRate > 0,
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536)
    else { throw CocoaError(.fileReadCorruptFile) }
    let perBar = max(1, frames / bars)
    var peaks = [Float](repeating: 0, count: bars)
    var position = 0
    while position < frames {
      try file.read(into: buffer)
      let count = Int(buffer.frameLength)
      guard count > 0, let samples = buffer.floatChannelData?[0] else { break }
      // Every fourth sample is enough to see how loud a bar is.
      for offset in stride(from: 0, to: count, by: 4) {
        let bar = min(bars - 1, (position + offset) / perBar)
        peaks[bar] = max(peaks[bar], abs(samples[offset]))
      }
      position += count
    }
    let top = peaks.max() ?? 0
    return (Double(frames) / format.sampleRate, peaks.map { top > 0 ? $0 / top : 0 })
  }
}

/// The one sound playing in the app, as on the desktop: starting another stops it, and so does
/// leaving the session. No lock screen controls.
@Observable
final class AudioPlayback: NSObject, AVAudioPlayerDelegate {
  static let shared = AudioPlayback()

  /// The sound the player holds, playing or paused.
  private(set) var current: AudioSource.Origin?
  private(set) var playing = false
  /// Sounds the phone read but would not play, such as Opus in Ogg on some systems.
  private(set) var unplayable: Set<AudioSource.Origin> = []
  private var rates: [AudioSource.Origin: Float] = [:]
  @ObservationIgnored private var player: AVAudioPlayer?

  static let speeds: [Float] = [1, 1.25, 1.5, 2, 0.75]

  func isPlaying(_ origin: AudioSource.Origin) -> Bool { playing && current == origin }

  func rate(_ origin: AudioSource.Origin) -> Float { rates[origin] ?? 1 }

  /// Where the sound is, while the player holds it.
  func time(_ origin: AudioSource.Origin) -> TimeInterval? {
    current == origin ? player?.currentTime : nil
  }

  func toggle(_ origin: AudioSource.Origin, _ audio: LoadedAudio) {
    if current == origin, let player {
      if player.isPlaying {
        player.pause()
        playing = false
      } else {
        start(player, origin)
      }
      return
    }
    stop()
    guard let player = try? AVAudioPlayer(contentsOf: audio.file) else {
      unplayable.insert(origin)
      return
    }
    player.enableRate = true
    player.rate = rate(origin)
    player.delegate = self
    player.prepareToPlay()
    self.player = player
    current = origin
    start(player, origin)
  }

  /// Moves the sound it holds to a share of its length, playing or not.
  func seek(_ origin: AudioSource.Origin, _ audio: LoadedAudio, to share: Double) {
    if current != origin { toggle(origin, audio) }
    guard current == origin, let player else { return }
    player.currentTime = max(0, min(1, share)) * player.duration
  }

  func nextSpeed(_ origin: AudioSource.Origin) {
    let speeds = Self.speeds
    let next = speeds[((speeds.firstIndex(of: rate(origin)) ?? 0) + 1) % speeds.count]
    rates[origin] = next
    if current == origin { player?.rate = next }
  }

  func stop() {
    player?.stop()
    player = nil
    current = nil
    if playing {
      playing = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func start(_ player: AVAudioPlayer, _ origin: AudioSource.Origin) {
    // Played on purpose, so it sounds with the ringer off, as a video does.
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    try? AVAudioSession.sharedInstance().setActive(true)
    playing = player.play()
    if !playing {
      unplayable.insert(origin)
      stop()
    }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor in
      self.playing = false
      self.player?.currentTime = 0
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }
}

/// A sound with the phone's own player: play, its waveform as progress, the time and the speed,
/// then its name and length. A sound the phone can't play is a file card with the reason and
/// Share.
struct AudioClipView: View {
  let source: AudioSource
  let host: HostModel
  /// Suppresses placeholders and missing-file errors for text-only mentions in prose.
  var hideMissing = false
  /// Applied above visible audio content so silent text mentions leave zero vertical gap.
  var topPadding: CGFloat = 0
  @State private var state: Load = .loading
  private var playback: AudioPlayback { .shared }

  private enum Load {
    case loading
    case ready(LoadedAudio)
    case trouble(AudioTrouble)
  }

  var body: some View {
    Group {
      switch state {
      case .loading:
        if hideMissing {
          Color.clear.frame(width: 0, height: 0)
        } else {
          VStack(alignment: .leading, spacing: 6) {
            player(nil)
            MediaCaption(name: source.name, facts: [])
          }
        }
      case .ready(let audio) where playback.unplayable.contains(source.origin):
        FileCard(name: source.name, reason: Text("This sound's format can't be played here."), share: audio.file)
      case .ready(let audio):
        VStack(alignment: .leading, spacing: 6) {
          player(audio)
          MediaCaption(name: source.name, facts: [Self.clock(audio.duration)])
        }
      case .trouble(.forbidden):
        EmptyView()
      case .trouble(.notFound),
        .trouble(.notMedia) where hideMissing:
        EmptyView()
      case .trouble(.notFound):
        FileCard(
          name: source.name, reason: Text(MediaFailure.notFound.localizedDescription), share: nil)
      case .trouble(.notMedia):
        FileCard(
          name: source.name, reason: Text(MediaFailure.notMedia(.audio).localizedDescription), share: nil)
      case .trouble(.unsupported(let file)):
        FileCard(name: source.name, reason: Text("This sound's format can't be played here."), share: file)
      case .trouble(.tooLarge):
        FileCard(name: source.name, reason: Text("This sound is too large to play here."), share: nil)
      case .trouble(.failed(let message)):
        FileCard(name: source.name, reason: Text(message), share: nil)
      }
    }
    .frame(maxWidth: hideMissing && isSilent ? 0 : 420, alignment: .leading)
    .padding(.top, hideMissing && isSilent ? 0 : topPadding)
    .task(id: source.origin) { await load() }
  }

  private var isSilent: Bool {
    switch state {
    case .loading, .trouble(.forbidden), .trouble(.notFound), .trouble(.notMedia): true
    default: false
    }
  }

  private func load() async {
    if let kept = AudioLoading.kept(source) {
      state = .ready(kept)
      return
    }
    switch await AudioLoading.load(source, host: host) {
    case .success(let audio): state = .ready(audio)
    case .failure(.failed("")): break
    case .failure(let trouble): state = .trouble(trouble)
    }
  }

  private func player(_ audio: LoadedAudio?) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let origin = source.origin
    let playing = playback.isPlaying(origin)
    return HStack(spacing: 11) {
      Button {
        if let audio { playback.toggle(origin, audio) }
      } label: {
        Image(icon: playing ? .pause : .play)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.threadInk)
          .padding(.leading, playing ? 0 : 2)
          .frame(width: 32, height: 32)
          .background(Palette.subtle, in: Circle())
      }
      .buttonStyle(.plain)
      .disabled(audio == nil)
      .accessibilityLabel(playing ? Text("Pause") : Text("Play \(source.name)"))
      TimelineView(.periodic(from: .now, by: playing ? 0.2 : 3600)) { _ in
        let time = playback.time(origin)
        let share = audio.map { $0.duration > 0 ? (time ?? 0) / $0.duration : 0 } ?? 0
        HStack(spacing: 11) {
          Waveform(peaks: audio?.peaks ?? [], played: share)
            .contentShape(Rectangle())
            .gesture(
              SpatialTapGesture().onEnded { tap in
                guard let audio else { return }
                playback.seek(origin, audio, to: tap.location.x / Waveform.width(AudioLoading.bars))
              }
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
          if let audio {
            Text(verbatim: Self.clock(time.map { $0 > 0 ? $0 : audio.duration } ?? audio.duration))
              .threadFont(13, relativeTo: .footnote)
              .monospacedDigit()
              .foregroundStyle(Palette.threadMuted)
          } else {
            ProgressView().controlSize(.mini)
          }
        }
      }
      Button {
        playback.nextSpeed(origin)
      } label: {
        Text(verbatim: Self.speed(playback.rate(origin)))
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Palette.threadText)
          .padding(.horizontal, 7)
          .frame(minWidth: 30, minHeight: 22)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .contentShape(Rectangle().inset(by: -8))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Playback speed \(Self.speed(playback.rate(origin)))"))
    }
    .padding(.leading, 10)
    .padding(.trailing, 12)
    .frame(height: 52)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }

  /// "0:48", "6:41", "1:02:05".
  static func clock(_ seconds: TimeInterval) -> String {
    let whole = max(0, Int(seconds.rounded()))
    let hours = whole / 3600
    let minutes = whole % 3600 / 60
    let rest = whole % 60
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
  }

  /// "1×", "1.25×".
  static func speed(_ rate: Float) -> String {
    rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
  }
}

/// A sound's loudness as bars, the played part in ink.
private struct Waveform: View {
  let peaks: [Float]
  let played: Double

  static let bar: CGFloat = 2.5
  static let gap: CGFloat = 2

  static func width(_ count: Int) -> CGFloat { CGFloat(count) * (bar + gap) - gap }

  var body: some View {
    let count = AudioLoading.bars
    HStack(alignment: .center, spacing: Self.gap) {
      ForEach(0..<count, id: \.self) { index in
        let peak = peaks.indices.contains(index) ? CGFloat(peaks[index]) : 0.15
        Capsule()
          .fill(Double(index) / Double(count) < played ? Palette.threadInk : Palette.lineStrong)
          .frame(width: Self.bar, height: 4 + 20 * peak)
      }
    }
    .frame(width: Self.width(count), height: 26)
  }
}

/// The line under a picture, a clip or a sound: its name, then what is known of it.
struct MediaCaption: View {
  let name: String
  let facts: [String]

  var body: some View {
    HStack(spacing: 5) {
      Text(verbatim: name).lineLimit(1).truncationMode(.middle)
      if !facts.isEmpty {
        Text(verbatim: "· " + facts.joined(separator: " · ")).fixedSize()
      }
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(Palette.threadFaint)
  }
}

/// A file that shows no preview: its type on a gray tile, its name, why, and Share when there is a
/// file to share.
struct FileCard: View {
  let name: String
  let reason: Text
  let share: URL?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    HStack(spacing: 11) {
      Text(verbatim: String((name as NSString).pathExtension.uppercased().prefix(4)))
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.2)
        .foregroundStyle(Palette.ink2)
        .frame(width: 40, height: 40)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: name).threadFont(15, .medium, relativeTo: .subheadline).foregroundStyle(Palette.threadInk)
          .lineLimit(1).truncationMode(.middle)
        reason.threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.threadMuted).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      if let share {
        ShareLink(item: share) {
          Image(icon: .share)
            .font(Typography.icon(17))
            .foregroundStyle(Palette.iconInk)
            .frame(width: 34, height: 34)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityLabel("Share")
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .frame(maxWidth: 420, alignment: .leading)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}
