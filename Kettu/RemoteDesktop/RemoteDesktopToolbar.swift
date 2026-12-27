import KettuKit
import SwiftUI
import UIKit

/// What the fingers do on a computer's screen: move the pointer like on a trackpad or tap in place,
/// type, copy and paste, and which display they are on. The keyboard brings a row of the computer's
/// own keys and a field for text over the bar. A modifier tapped once goes with the next key or
/// click, and tapped twice stays down until tapped again.
struct RemoteDesktopToolbar: View {
  let stream: RemoteDesktopStream
  @Binding var touchMode: RemoteDesktopTouchMode
  /// Everything but the picture is put away.
  let bare: Bool
  @Binding var imeBarVisible: Bool

  @State private var imeDraft = ""
  @State private var imeFocused = false

  var body: some View {
    VStack(spacing: 8) {
      if imeBarVisible && stream.canControl {
        VStack(spacing: 8) {
          keysStrip
          imeInputBar
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
      if !bare && !imeFocused {
        bar.transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 8)
    .animation(.snappy(duration: 0.24), value: imeBarVisible)
    .animation(.snappy(duration: 0.24), value: imeFocused)
    .onChange(of: stream.canControl) { _, canControl in
      if !canControl { hideKeyboard() }
    }
    .onChange(of: imeBarVisible) { _, shown in
      if !shown { imeFocused = false }
    }
  }

  // MARK: - The bar

  private var bar: some View {
    HStack(spacing: 0) {
      item(.cursor, Text("Trackpad"), on: touchMode == .trackpad) { touchMode = .trackpad }
      item(.hand, Text("Touch"), on: touchMode == .direct) { touchMode = .direct }
      item(.keyboard, Text("Keyboard"), on: imeBarVisible) {
        imeBarVisible.toggle()
        imeFocused = imeBarVisible
      }
      .disabled(!stream.canControl)
      .opacity(stream.canControl ? 1 : 0.4)
      PopButton(items: {
        [
          .row(String(localized: "Copy there"), icon: .copy) { stream.sendMacro(.copy) },
          .row(String(localized: "Paste there"), icon: .doc) { stream.sendMacro(.paste) },
          .row(String(localized: "Undo there"), icon: .undo) { stream.sendMacro(.undo) },
        ]
      }) {
        face(.copy, Text("Clipboard"), on: false)
      }
      .buttonStyle(.plain)
      .disabled(!stream.canControl)
      .opacity(stream.canControl ? 1 : 0.4)
      if stream.displays.count > 1 {
        PopButton(items: {
          stream.displays.map { display in
            .row(
              display.name.isEmpty ? String(localized: "Display \(display.index + 1)") : display.name, icon: .computer,
              on: display.index == stream.activeDisplayIndex
            ) { stream.selectDisplay(display.index) }
          }
        }) {
          face(.computer, Text("Displays"), on: false, busy: stream.isSwitchingDisplay)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(5)
    .frame(maxWidth: 480)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true, fallback: .darkOverlay)
  }

  private func item(_ icon: ImageResource, _ title: Text, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) { face(icon, title, on: on) }
      .buttonStyle(.plain)
      .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func face(_ icon: ImageResource, _ title: Text, on: Bool, busy: Bool = false) -> some View {
    VStack(spacing: 4) {
      if busy {
        ProgressView().controlSize(.small).tint(.white).frame(height: 21)
      } else {
        Image(icon: icon).font(Typography.icon(20)).frame(height: 21)
      }
      title.font(Typography.scaled(11, relativeTo: .caption2)).lineLimit(1).minimumScaleFactor(0.8)
    }
    .foregroundStyle(.white.opacity(on ? 1 : 0.74))
    .frame(maxWidth: .infinity, minHeight: 52)
    .background(Color.white.opacity(on ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
    .contentShape(Rectangle())
  }

  private func hideKeyboard() {
    imeFocused = false
    imeBarVisible = false
  }

  // MARK: - Keys

  private var keysStrip: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 6) {
        ForEach(Self.orderedModifiers(macOS: stream.hostIsMacOS), id: \.self) { mod in
          modifierButton(mod)
        }

        dividerPill

        specialKeyButton("Esc", code: "Escape", accessibility: "Escape")
        specialKeyButton("Tab", code: "Tab", accessibility: "Tab")
        specialKeyButton("⏎", code: "Enter", accessibility: "Return")
        specialKeyButton("⌫", code: "Backspace", accessibility: "Backspace", repeats: true)

        dividerPill

        arrowKeyButton(.arrowLeft, code: "ArrowLeft", accessibility: "Left arrow")
        arrowKeyButton(.arrowUp, code: "ArrowUp", accessibility: "Up arrow")
        arrowKeyButton(.arrowDown, code: "ArrowDown", accessibility: "Down arrow")
        arrowKeyButton(.arrowRight, code: "ArrowRight", accessibility: "Right arrow")
      }
      .padding(.horizontal, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func modifierButton(_ modifier: RemoteDesktopModifier) -> some View {
    let state = stream.stickyModifiers.state(for: modifier)
    let isOn = state != .off
    let isLocked = state == .locked
    let glyph = Self.modifierGlyph(modifier, macOS: stream.hostIsMacOS)
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

    return Button {
      UIDevice.current.playInputClick()
      stream.stickyModifiers.tap(modifier, at: ProcessInfo.processInfo.systemUptime)
    } label: {
      ZStack(alignment: .topTrailing) {
        Text(verbatim: glyph)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(.white)
          .frame(minWidth: 38, minHeight: 40)
          .padding(.horizontal, 5)
          .background {
            if isLocked {
              shape.fill(Palette.switchOn)
            } else if isOn {
              shape.fill(Palette.switchOn.opacity(0.75))
            } else {
              shape.fill(Color.white.opacity(0.11))
            }
          }
          .overlay {
            shape.strokeBorder(
              isOn ? Color.white.opacity(0.55) : Color.white.opacity(0.16),
              lineWidth: isLocked ? 1.25 : 0.75
            )
          }
        if isLocked {
          Circle()
            .fill(.white)
            .frame(width: 5, height: 5)
            .padding(4)
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Self.modifierAccessibilityName(modifier))
    .accessibilityValue(
      isLocked ? String(localized: "Locked") : isOn ? String(localized: "Active") : String(localized: "Off")
    )
    .accessibilityHint(String(localized: "Tap for next key or click. Double-tap to lock."))
  }

  private func specialKeyButton(
    _ title: String,
    code: String,
    accessibility: LocalizedStringKey,
    repeats: Bool = false
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return Button {
      UIDevice.current.playInputClick()
      stream.sendKey(code: code, action: .press)
    } label: {
      Text(verbatim: title)
        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 9)
        .frame(minWidth: 38, minHeight: 40)
        .background(shape.fill(Color.white.opacity(0.11)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
    }
    .buttonStyle(.plain)
    .buttonRepeatBehavior(repeats ? .enabled : .disabled)
    .accessibilityLabel(accessibility)
  }

  private func arrowKeyButton(
    _ icon: ImageResource,
    code: String,
    accessibility: LocalizedStringKey
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return Button {
      UIDevice.current.playInputClick()
      stream.sendKey(code: code, action: .press)
    } label: {
      Image(icon: icon)
        .font(Typography.icon(13.5, .semibold))
        .foregroundStyle(.white.opacity(0.95))
        .frame(width: 38, height: 40)
        .background(shape.fill(Color.white.opacity(0.11)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
    }
    .buttonStyle(.plain)
    .buttonRepeatBehavior(.enabled)
    .accessibilityLabel(accessibility)
  }

  private var dividerPill: some View {
    Rectangle()
      .fill(Color.white.opacity(0.18))
      .frame(width: 1, height: 18)
      .padding(.horizontal, 2)
  }

  // MARK: - Text

  private var imeInputBar: some View {
    HStack(spacing: 8) {
      RemoteDesktopIMEField(
        text: $imeDraft,
        isFocused: $imeFocused,
        placeholder: String(localized: "Type or dictate text to send…"),
        onSendText: { text in
          stream.sendText(text)
        },
        onEmptyBackspace: {
          stream.sendKey(code: "Backspace", action: .press)
        },
        onEmptyReturn: {
          stream.sendKey(code: "Enter", action: .press)
        },
        onHardwareKey: { code, action, modifiers in
          stream.sendKey(code: code, action: action, extraModifiers: modifiers, applyStickyModifiers: true)
        }
      )
      .frame(height: 34)

      if !imeDraft.isEmpty {
        Button {
          let payload = imeDraft
          imeDraft = ""
          stream.sendText(payload)
        } label: {
          HStack(spacing: 4) {
            Image(icon: .send)
              .font(Typography.icon(13, .semibold))
            Text("Send")
              .font(Typography.scaled(13, .semibold, relativeTo: .caption))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 12)
          .frame(height: 30)
          .background(Palette.switchOn, in: Capsule())
        }
        .buttonStyle(.plain)
      }

      Button(action: hideKeyboard) {
        Image(icon: .close)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(.white.opacity(0.78))
          .frame(width: 32, height: 32)
          .background(Color.white.opacity(0.12), in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Hide keyboard")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
  }

  // MARK: - Glyphs

  private static func orderedModifiers(macOS: Bool) -> [RemoteDesktopModifier] {
    macOS ? [.meta, .alt, .ctrl, .shift] : [.ctrl, .alt, .shift, .meta]
  }

  private static func modifierGlyph(_ modifier: RemoteDesktopModifier, macOS: Bool) -> String {
    switch modifier {
    case .meta: macOS ? "⌘" : "⊞"
    case .alt: macOS ? "⌥" : "Alt"
    case .ctrl: macOS ? "⌃" : "Ctrl"
    case .shift: "⇧"
    }
  }

  private static func modifierAccessibilityName(_ modifier: RemoteDesktopModifier) -> String {
    switch modifier {
    case .meta: String(localized: "Command")
    case .alt: String(localized: "Option")
    case .ctrl: String(localized: "Control")
    case .shift: String(localized: "Shift")
    }
  }
}

/// Native `UITextField` wrapper built specifically for multi-character IME composition (e.g.
/// Chinese Pinyin and iOS dictation) plus instant Backspace/Enter and hardware-keyboard forwarding.
private struct RemoteDesktopIMEField: UIViewRepresentable {
  @Binding var text: String
  @Binding var isFocused: Bool
  let placeholder: String
  let onSendText: (String) -> Void
  let onEmptyBackspace: () -> Void
  let onEmptyReturn: () -> Void
  let onHardwareKey: (String, RemoteDesktopInputEvent.KeyAction, [RemoteDesktopModifier]) -> Void

  func makeUIView(context: Context) -> IMEInputTextField {
    let field = IMEInputTextField()
    field.delegate = context.coordinator
    field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
    field.textColor = .white
    field.tintColor = UIColor(Palette.switchOn)
    field.font = UIFont.systemFont(ofSize: 15)
    field.returnKeyType = .send
    field.enablesReturnKeyAutomatically = false
    field.autocorrectionType = .default
    field.autocapitalizationType = .none
    field.attributedPlaceholder = NSAttributedString(
      string: placeholder,
      attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.48)]
    )
    field.onEmptyBackspace = onEmptyBackspace
    field.onHardwareKey = onHardwareKey
    return field
  }

  func updateUIView(_ field: IMEInputTextField, context: Context) {
    context.coordinator.parent = self
    field.onEmptyBackspace = onEmptyBackspace
    field.onHardwareKey = onHardwareKey
    if field.markedTextRange == nil, field.text != text {
      field.text = text
    }
    if isFocused && !field.isFirstResponder {
      DispatchQueue.main.async { [weak field] in
        _ = field?.becomeFirstResponder()
      }
    } else if !isFocused && field.isFirstResponder {
      _ = field.resignFirstResponder()
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  final class Coordinator: NSObject, UITextFieldDelegate {
    var parent: RemoteDesktopIMEField

    init(parent: RemoteDesktopIMEField) {
      self.parent = parent
    }

    @objc func textChanged(_ sender: UITextField) {
      let current = sender.text ?? ""
      if parent.text != current {
        parent.text = current
      }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
      if !parent.isFocused { parent.isFocused = true }
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
      if parent.isFocused { parent.isFocused = false }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
      // Allow an active IME composition to commit its candidates first.
      guard textField.markedTextRange == nil else { return true }
      let draft = textField.text ?? ""
      if draft.isEmpty {
        parent.onEmptyReturn()
      } else {
        textField.text = ""
        parent.text = ""
        parent.onSendText(draft)
      }
      return false
    }
  }
}

private final class IMEInputTextField: UITextField {
  var onEmptyBackspace: (() -> Void)?
  var onHardwareKey: ((String, RemoteDesktopInputEvent.KeyAction, [RemoteDesktopModifier]) -> Void)?

  override func deleteBackward() {
    if markedTextRange == nil && (text?.isEmpty ?? true) {
      onEmptyBackspace?()
      return
    }
    super.deleteBackward()
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let remaining = forwardHardwareKeys(presses, action: .down)
    if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let remaining = forwardHardwareKeys(presses, action: .up)
    if !remaining.isEmpty { super.pressesEnded(remaining, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let remaining = forwardHardwareKeys(presses, action: .up)
    if !remaining.isEmpty { super.pressesCancelled(remaining, with: event) }
  }

  private func forwardHardwareKeys(
    _ presses: Set<UIPress>,
    action: RemoteDesktopInputEvent.KeyAction
  ) -> Set<UIPress> {
    guard markedTextRange == nil else { return presses }
    var remaining = Set<UIPress>()
    for press in presses {
      guard let key = press.key, let code = Self.specialCode(key) else {
        remaining.insert(press)
        continue
      }
      var mods: [RemoteDesktopModifier] = []
      if key.modifierFlags.contains(.command) { mods.append(.meta) }
      if key.modifierFlags.contains(.control) { mods.append(.ctrl) }
      if key.modifierFlags.contains(.alternate) { mods.append(.alt) }
      if key.modifierFlags.contains(.shift) { mods.append(.shift) }
      onHardwareKey?(code, action, mods)
    }
    return remaining
  }

  private static func specialCode(_ key: UIKey) -> String? {
    switch key.keyCode {
    case .keyboardEscape: "Escape"
    case .keyboardTab: "Tab"
    case .keyboardUpArrow: "ArrowUp"
    case .keyboardDownArrow: "ArrowDown"
    case .keyboardLeftArrow: "ArrowLeft"
    case .keyboardRightArrow: "ArrowRight"
    case .keyboardDeleteForward: "Delete"
    case .keyboardHome: "Home"
    case .keyboardEnd: "End"
    case .keyboardPageUp: "PageUp"
    case .keyboardPageDown: "PageDown"
    default: nil
    }
  }
}
