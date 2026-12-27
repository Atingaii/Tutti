import KettuTerminal
import Observation
import SwiftUI
import UIKit

/// The keys a phone keyboard lacks, in a row above it that scrolls sideways: Esc, Tab, Ctrl and
/// Alt, the arrows and the symbols a shell needs. SwiftTerm's own accessory has a fixed
/// layout with no Alt or symbols, so the bar is its own input accessory view.
final class KeyBarHost: UIInputView, UIInputViewAudioFeedback {
  private let state = KeyBarState()
  private let hosting: UIHostingController<KeyBar>
  private weak var terminal: TerminalView?
  private var observers: [NSObjectProtocol] = []

  init(terminal: TerminalView) {
    // 通过弱引用盒传递 TerminalView，彻底打破 TerminalView → KeyBarHost → UIHostingController → KeyBar → TerminalView 强引用环。
    let ref = TerminalRef(terminal)
    hosting = UIHostingController(rootView: KeyBar(terminalRef: ref, state: state))
    super.init(frame: CGRect(x: 0, y: 0, width: 0, height: KeyBar.height), inputViewStyle: .default)
    allowsSelfSizing = true
    hosting.view.backgroundColor = .clear
    // Its content would make room for the Home indicator, which the keyboard covers, and then stand
    // out above the bar over the terminal's last line.
    hosting.safeAreaRegions = []
    hosting.view.translatesAutoresizingMaskIntoConstraints = false
    addSubview(hosting.view)
    NSLayoutConstraint.activate([
      hosting.view.leadingAnchor.constraint(equalTo: leadingAnchor),
      hosting.view.trailingAnchor.constraint(equalTo: trailingAnchor),
      hosting.view.topAnchor.constraint(equalTo: topAnchor),
      hosting.view.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    self.terminal = terminal
    // SwiftTerm turns its modifiers off after the next key; the bar follows.
    for name in [Notification.Name.terminalViewControlModifierReset, .terminalViewMetaModifierReset] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.refresh() }
        })
    }
  }

  private func refresh() {
    // A held Ctrl stays on until it is tapped again.
    if state.ctrlLocked, let terminal, !terminal.controlModifier { terminal.controlModifier = true }
    state.ctrl = terminal?.controlModifier ?? false
    state.alt = terminal?.metaModifier ?? false
  }

  required init?(coder: NSCoder) { nil }

  isolated deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: KeyBar.height)
  }

  var enableInputClicksWhenVisible: Bool { true }
}

/// Whether Ctrl and Alt are on for the next key.
@Observable
final class KeyBarState {
  var ctrl = false
  var alt = false
  /// Ctrl was held, so it stays on past the next key.
  var ctrlLocked = false
}

/// 弱引用 TerminalView 的轻量包装，避免 KeyBar 结构体反向强持有 TerminalView 导致关闭终端后永久内存泄漏。
final class TerminalRef {
  weak var terminal: TerminalView?
  init(_ terminal: TerminalView) { self.terminal = terminal }
}

struct KeyBar: View {
  static let height: CGFloat = 46

  let terminalRef: TerminalRef
  let state: KeyBarState

  private var terminal: TerminalView? { terminalRef.terminal }

  private static let symbols = ["-", "_", ":", "{", "}", "[", "]", "<", ">", "$", "*", "&"]

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 5) {
        key("esc", label: Text("Escape")) { send([0x1b]) }
        key("tab", label: Text("Tab")) { send([0x09]) }
        toggle("ctrl", label: "Control", on: state.ctrl) {
          guard let terminal else { return }
          state.ctrlLocked = false
          terminal.controlModifier.toggle()
          state.ctrl = terminal.controlModifier
        }
        .simultaneousGesture(
          LongPressGesture(minimumDuration: 0.4).onEnded { _ in
            state.ctrlLocked = true
            terminal?.controlModifier = true
            state.ctrl = true
          }
        )
        .accessibilityAction(named: Text("Keep Control on")) {
          state.ctrlLocked = true
          terminal?.controlModifier = true
          state.ctrl = true
        }
        toggle("alt", label: "Alt", on: state.alt) {
          guard let terminal else { return }
          terminal.metaModifier.toggle()
          state.alt = terminal.metaModifier
        }
        ForEach(["~", "|", "/"], id: \.self) { symbol in
          key(symbol, label: Text(verbatim: symbol)) { type(symbol) }
        }
        arrow(.arrowLeft, label: "Left", final: "D")
        arrow(.arrowUp, label: "Up", final: "A")
        arrow(.arrowDown, label: "Down", final: "B")
        arrow(.arrowRight, label: "Right", final: "C")
        ForEach(Self.symbols, id: \.self) { symbol in
          key(symbol, label: Text(verbatim: symbol)) { type(symbol) }
        }
      }
      .padding(.horizontal, 6)
    }
    .scrollIndicators(.hidden)
    .frame(height: Self.height)
    .background(Palette.subtle.mix(with: Palette.app, by: 0.18))
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    // A keyboard's keys keep their size, as the system keyboard's do.
    .dynamicTypeSize(.large)
  }

  private func send(_ bytes: [UInt8]) {
    UIDevice.current.playInputClick()
    terminal?.send(bytes)
  }

  /// Typed as a key would be, so Ctrl and Alt apply to it.
  private func type(_ text: String) {
    UIDevice.current.playInputClick()
    terminal?.insertText(text)
  }

  /// An arrow, in the form the program asked for with application cursor mode.
  private func arrow(_ icon: ImageResource, label: LocalizedStringKey, final: Character) -> some View {
    Button {
      let appCursor = terminal?.getTerminal().applicationCursor ?? false
      let prefix: [UInt8] = appCursor ? [0x1b, 0x4f] : [0x1b, 0x5b]
      send(prefix + [final.asciiValue ?? 0x41])
    } label: {
      Image(icon: icon).font(Typography.icon(15))
    }
    .buttonStyle(KeyStyle(on: false, width: 31))
    .buttonRepeatBehavior(.enabled)
    .accessibilityLabel(label)
  }

  private func key(_ text: String, label: Text, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: text)
    }
    .buttonStyle(KeyStyle(on: false, width: 31))
    .accessibilityLabel(label)
  }

  private func toggle(_ text: String, label: LocalizedStringKey, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: text)
    }
    .buttonStyle(KeyStyle(on: on, width: 31))
    .accessibilityLabel(label)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityHint("Applies to the next key")
  }
}

/// A key on the row: raised like a control, the primary tint while it is on, sunk while pressed.
private struct KeyStyle: ButtonStyle {
  let on: Bool
  let width: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    configuration.label
      .font(.system(size: 13))
      .foregroundStyle(on ? Palette.primaryInk : Palette.ink)
      .padding(.horizontal, 5)
      .frame(minWidth: width, minHeight: 34)
      .background {
        if on {
          shape.fill(Palette.primaryBg)
        } else if configuration.isPressed {
          shape.fill(Palette.lineStrong)
        } else {
          Color.clear.raised(.control, in: shape)
        }
      }
      // The key reaches the row's edges and the gaps, so each is a 44-point target.
      .padding(.vertical, 7)
      .contentShape(Rectangle().inset(by: -3))
  }
}
