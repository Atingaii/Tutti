import Foundation
import Testing

@testable import KettuKit

#if canImport(UIKit)
  import UIKit
#endif

@Suite("PlainText IME sync state")
struct PlainTextSyncTests {
  @Test("Clears active IME composition when Send empties the binding")
  func clearsMarkedTextOnExternalSend() {
    var sync = PlainTextSyncState()

    // User types Chinese pinyin inline while markedTextRange is active.
    sync.noteViewTextChanged("ni")
    #expect(sync.reconcile(viewText: "ni", bindingText: "ni", isComposing: true) == .none)

    sync.noteViewTextChanged("你好")
    #expect(sync.reconcile(viewText: "你好", bindingText: "你好", isComposing: true) == .none)

    // User taps Send without confirming the IME candidate; model.draft resets to empty.
    let action = sync.reconcile(viewText: "你好", bindingText: "", isComposing: true)
    #expect(action == .unmarkAndReplace(""))
    #expect(sync.lastSyncedText == "")

    // Subsequent IME composition starts cleanly from the empty box.
    sync.noteViewTextChanged("世")
    #expect(sync.reconcile(viewText: "世", bindingText: "世", isComposing: true) == .none)
  }

  @Test("Preserves active IME composition when view is ahead of an unchanged binding")
  func preservesLiveCompositionAgainstStaleSnapshot() {
    var sync = PlainTextSyncState()

    sync.noteViewTextChanged("你")
    #expect(sync.reconcile(viewText: "你", bindingText: "你", isComposing: true) == .none)

    // Suppose a SwiftUI re-render fires with the previous binding value before the next delegate tick.
    let action = sync.reconcile(viewText: "你好", bindingText: "你", isComposing: true)
    #expect(action == .none)
    #expect(sync.lastSyncedText == "你")
  }

  @Test("Replaces active IME composition when an external mention or history item overwrites text")
  func replacesMarkedTextOnExternalMutation() {
    var sync = PlainTextSyncState()

    sync.noteViewTextChanged("@文")
    #expect(sync.reconcile(viewText: "@文", bindingText: "@文", isComposing: true) == .none)

    let action = sync.reconcile(viewText: "@文", bindingText: "@README.md ", isComposing: true)
    #expect(action == .unmarkAndReplace("@README.md "))
    #expect(sync.lastSyncedText == "@README.md ")
  }

  @Test("Handles non-composing external replacements and failed-send putBack during new composition")
  func nonComposingAndPutBackTransitions() {
    var sync = PlainTextSyncState()

    // Initial draft restoration when the text view mounts empty.
    #expect(sync.reconcile(viewText: "", bindingText: "saved draft", isComposing: false) == .replace("saved draft"))
    #expect(sync.lastSyncedText == "saved draft")

    // User clears via send while not composing.
    #expect(sync.reconcile(viewText: "saved draft", bindingText: "", isComposing: false) == .replace(""))
    #expect(sync.lastSyncedText == "")

    // User starts typing a new Japanese phrase while the previous send fails and puts back its draft.
    sync.noteViewTextChanged("にほん")
    let putBack = sync.reconcile(viewText: "にほん", bindingText: "saved draft\nにほん", isComposing: true)
    #expect(putBack == .unmarkAndReplace("saved draft\nにほん"))
    #expect(sync.lastSyncedText == "saved draft\nにほん")
  }

  @Test("Clears degenerate empty marked range when external binding changed to empty")
  func unmarksEmptyRangeAfterExternalClear() {
    var sync = PlainTextSyncState()
    sync.noteViewTextChanged("你好")
    #expect(sync.reconcile(viewText: "", bindingText: "", isComposing: true) == .unmarkAndReplace(""))
    #expect(sync.lastSyncedText == "")
  }

  #if canImport(UIKit)
    @MainActor
    @Test("UITextView unmarkText + clear resets markedTextRange, text, and selection cleanly")
    func uiTextViewMarkedTextClearAndResume() {
      let textView = UITextView()
      var sync = PlainTextSyncState()
      var binding = ""
      var isApplyingExternalText = false

      textView.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0))
      #expect(textView.markedTextRange != nil)
      #expect(textView.text == "你好")

      sync.noteViewTextChanged(textView.text ?? "")
      binding = textView.text ?? ""

      // Simulate Send clearing the SwiftUI draft binding while markedTextRange is still non-nil.
      binding = ""
      let action = sync.reconcile(
        viewText: textView.text ?? "",
        bindingText: binding,
        isComposing: textView.markedTextRange != nil
      )
      #expect(action == .unmarkAndReplace(""))

      if case .unmarkAndReplace(let nextText) = action {
        isApplyingExternalText = true
        textView.unmarkText()
        textView.text = nextText
        textView.selectedRange = NSRange(location: (nextText as NSString).length, length: 0)
        isApplyingExternalText = false
      }

      #expect(!isApplyingExternalText)
      #expect(textView.markedTextRange == nil)
      #expect(textView.text == "")
      #expect(textView.selectedRange == NSRange(location: 0, length: 0))

      // Continuing Chinese IME input works immediately afterwards without leftover text.
      textView.setMarkedText("继续", selectedRange: NSRange(location: 2, length: 0))
      #expect(textView.markedTextRange != nil)
      #expect(textView.text == "继续")
      sync.noteViewTextChanged(textView.text ?? "")
      binding = textView.text ?? ""
      #expect(
        sync.reconcile(
          viewText: textView.text ?? "",
          bindingText: binding,
          isComposing: textView.markedTextRange != nil
        ) == .none
      )
    }
  #endif
}
