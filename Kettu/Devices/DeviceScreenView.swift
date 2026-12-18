import AVFoundation
import KettuKit
import SwiftUI
import UIKit

/// A device's live screen inside the device: Xcode's own frame for a simulator, else a plain one,
/// turned with the device so the picture reads upright, touches on the screen sent to the device
/// as fingers, and a hidden field that takes the keyboard.
struct DeviceScreenView: UIViewRepresentable {
  let stream: DeviceStream
  let device: MobileDevice
  /// The picture's size in pixels, before anything is decoded the platform's usual phone.
  let pictureSize: CGSize?
  /// Shown until the first frame is decoded.
  let seed: UIImage?
  /// How the device is turned, as its screen says.
  let orientation: String
  /// The device's own frame; nil for a plain one.
  let chrome: MobileDeviceChrome?
  /// The host has answered for the frame. A simulator shows only then, rather than jumping from a
  /// plain frame to its own.
  let chromeRead: Bool
  /// The keyboard types into the device.
  @Binding var keyboard: Bool
  /// True while an agent actively operates the device: shows an outer orange halo and intercepts
  /// touches to pop the tap-guard bubble instead of silently taking over.
  var agentUsing: Bool = false
  /// Called with the tap point in this view's coordinates when the user taps while `agentUsing` is true.
  var onAgentTap: ((CGPoint) -> Void)?

  func makeUIView(context: Context) -> DeviceScreenUIView { DeviceScreenUIView(stream: stream) }

  func updateUIView(_ view: DeviceScreenUIView, context: Context) {
    view.keyboardChanged = { shown in
      if keyboard != shown { keyboard = shown }
    }
    view.onAgentTap = onAgentTap
    view.update(
      device: device, pictureSize: pictureSize, seed: seed, orientation: orientation, chrome: chrome,
      chromeRead: chromeRead, keyboard: keyboard, agentUsing: agentUsing)
  }

  static func dismantleUIView(_ view: DeviceScreenUIView, coordinator: ()) {
    view.update(keyboard: false)
  }
}

final class DeviceScreenUIView: UIView {
  /// The upright device in its own units, the screen in it, and how far it turns.
  private struct Layout {
    var size: CGSize
    var screen: CGRect
    /// Top left, top right, bottom right, bottom left.
    var radii: [CGFloat]
    /// Clockwise degrees.
    var turn: CGFloat
    /// The plain body's corner radius; nil with the device's own frame.
    var body: CGFloat?
  }

  /// The plain frame's bezel and screen corner, as parts of the picture's shorter side, as every
  /// client draws them.
  private static let plainBezel: CGFloat = 0.045
  private static let plainCorner: CGFloat = 0.09

  private let stream: DeviceStream
  /// The device, turned as it is: the plain body or the frame's pictures, then the screen.
  private let shell = UIView()
  private let body = UIView()
  private var chromeViews: [UIImageView] = []
  private let picture = DevicePictureView()
  private let seedView = UIImageView()
  private let field = DeviceKeyboardField()
  private var pictureSize = CGSize(width: 1179, height: 2556)
  private var orientation = "portrait"
  private var chrome: MobileDeviceChrome?
  private var agentUsing = false
  var keyboardChanged: ((Bool) -> Void)?
  var onAgentTap: ((CGPoint) -> Void)?

