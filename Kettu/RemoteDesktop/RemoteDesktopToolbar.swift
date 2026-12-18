import KettuKit
import SwiftUI
import UIKit

/// Collapsible floating dark-glass toolbar & system IME direct-input bar for Remote Desktop:
/// - Expands between a compact edge capsule and a two-row translucent dark glass control bar.
/// - Sticky modifiers (`⌘`, `⌥`, `⌃`, `⇧`): single-tap arms in Kettu Blue (`Palette.switchOn`) and
///   auto-releases after the next key/click; double-tap locks until tapped again.
/// - Direct IME text bar: composes multi-character CJK Pinyin or dictation sentences and sends them
///   atomically via `remoteDesktop.input(.text)` with live Backspace / Enter forwarding.
/// - Quick macros (`Copy`, `Paste`, `Undo`, `Switch App`), quality selector, read-only touch lock,
///   and danger-tinted `Disconnect` button.
struct RemoteDesktopToolbar: View {
  let stream: RemoteDesktopStream
  @Binding var touchMode: RemoteDesktopTouchMode
  @Binding var collapsed: Bool
  @Binding var imeBarVisible: Bool
  @Binding var viewport: RemoteDesktopViewport
  let onDisconnect: () -> Void

  @State private var imeDraft = ""
  @State private var imeFocused = false

  private var isReadOnly: Bool { !stream.canControl }

