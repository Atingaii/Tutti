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

  func makeUIView(context: Context) -> TerminalHolder { TerminalHolder() }

  func updateUIView(_ holder: TerminalHolder, context: Context) {
    holder.show(session.view, focus: focus)
  }

  static func dismantleUIView(_ holder: TerminalHolder, coordinator: ()) {
    holder.show(nil, focus: false)
  }
}

/// Holds the terminal above the keyboard and its key bar, whose top the keyboard layout guide
/// knows exactly. The terminal is a whole number of rows tall: with a part row left over,
/// SwiftTerm 1.18 draws the caret off its row.
final class TerminalHolder: UIView {
  private weak var shown: TerminalView?
  private var wantsKeyboard = false
  private var height: NSLayoutConstraint?

  func show(_ view: TerminalView?, focus: Bool) {
    let gained = focus && !wantsKeyboard
    wantsKeyboard = focus
    guard view !== shown else {
      if !focus, shown?.isFirstResponder == true { _ = shown?.resignFirstResponder() }
      // A restarted terminal takes typing again; one the user put the keyboard away from stays so.
      if gained, let shown { _ = shown.becomeFirstResponder() }
      return
    }
    if let shown {
      _ = shown.resignFirstResponder()
      shown.removeFromSuperview()
    }
    shown = view
    height = nil
    guard let view else { return }
    view.translatesAutoresizingMaskIntoConstraints = false
    view.contentInsetAdjustmentBehavior = .never
    addSubview(view)
    let height = view.heightAnchor.constraint(equalToConstant: rowsHeight(for: view))
    self.height = height
    NSLayoutConstraint.activate([
      view.topAnchor.constraint(equalTo: topAnchor),
      view.leadingAnchor.constraint(equalTo: leadingAnchor),
      view.trailingAnchor.constraint(equalTo: trailingAnchor),
      height,
    ])
    if focus {
      // After the view is in the window, or it cannot take the keyboard.
      DispatchQueue.main.async { _ = view.becomeFirstResponder() }
    }
  }

  override func layoutSubviews() {
    if let shown, let height {
      let rows = rowsHeight(for: shown)
      if abs(height.constant - rows) > 0.5 { height.constant = rows }
    }
    super.layoutSubviews()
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