  init(stream: DeviceStream) {
    self.stream = stream
    super.init(frame: .zero)
    body.backgroundColor = .black
    body.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
    shell.addSubview(body)
    picture.backgroundColor = .black
    picture.clipsToBounds = true
    stream.decoder.layer.videoGravity = .resizeAspect
    picture.layer.addSublayer(stream.decoder.layer)
    seedView.contentMode = .scaleAspectFit
    picture.addSubview(seedView)
    shell.addSubview(picture)
    addSubview(shell)
    addSubview(field)
    picture.onTouch = { [weak self, weak stream] phase, x, y, finger in
      guard let self else { return }
      if self.agentUsing { return }
      stream?.send(.touch(phase, x: x, y: y, finger: finger))
    }
    picture.onBlockedTap = { [weak self] point in
      guard let self else { return }
      let local = self.picture.convert(point, to: self)
      self.onAgentTap?(local)
    }
    field.onText = { [weak stream] in stream?.type($0) }
    field.onKey = { [weak stream] phase, code in stream?.send(.key(phase, code: code)) }
    field.onFocus = { [weak self] in self?.keyboardChanged?($0) }
    isAccessibilityElement = false
    picture.isAccessibilityElement = true
    picture.accessibilityTraits = [.allowsDirectInteraction]
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func update(
    device: MobileDevice, pictureSize: CGSize?, seed: UIImage?, orientation: String, chrome: MobileDeviceChrome?,
    chromeRead: Bool, keyboard: Bool, agentUsing: Bool = false
  ) {
    let fallback = device.platform == .ios ? CGSize(width: 1179, height: 2556) : CGSize(width: 1080, height: 2400)
    let size = pictureSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? fallback
    if size != self.pictureSize || orientation != self.orientation {
      self.pictureSize = size
      self.orientation = orientation
      setNeedsLayout()
    }
    if chrome != self.chrome {
      self.chrome = chrome
      chromeViews.forEach { $0.removeFromSuperview() }
      chromeViews = (chrome?.pictures ?? []).map { UIImageView(image: UIImage(data: $0.png)) }
      for view in chromeViews { shell.insertSubview(view, belowSubview: picture) }
      setNeedsLayout()
    }
    self.agentUsing = agentUsing
    picture.blocksForAgent = agentUsing
    applyAgentHalo()
    shell.isHidden = device.platform == .ios && device.kind == .simulator && !chromeRead
    seedView.image = seed
    seedView.isHidden = seed == nil
    picture.takesTwoFingers = device.takesTwoFingers
    picture.isUserInteractionEnabled = device.input || agentUsing
    picture.accessibilityLabel = String(localized: "Screen of \(device.name)")
    field.accessibilityLabel = String(localized: "Keyboard for \(device.name)")
    update(keyboard: keyboard && device.input && !agentUsing)
  }

  private func applyAgentHalo() {
    if agentUsing {
      let orange = UIColor(Palette.paneAgent)
      shell.layer.shadowColor = orange.cgColor
      shell.layer.shadowOpacity = 0.55
      shell.layer.shadowRadius = 16
      shell.layer.shadowOffset = .zero
      body.layer.borderColor = orange.withAlphaComponent(0.9).cgColor
      body.layer.borderWidth = 2
    } else {
      shell.layer.shadowOpacity = 0
      shell.layer.shadowRadius = 0
      body.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
      body.layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
    }
  }

  func update(keyboard: Bool) {
    guard keyboard != field.isFirstResponder else { return }
    if keyboard {
      // Only once the view is in a window can the field take the keyboard.
      DispatchQueue.main.async { [field] in _ = field.becomeFirstResponder() }
    } else {
      _ = field.resignFirstResponder()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let layout = deviceLayout()
    let shown =
      abs(layout.turn) == 90 ? CGSize(width: layout.size.height, height: layout.size.width) : layout.size
    let room = bounds.insetBy(dx: 12, dy: 12)
    let scale = max(0, min(room.width / shown.width, room.height / shown.height))
    let scaled = { (rect: CGRect) in
      CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }
    shell.transform = .identity
    shell.bounds = CGRect(x: 0, y: 0, width: layout.size.width * scale, height: layout.size.height * scale)
    shell.center = CGPoint(x: bounds.midX, y: bounds.midY)
    shell.transform = CGAffineTransform(rotationAngle: layout.turn * .pi / 180)
    body.isHidden = layout.body == nil
    body.frame = shell.bounds
    body.layer.cornerRadius = (layout.body ?? 0) * scale
    applyAgentHalo()
    for (view, chromePicture) in zip(chromeViews, chrome?.pictures ?? []) {
      let rect = chromePicture.rect
      view.frame = scaled(CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height))
    }
    picture.frame = scaled(layout.screen)
    roundCorners(of: picture, radii: layout.radii.map { $0 * scale })
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    stream.decoder.layer.frame = picture.bounds
    CATransaction.commit()
    seedView.frame = picture.bounds
    // Just under the device, outside it so it never takes a touch, where an input method's
    // candidates show with a hardware keyboard.
    field.frame = CGRect(x: bounds.midX, y: shell.center.y + shown.height * scale / 2 + 2, width: 1, height: 1)
  }

  private func deviceLayout() -> Layout {
    let turn = Self.turn(orientation, picture: pictureSize)
    if let chrome {
      let screen = chrome.screen
      return Layout(
        size: CGSize(width: chrome.width, height: chrome.height),
        screen: CGRect(x: screen.x, y: screen.y, width: screen.width, height: screen.height),
        radii: chrome.radii.map { CGFloat($0) }, turn: turn, body: nil)
    }
    let short = min(pictureSize.width, pictureSize.height)
    let bezel = short * Self.plainBezel
    let corner = short * Self.plainCorner
    return Layout(
      size: CGSize(width: pictureSize.width + bezel * 2, height: pictureSize.height + bezel * 2),
      screen: CGRect(x: bezel, y: bezel, width: pictureSize.width, height: pictureSize.height),
      radii: [corner, corner, corner, corner], turn: turn, body: corner + bezel)
  }

  /// How far the device turns: a simulator's picture stays portrait when it rotates, while an
  /// Android picture already arrives turned.
  private static func turn(_ orientation: String, picture: CGSize) -> CGFloat {
    guard picture.width <= picture.height else { return 0 }
    switch orientation {
    case "landscape_left": return 90
    case "landscape_right": return -90
    case "portrait_upside_down": return 180
    default: return 0
    }
  }

  /// Rounds the screen's corners, each its own when the frame gives them different radii.
  private func roundCorners(of view: UIView, radii: [CGFloat]) {
    guard radii.count == 4, Set(radii).count > 1 else {
      view.layer.mask = nil
      view.layer.cornerRadius = radii.first ?? 0
      return
    }
    view.layer.cornerRadius = 0
    let rect = view.bounds
    let path = CGMutablePath()
    let limit = min(rect.width, rect.height) / 2
    let (topLeft, topRight, bottomRight, bottomLeft) = (
      min(radii[0], limit), min(radii[1], limit), min(radii[2], limit), min(radii[3], limit)
    )
    path.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
    path.addArc(
      tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY),
      radius: topRight)
    path.addArc(
      tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY),
      radius: bottomRight)
    path.addArc(
      tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY),
      radius: bottomLeft)
    path.addArc(
      tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY),
      radius: topLeft)
    path.closeSubpath()
    let mask = view.layer.mask as? CAShapeLayer ?? CAShapeLayer()
    mask.path = path
    view.layer.mask = mask
  }
}