  var body: some View {
    VStack(spacing: 8) {
      if imeBarVisible && stream.canControl {
        imeInputBar
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }

      if collapsed {
        collapsedCapsule
          .frame(maxWidth: .infinity, alignment: .trailing)
          .transition(.scale(scale: 0.9, anchor: .trailing).combined(with: .opacity))
      } else {
        expandedBar
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
    .animation(.snappy(duration: 0.24), value: collapsed)
    .animation(.snappy(duration: 0.24), value: imeBarVisible)
    .onChange(of: stream.canControl) { _, canControl in
      if !canControl {
        imeFocused = false
        imeBarVisible = false
      }
    }
  }

  // MARK: - Collapsed Edge Capsule

  private var collapsedCapsule: some View {
    HStack(spacing: 4) {
      if stream.stickyModifiers.hasActiveModifiers {
        HStack(spacing: 2) {
          ForEach(stream.stickyModifiers.activeModifiers, id: \.self) { mod in
            Text(verbatim: Self.modifierGlyph(mod, macOS: stream.hostIsMacOS))
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 5)
              .padding(.vertical, 3)
              .background(Palette.switchOn, in: Capsule())
          }
        }
        .padding(.leading, 4)
      }

      if stream.canControl {
        Button {
          imeBarVisible.toggle()
          imeFocused = imeBarVisible
        } label: {
          Image(icon: .keyboard)
            .font(Typography.icon(15, .medium))
            .foregroundStyle(imeBarVisible ? Palette.switchOn : .white.opacity(0.92))
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Keyboard")
      }

      Button {
        collapsed = false
      } label: {
        HStack(spacing: 5) {
          Image(icon: .sliders)
            .font(Typography.icon(14, .medium))
          Text("Controls")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 10)
        .frame(height: 34)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Expand toolbar")
    }
    .padding(.horizontal, 4)
    .frame(height: 40)
    .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
  }

  // MARK: - Expanded Glass Bar

  private var expandedBar: some View {
    VStack(spacing: 8) {
      if !isReadOnly {
        keysStrip
      }
      actionsStrip
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true, fallback: .darkOverlay)
  }

  // MARK: - Row 1: Sticky Modifiers & Special Keys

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
          .frame(minWidth: 36, minHeight: 32)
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
        .frame(minWidth: 36, minHeight: 32)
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
        .frame(width: 34, height: 32)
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

  // MARK: - Row 2: Actions, Macros, Quality, Read-Only & Disconnect

  private var actionsStrip: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 6) {
        if !isReadOnly {
          toolbarPillButton(
            icon: .keyboard,
            title: Text("Keyboard"),
            active: imeBarVisible
          ) {
            imeBarVisible.toggle()
            imeFocused = imeBarVisible
          }

          Menu {
            Button {
              stream.sendMacro(.copy)
            } label: {
              Label(stream.hostIsMacOS ? "Copy (⌘C)" : "Copy (Ctrl+C)", image: .copy)
            }
            Button {
              stream.sendMacro(.paste)
            } label: {
              Label(stream.hostIsMacOS ? "Paste (⌘V)" : "Paste (Ctrl+V)", image: .doc)
            }
            Button {
              stream.sendMacro(.undo)
            } label: {
              Label(stream.hostIsMacOS ? "Undo (⌘Z)" : "Undo (Ctrl+Z)", image: .undo)
            }
            Divider()
            Button {
              stream.sendMacro(.switchApp)
            } label: {
              Label(stream.hostIsMacOS ? "Switch App (⌘Tab)" : "Switch App (Alt+Tab)", image: .apps)
            }
          } label: {
            toolbarPillLabel(icon: .command, title: Text("Shortcuts"), active: false)
          }
          .menuOrder(.fixed)
        }

        toolbarPillButton(
          icon: touchMode == .trackpad ? .cursor : .hand,
          title: touchMode == .trackpad ? Text("Trackpad") : Text("Direct"),
          active: false
        ) {
          touchMode = touchMode == .trackpad ? .direct : .trackpad
        }

        if viewport.scale > 1.01 {
          toolbarPillButton(
            icon: .fit,
            title: Text(verbatim: String(format: "%.1f×", viewport.scale)),
            active: true
          ) {
            viewport.reset()
          }
        }

        Menu {
          Picker(
            "Quality",
            selection: Binding(
              get: { stream.quality },
              set: { stream.setQuality($0) }
            )
          ) {
            Text("Smooth").tag(RemoteDesktopQuality.smooth)
            Text("Auto").tag(RemoteDesktopQuality.auto)
            Text("Crisp").tag(RemoteDesktopQuality.crisp)
            Text("Native").tag(RemoteDesktopQuality.native)
          }
        } label: {
          toolbarPillLabel(icon: .sliders, title: qualityLabel(stream.quality), active: false)
        }
        .menuOrder(.fixed)

        toolbarPillButton(
          icon: stream.touchLocked || stream.mode == .view ? .lock : .eye,
          title: stream.touchLocked || stream.mode == .view ? Text("Read-only") : Text("Lock"),
          active: stream.touchLocked || stream.mode == .view,
          tint: Palette.paneYou
        ) {
          if stream.controlledByAnotherDevice {
            stream.takeOver()
          } else {
            stream.setTouchLocked(!stream.touchLocked)
          }
        }

        if !OrientationLock.supportsFreeRotation() {
          toolbarPillButton(
            icon: .screenRotate,
            title: nil,
            active: false
          ) {
            OrientationLock.toggleOrientation()
          }
          .accessibilityLabel("Rotate screen")
        }

        toolbarPillButton(
          icon: .chevronDown,
          title: nil,
          active: false
        ) {
          imeFocused = false
          imeBarVisible = false
          collapsed = true
        }
        .accessibilityLabel("Collapse toolbar")

        Button(action: onDisconnect) {
          HStack(spacing: 4) {
            Image(icon: .power)
              .font(Typography.icon(13.5, .semibold))
            Text("Disconnect")
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          }
          .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.70))
          .padding(.horizontal, 11)
          .frame(height: 32)
          .background(Palette.dangerStrong.opacity(0.28), in: Capsule())
          .overlay(Capsule().strokeBorder(Palette.dangerStrong.opacity(0.55), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func toolbarPillButton(
    icon: ImageResource,
    title: Text?,
    active: Bool,
    tint: Color = Palette.switchOn,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      toolbarPillLabel(icon: icon, title: title, active: active, tint: tint)
    }
    .buttonStyle(.plain)
  }

  private func toolbarPillLabel(
    icon: ImageResource,
    title: Text?,
    active: Bool,
    tint: Color = Palette.switchOn
  ) -> some View {
    HStack(spacing: 5) {
      Image(icon: icon)
        .font(Typography.icon(13.5, .medium))
      if let title {
        title
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .lineLimit(1)
      }
    }
    .foregroundStyle(.white.opacity(active ? 1.0 : 0.92))
    .padding(.horizontal, title == nil ? 9 : 11)
    .frame(height: 32)
    .background(active ? tint.opacity(0.75) : Color.white.opacity(0.11), in: Capsule())
    .overlay(
      Capsule().strokeBorder(active ? Color.white.opacity(0.45) : Color.white.opacity(0.15), lineWidth: 0.65)
    )
  }

  // MARK: - Direct IME Input Bar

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

      Button {
        imeFocused = false
        imeBarVisible = false
      } label: {
        Image(icon: .close)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(.white.opacity(0.78))
          .frame(width: 28, height: 28)
          .background(Color.white.opacity(0.12), in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Hide keyboard")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
  }

  // MARK: - Labels & Glyphs

  private func qualityLabel(_ quality: RemoteDesktopQuality) -> Text {
    switch quality {
    case .smooth: Text("Smooth")
    case .auto: Text("Auto")
    case .crisp: Text("Crisp")
    case .native: Text("Native")
    }
  }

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
