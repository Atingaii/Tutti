import KettuKit
import KettuTerminal
import SwiftUI
import UIKit

/// The shown terminal's SwiftTerm view. Switching tabs swaps the view in place; each terminal
/// keeps its own, with its scrollback.
struct TerminalScreen: UIViewRepresentable {
  let session: TerminalSession
  /// Takes the keyboard: the terminal accepts typing.
  var focus: Bool
  /// Waits for Face ID, so nothing may type into it.
  let locked: Bool

  func makeUIView(context: Context) -> TerminalHolder { TerminalHolder() }

  func updateUIView(_ holder: TerminalHolder, context: Context) {
    holder.show(session.view, focus: focus, locked: locked)
  }

  static func dismantleUIView(_ holder: TerminalHolder, coordinator: ()) {
    holder.show(nil, focus: false, locked: false)
  }
}

/// A terminal's view. While it is locked it cannot take the keyboard, whoever asks for it, since what
/// is typed goes to the computer's shell.
///
/// There is one for each terminal, and more than one page can hold it for a moment: when an iPad is
/// turned or its window gets another width, the next page comes before the old one goes, and a page
/// may come only to go again. It is on the one that came last of those on the screen, and goes back
/// to the one before when that one goes.
final class LockableTerminalView: TerminalView {
  private struct Place {
    weak var holder: TerminalHolder?
  }

  var isLocked = false
  private var places: [Place] = []
  /// Its rows together. There is one, which is the terminal's own: a page can be gone before it could
  /// take its height off, and the terminal would keep it.
  fileprivate lazy var rowsHeight = heightAnchor.constraint(equalToConstant: 0)

  override var canBecomeFirstResponder: Bool { !isLocked && super.canBecomeFirstResponder }

  fileprivate func come(to holder: TerminalHolder) {
    places.removeAll { $0.holder == nil || $0.holder === holder }
    places.append(Place(holder: holder))
    settle()
  }

  fileprivate func leave(_ holder: TerminalHolder) {
    places.removeAll { $0.holder == nil || $0.holder === holder }
    if superview === holder {
      _ = resignFirstResponder()
      removeFromSuperview()
    }
    settle()
  }

  /// Moves to the page it belongs on now.
  fileprivate func settle() {
    let holders = places.compactMap(\.holder)
    guard let next = holders.last(where: { $0.window != nil }) ?? holders.last, superview !== next else { return }
    next.take(self)
  }
}

/// Holds the terminal above the keyboard and its key bar, whose top the keyboard layout guide
/// knows exactly. The terminal is a whole number of rows tall: with a part row left over,
/// SwiftTerm 1.18 draws the caret off its row.
final class TerminalHolder: UIView {
  private weak var shown: LockableTerminalView?
  private var wantsKeyboard = false
  private var locked = false
  private let space = KeyboardSpace()

  override init(frame: CGRect) {
    super.init(frame: frame)
    // The keyboard's guide moves without a layout of this view, and after the one a turned device
    // brings. This view ends at the guide, so it is laid out whenever the guide moves.
    space.isUserInteractionEnabled = false
    space.translatesAutoresizingMaskIntoConstraints = false
    space.onLayout = { [weak self] in self?.fitRows() }
    addSubview(space)
    let end = space.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor)
    // Gives way when the guide is above this view.
    end.priority = .defaultHigh
    NSLayoutConstraint.activate([
      space.topAnchor.constraint(equalTo: topAnchor),
      space.leadingAnchor.constraint(equalTo: leadingAnchor),
      space.widthAnchor.constraint(equalToConstant: 1),
      space.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
      end,
    ])
  }

  required init?(coder: NSCoder) { nil }

  func show(_ view: LockableTerminalView?, focus: Bool, locked: Bool) {
    let gained = focus && !wantsKeyboard
    wantsKeyboard = focus
    self.locked = locked
    guard view === shown else {
      let old = shown
      shown = view
      old?.leave(self)
      view?.come(to: self)
      return
    }
    // While another page has it, that page says whether it is locked and takes the keyboard.
    guard let shown, shown.superview === self else { return }
    shown.isLocked = locked
    if !focus, shown.isFirstResponder { _ = shown.resignFirstResponder() }
    // A restarted terminal takes typing again; one the user put the keyboard away from stays so.
    if gained { _ = shown.becomeFirstResponder() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    shown?.settle()
  }

  /// Puts the terminal on this page.
  fileprivate func take(_ view: LockableTerminalView) {
    view.isLocked = locked
    if !wantsKeyboard, view.isFirstResponder { _ = view.resignFirstResponder() }
    view.translatesAutoresizingMaskIntoConstraints = false
    view.contentInsetAdjustmentBehavior = .never
    addSubview(view)
    view.rowsHeight.constant = rowsHeight(for: view)
    NSLayoutConstraint.activate([
      view.topAnchor.constraint(equalTo: topAnchor),
      view.leadingAnchor.constraint(equalTo: leadingAnchor),
      view.trailingAnchor.constraint(equalTo: trailingAnchor),
      view.rowsHeight,
    ])
    if wantsKeyboard {
      // After the view is in the window, or it cannot take the keyboard. By then the page may have been
      // locked, show another terminal, or have given this one to another page.
      DispatchQueue.main.async { [weak self, weak view] in
        guard let self, let view, wantsKeyboard, shown === view, view.superview === self else { return }
        _ = view.becomeFirstResponder()
      }
    }
  }

  override func layoutSubviews() {
    fitRows()
    super.layoutSubviews()
  }

  private func fitRows() {
    guard let shown, shown.superview === self else { return }
    let rows = rowsHeight(for: shown)
    if abs(shown.rowsHeight.constant - rows) > 0.5 { shown.rowsHeight.constant = rows }
  }

  /// The space above the keyboard, less a margin the key bar's band reaches into, in whole rows.
  private func rowsHeight(for view: TerminalView) -> CGFloat {
    let boundsHeight = GeometrySafety.nonNegativeFinite(bounds.height)
    let keyboardFrame = keyboardLayoutGuide.layoutFrame
    let keyboardTop =
      GeometrySafety.isValidRect(keyboardFrame)
      ? GeometrySafety.nonNegativeFinite(keyboardFrame.minY - 10)
      : boundsHeight
    let available = max(0, min(boundsHeight, keyboardTop))
    let scale = traitCollection.displayScale
    guard let cell = view.cellSizeInPixels(source: view.getTerminal()),
      cell.height > 0, scale.isFinite, scale > 0
    else {
      return available
    }
    let row = CGFloat(cell.height) / scale
    guard row.isFinite, row > 0 else { return available }
    return floor(available / row) * row
  }
}

/// Tells when it was laid out.
private final class KeyboardSpace: UIView {
  var onLayout: (() -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onLayout?()
  }
}