/// The picture, where each touch is a finger on the device: the first finger always, a second one
/// where the device takes two.
final class DevicePictureView: UIView {
  var takesTwoFingers = false
  var blocksForAgent = false
  var onTouch: ((MobileDeviceInput.TouchPhase, Double, Double, Int) -> Void)?
  var onBlockedTap: ((CGPoint) -> Void)?
  private var fingers: [ObjectIdentifier: Int] = [:]

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    if blocksForAgent {
      if let touch = touches.first {
        onBlockedTap?(touch.location(in: self))
      }
      return
    }
    for touch in touches {
      let used = Set(fingers.values)
      guard let finger = [0, 1].first(where: { !used.contains($0) && ($0 == 0 || takesTwoFingers) }) else { continue }
      fingers[ObjectIdentifier(touch)] = finger
      report(.begin, touch, finger)
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      if let finger = fingers[ObjectIdentifier(touch)] { report(.move, touch, finger) }
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

  private func lift(_ touches: Set<UITouch>) {
    for touch in touches {
      guard let finger = fingers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
      report(.end, touch, finger)
    }
  }

  /// The point within the screen as it is shown, turned with the device; the host maps it to the
  /// device's own orientation.
  private func report(_ phase: MobileDeviceInput.TouchPhase, _ touch: UITouch, _ finger: Int) {
    let box = convert(bounds, to: nil)
    guard box.width > 0, box.height > 0 else { return }
    let point = touch.location(in: nil)
    onTouch?(phase, Double((point.x - box.minX) / box.width), Double((point.y - box.minY) / box.height), finger)
  }
}

/// Takes the system keyboard for the device: committed text goes as text, so input methods such
/// as Chinese compose as usual, and Return, Backspace and a hardware keyboard's other keys that are
/// not text go as keys. The field keeps nothing.
final class DeviceKeyboardField: UITextField, UITextFieldDelegate {
  var onText: ((String) -> Void)?
  var onKey: ((MobileDeviceInput.KeyPhase, String) -> Void)?
  var onFocus: ((Bool) -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    smartQuotesType = .no
    smartDashesType = .no
    smartInsertDeleteType = .no
    inlinePredictionType = .no
    tintColor = .clear
    textColor = .clear
    delegate = self
    addTarget(self, action: #selector(edited), for: .editingChanged)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func edited() {
    guard markedTextRange == nil, let text, !text.isEmpty else { return }
    self.text = ""
    onText?(text)
  }

  override func deleteBackward() {
    guard markedTextRange == nil, text?.isEmpty ?? true else { return super.deleteBackward() }
    press("Backspace")
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    // While an input method composes, Return is the input method's.
    guard markedTextRange == nil else { return true }
    press("Enter")
    return false
  }

  func textFieldDidBeginEditing(_ textField: UITextField) { onFocus?(true) }
  func textFieldDidEndEditing(_ textField: UITextField) { onFocus?(false) }

  private func press(_ code: String) {
    onKey?(.down, code)
    onKey?(.up, code)
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = keys(presses, .down)
    if !rest.isEmpty { super.pressesBegan(rest, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = keys(presses, .up)
    if !rest.isEmpty { super.pressesEnded(rest, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = keys(presses, .up)
    if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
  }

  /// Sends a hardware keyboard's keys that are not text; the presses left are the field's. While
  /// an input method composes, its arrows pick candidates instead.
  private func keys(_ presses: Set<UIPress>, _ phase: MobileDeviceInput.KeyPhase) -> Set<UIPress> {
    guard markedTextRange == nil else { return presses }
    var rest = Set<UIPress>()
    for press in presses {
      if let key = press.key, key.modifierFlags.isDisjoint(with: [.command, .control]), let code = Self.code(key) {
        onKey?(phase, code)
      } else {
        rest.insert(press)
      }
    }
    return rest
  }

  /// The `KeyboardEvent.code` of a key that is not text.
  private static func code(_ key: UIKey) -> String? {
    switch key.keyCode {
    case .keyboardUpArrow: "ArrowUp"
    case .keyboardDownArrow: "ArrowDown"
    case .keyboardLeftArrow: "ArrowLeft"
    case .keyboardRightArrow: "ArrowRight"
    case .keyboardEscape: "Escape"
    case .keyboardTab: "Tab"
    case .keyboardDeleteForward: "Delete"
    case .keyboardHome: "Home"
    case .keyboardEnd: "End"
    case .keyboardPageUp: "PageUp"
    case .keyboardPageDown: "PageDown"
    default: nil
    }
  }
}
