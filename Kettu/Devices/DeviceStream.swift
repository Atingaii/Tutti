import KettuKit
import Observation
import UIKit

/// One device's live screen while it is shown: the host's frames, decoded and acknowledged, and
/// the user's touches and typing sent back in order.
@Observable
final class DeviceStream {
  enum Phase: Equatable {
    case starting
    case live
    case stopped
    case failed(String?)

    /// The stream ended, and starts again only when asked.
    var ended: Bool {
      switch self {
      case .stopped, .failed: true
      case .starting, .live: false
      }
    }
  }

  let deviceId: String
  /// The session holding the device, which the host serves it to alone.
  let sessionId: String
  private(set) var phase: Phase = .starting
  /// The picture's size in pixels: the decoded frames', else the seed's, else the screen's.
  private(set) var pictureSize: CGSize?
  /// The picture shown before the first frame is decoded.
  private(set) var seed: UIImage?
  /// A frame was decoded since the stream started.
  private(set) var decoded = false
  /// How the device is turned, as its screen last said: `portrait`, `landscape_left` and so on.
  private(set) var orientation = "portrait"
  /// The device's own frame; nil for a plain one, or until the host has answered.
  private(set) var chrome: MobileDeviceChrome?
  /// The host has answered for the frame.
  private(set) var chromeRead = false
  @ObservationIgnored let decoder = DeviceDecoder()

  @ObservationIgnored private let client: MobileDeviceClient
  @ObservationIgnored private var screen: MobileDeviceScreen?
  @ObservationIgnored private var record: Data?
  @ObservationIgnored private var configuredCodec: MobileDeviceCodec?
  @ObservationIgnored private var gate = MobileDeviceFrameGate()
  @ObservationIgnored private var acks = MobileDeviceAcks()
  @ObservationIgnored private var inputs = MobileDeviceInputQueue()
  @ObservationIgnored private var sending = false
  @ObservationIgnored private(set) var watching = false
  /// Counts watches, so what an earlier one answers late is dropped.
  @ObservationIgnored private var watches = 0
  @ObservationIgnored private var lastRecovery: ContinuousClock.Instant?

  init(deviceId: String, sessionId: String, client: MobileDeviceClient) {
    self.deviceId = deviceId
    self.sessionId = sessionId
    self.client = client
  }

  /// Asks the host for the frames, from a keyframe.
  func start() {
    watching = true
    watches += 1
    let watch = watches
    gate.lost()
    acks.reset()
    if !decoded { phase = .starting }
    Task {
      do {
        let screen = try await client.watch(deviceId, sessionId: sessionId)
        guard watch == watches else { return }
        if let screen { received(screen) }
        // The host reads a simulator's frame only once its stream runs, which the watch waited for.
        if !chromeRead {
          chrome = try? await client.chrome(deviceId, sessionId: sessionId)
          chromeRead = true
        }
      } catch {
        guard watch == watches else { return }
        phase = .failed(error.localizedDescription)
      }
    }
  }

  /// Watches again with a new decoder, as when the host's device host lost the watch.
  func restart() {
    decoder.reset()
    record = nil
    configuredCodec = nil
    start()
  }

  /// Stops the frames, as when the screen goes away or the app goes to the background.
  func stop() {
    guard watching else { return }
    watching = false
    watches += 1
    decoder.reset()
    record = nil
    configuredCodec = nil
    Task { [client, deviceId, sessionId] in try? await client.unwatch(deviceId, sessionId: sessionId) }
  }

  func receive(_ event: MobileDeviceEvent) {
    guard watching else { return }
    switch event {
    case .screen(_, let screen): received(screen)
    case .stream(_, let state, let error):
      switch state {
      case .starting: if !decoded { phase = .starting }
      case .live: if decoded { phase = .live }
      case .stopped: phase = .stopped
      case .error: phase = .failed(error)
      }
    case .frame(let frame): received(frame)
    case .changed, .opened, .restarted, .other: break
    }
  }

  private func received(_ screen: MobileDeviceScreen) {
    self.screen = screen
    if orientation != screen.orientation { orientation = screen.orientation }
    if pictureSize == nil, screen.width > 0, screen.height > 0 {
      pictureSize = CGSize(width: screen.width, height: screen.height)
    }
    // A description read before the screen said its codec is read again as that codec.
    if let record, let codec = MobileDeviceCodec(webCodecs: screen.codec), codec != configuredCodec {
      configure(record)
    }
  }

  private func received(_ frame: MobileDeviceFrame) {
    switch gate.admit(frame.kind) {
    case .configure:
      record = frame.data
      configure(frame.data)
      done(frame.seq)
    case .seed:
      if !decoded {
        let data = frame.data
        let watch = watches
        Task { [weak self] in
          let image = await Task.detached(priority: .userInitiated) {
            UIImage(data: data)?.preparingForDisplay()
          }.value
          guard let self, watch == self.watches, !self.decoded, let image else { return }
          self.seed = image
          self.pictureSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        }
      }
      done(frame.seq)
    case .skip:
      done(frame.seq)
    case .decode:
      let watch = watches
      decoder.decode(frame.data) { [weak self] outcome in
        guard let self, watch == self.watches else { return }
        switch outcome {
        case .shown(let size):
          if !decoded { decoded = true }
          if pictureSize != size { pictureSize = size }
          if phase != .live { phase = .live }
        case .failed:
          gate.lost()
          recover()
        }
        done(frame.seq)
      }
    }
  }

  private func configure(_ record: Data) {
    let codec = screen.flatMap { MobileDeviceCodec(webCodecs: $0.codec) }
    configuredCodec = codec
    let watch = watches
    decoder.configure(record: record, codec: codec) { [weak self] size in
      guard let self, watch == self.watches else { return }
      if let size {
        if size.width > 0, size.height > 0, pictureSize != size { pictureSize = size }
      } else {
        phase = .failed(String(localized: "The screen can't be shown."))
      }
    }
  }

  /// Asks for the frames again, at most once a second: the host starts a new watch at the last
  /// keyframe, so a frame that failed to decode costs one group of pictures.
  private func recover() {
    guard watching else { return }
    let now = ContinuousClock.now
    if let lastRecovery, now - lastRecovery < .seconds(1) { return }
    lastRecovery = now
    start()
  }

  /// A frame was decoded or passed over: acknowledged with the others done meanwhile.
  private func done(_ seq: Int) {
    guard acks.done(seq) else { return }
    let watch = watches
    Task { [weak self] in
      // A few milliseconds gather a burst's frames into one acknowledgement.
      try? await Task.sleep(for: .milliseconds(4))
      guard let self, let seq = acks.take(), watch == watches else { return }
      do {
        try await client.ack(deviceId, sessionId: sessionId, seq: seq)
      } catch {
        // The host's port to its device host ended under the watch; a new watch opens another.
        if (error as? HostRequestError)?.code == "unavailable", watch == watches { recover() }
      }
    }
  }

  // MARK: Input

  func send(_ input: MobileDeviceInput) {
    guard watching else { return }
    inputs.add(input)
    guard !sending else { return }
    sending = true
    Task {
      // One at a time, so they arrive in the order they happened.
      while let next = inputs.next() {
        do {
          try await client.input(deviceId, sessionId: sessionId, next)
        } catch {
          if (error as? HostRequestError)?.code == "unavailable" { recover() }
        }
      }
      sending = false
    }
  }

  func type(_ text: String) {
    for piece in MobileDeviceFlow.textPieces(text) { send(.text(piece)) }
  }

  /// A key that is not text, pressed and let go.
  func press(_ code: String) {
    send(.key(.down, code: code))
    send(.key(.up, code: code))
  }
}
