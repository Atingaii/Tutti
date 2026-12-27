import KettuKit
import SwiftUI
import UIKit

// Text typed for an agent or a shell goes as typed: the keyboard's smart dashes turn `--flag`
// into an em dash, and its smart quotes curl the quotes around an argument. SwiftUI's TextField
// and alert cannot turn either off, so prompts and renames are typed in UIKit's fields.

private extension NSAttributedString.Key {
  /// Marks ranges styled as inline references so incremental diffing can inspect applied spans.
  nonisolated static let plainTextReference = NSAttributedString.Key("KettuPlainTextReference")
  /// Marks ranges styled as live tinted tokens (such as an in-progress `@` mention or `/` command).
  nonisolated static let plainTextTinted = NSAttributedString.Key("KettuPlainTextTinted")
}

/// A growing multi-line field, as `TextField(axis: .vertical)` with `lineLimit(lines)` draws it.
struct PlainTextEditor: View {
  let placeholder: LocalizedStringResource
  @Binding var text: String
  var lines: ClosedRange<Int> = 1...8
  @Binding var isFocused: Bool
  /// A hardware key pressed in the field; true when it was handled, so the field does not insert it.
  var onKey: ((UIKeyboardHIDUsage) -> Bool)?
  /// The color TextField gives its placeholder, unless a design asks for its own.
  var placeholderColor = Color(uiColor: .placeholderText)
  var style = UIFont.TextStyle.body
  /// Words drawn as references, in the accent color, and deleted whole, such as `@report.ts`.
  var references: [String] = []
  /// Words drawn as raised chips with an icon and deleted whole, such as `@report.ts`; web
  /// addresses in the text are drawn as chips too where there are any.
  var chips: [String] = []
  /// Titles a chip shows after its text, by token, such as a pull request's.
  var chipTitles: [String: String] = [:]
  /// A stretch drawn in the accent color but edited as plain text, such as the `@` word being typed.
  var tinted: NSRange?
  /// Where the caret is, in UTF-16 units, as the user moves it.
  var caret: Binding<Int>?
  /// Where to put the caret next, after the text was changed from outside; cleared once it is.
  var moveCaret: Binding<Int?>?
  /// A paste of text, before it goes in; true when it was taken, so nothing is pasted.
  var onPaste: ((String) -> Bool)?
  /// When true, Return submits the message (and the soft keyboard shows a Send key).
  var returnToSend = false
  /// Whether the field currently has submittable content when Return or Cmd+Return is pressed.
  var canSubmit = true
  /// Invoked when the user submits via Return (when `returnToSend` is on) or Cmd+Return.
  var onSubmit: (() -> Void)?
  /// Invoked for Cmd+Return instead of `onSubmit`, where the two differ.
  var onCommandSubmit: (() -> Void)?
  /// Optional next-message suggestion shown in place of `placeholder` while the field is empty.
  var suggestion: String? = nil
  /// Invoked when the user taps the trailing `→|` pill or swipes right on the empty field.
  var onAcceptSuggestion: (() -> Void)? = nil
  /// Invoked from the long-press menu to fill the box and focus the keyboard for editing.
  var onEditSuggestion: (() -> Void)? = nil
  /// Invoked from the long-press menu to send the suggestion immediately.
  var onSendSuggestion: (() -> Void)? = nil
  /// Invoked from the long-press menu to hide the current suggestion until the next turn.
  var onDismissSuggestion: (() -> Void)? = nil

  /// Where each of `words` stands whole in `text`, as references are found.
  static func references(_ words: [String], in text: String) -> [NSRange] {
    PlainTextStylePlanner.wholeWordRanges(of: words, in: text)
  }

  var body: some View {
    let suggestionPreview = PromptSuggestion.previewText(suggestion)
    let suggestionMaxLines = min(PromptSuggestion.maxPreviewLines, lines.upperBound)
    PlainTextView(
      placeholder: String(shown: placeholder), text: $text, lines: lines, style: style, isFocused: $isFocused,
      onKey: onKey, references: references, chips: chips, tinted: tinted, chipTitles: chipTitles, caret: caret,
      moveCaret: moveCaret,
      onPaste: onPaste,
      returnToSend: returnToSend,
      canSubmit: canSubmit,
      onSubmit: onSubmit,
      onCommandSubmit: onCommandSubmit,
      suggestionPreview: suggestionPreview,
      onAcceptSuggestion: onAcceptSuggestion
    )
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .topLeading) {
      if text.isEmpty {
        if let suggestionPreview, let onAcceptSuggestion {
          SuggestionInlineOverlay(
            previewText: suggestionPreview,
            style: style,
            maxLines: suggestionMaxLines,
            color: placeholderColor,
            onAccept: onAcceptSuggestion,
            onEdit: onEditSuggestion ?? onAcceptSuggestion,
            onSendNow: onSendSuggestion ?? onAcceptSuggestion,
            onDismiss: onDismissSuggestion ?? {}
          )
        } else {
          Text(placeholder.shown)
            .font(Font(Typography.preferred(style)))
            .lineLimit(lines.lowerBound)
            .foregroundStyle(placeholderColor)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }
  }
}

private struct PlainTextView: UIViewRepresentable {
  let placeholder: String
  @Binding var text: String
  let lines: ClosedRange<Int>
  let style: UIFont.TextStyle
  @Binding var isFocused: Bool
  let onKey: ((UIKeyboardHIDUsage) -> Bool)?
  let references: [String]
  let chips: [String]
  let tinted: NSRange?
  let chipTitles: [String: String]
  let caret: Binding<Int>?
  let moveCaret: Binding<Int?>?
  let onPaste: ((String) -> Bool)?
  let returnToSend: Bool
  let canSubmit: Bool
  let onSubmit: (() -> Void)?
  let onCommandSubmit: (() -> Void)?
  let suggestionPreview: String?
  let onAcceptSuggestion: (() -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> KeyTextView {
    let view = KeyTextView()
    view.delegate = context.coordinator
    view.textLayoutManager?.delegate = context.coordinator
    view.smartDashesType = .no
    view.smartQuotesType = .no
    view.allowsEditingTextAttributes = false
    view.returnKeyType = (returnToSend && onSubmit != nil) ? .send : .default
    let font = Typography.preferred(style)
    view.font = font
    view.textColor = UIColor(Palette.ink)
    view.tintColor = UIColor(Palette.ink)
    view.typingAttributes = [.font: font, .foregroundColor: UIColor(Palette.ink)]
    view.adjustsFontForContentSizeCategory = true
    view.backgroundColor = .clear
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.installSuggestionSwipe()
    return view
  }

  func updateUIView(_ view: KeyTextView, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    var isComposing = view.markedTextRange != nil

    // Preserve active IME composition during typing, but unmark and replace whenever the SwiftUI
    // binding changes externally (e.g. Send clears the draft while marked text is still active).
    let syncAction = coordinator.syncState.reconcile(
      viewText: view.text ?? "",
      bindingText: text,
      isComposing: isComposing
    )
    var textReplacedExternally = false
    coordinator.noteExternalText(syncAction, over: view.text ?? "")
    switch syncAction {
    case .none:
      break
    case .replace(let nextText):
      coordinator.applyExternalText(nextText, to: view, endComposition: false)
      textReplacedExternally = true
    case .unmarkAndReplace(let nextText):
      coordinator.applyExternalText(nextText, to: view, endComposition: true)
      textReplacedExternally = true
      isComposing = view.markedTextRange != nil
    }

    let enabled = context.environment.isEnabled
    let colorScheme = context.environment.colorScheme
    let isDark = colorScheme == .dark
    let colorChanged =
      coordinator.lastBaseStyle?.enabled != enabled || coordinator.lastBaseStyle?.dark != isDark
    let textColor: UIColor =
      if !colorChanged, let cached = coordinator.baseTypingColor {
        cached
      } else {
        UIColor(enabled ? Palette.ink : Palette.disabled)
      }
    let font = view.font ?? Typography.preferred(style)

    // Only reassign `textColor` / `tintColor` when color inputs actually change and no IME
    // composition is active; setting `UITextView.textColor` writes across the full storage and
    // can reset TextKit 2's viewport scroll offset.
    if !isComposing && colorChanged {
      let savedOffset = view.contentOffset
      view.textColor = textColor
      view.tintColor = UIColor(Palette.ink)
      if view.contentOffset != savedOffset {
        view.setContentOffset(savedOffset, animated: false)
      }
    }

    if view.accessibilityLabel != placeholder {
      view.accessibilityLabel = placeholder
    }
    view.onKey = onKey
    view.onPaste = onPaste
    view.returnToSend = returnToSend
    view.canSubmit = canSubmit
    view.onSubmit = onSubmit
    view.onCommandSubmit = onCommandSubmit
    view.hasSuggestion = suggestionPreview != nil
    view.onAcceptSuggestion = onAcceptSuggestion
    let desiredReturnKey: UIReturnKeyType = (returnToSend && onSubmit != nil) ? .send : .default
    if view.returnKeyType != desiredReturnKey {
      view.returnKeyType = desiredReturnKey
      if view.isFirstResponder { view.reloadInputViews() }
    }

    // Never mutate `textStorage` attributes while an IME composition session is active.
    if !isComposing {
      syncStyles(
        in: view,
        coordinator: coordinator,
        font: font,
        textColor: textColor,
        enabled: enabled,
        dark: isDark,
        forceFullRewrite: textReplacedExternally
      )
    }

    if let target = moveCaret?.wrappedValue, !isComposing {
      let length = (view.text as NSString).length
      let targetRange = NSRange(location: min(max(0, target), length), length: 0)
      if view.selectedRange != targetRange {
        view.selectedRange = targetRange
      }
      view.scheduleEnsureCaretVisible()
      DispatchQueue.main.async { moveCaret?.wrappedValue = nil }
    }

    view.onFocusCleared = { [weak coordinator] in
      DispatchQueue.main.async {
        if coordinator?.parent.isFocused == true { coordinator?.parent.isFocused = false }
      }
    }
    view.wantsEditable = enabled
    let effect = view.focus.update(isFocused: isFocused, isEnabled: enabled)
    if effect.shouldClearBinding {
      DispatchQueue.main.async { [weak coordinator] in
        if coordinator?.parent.isFocused == true { coordinator?.parent.isFocused = false }
      }
    }
    // Focusing or resigning while SwiftUI updates the hierarchy makes it look up the responder in
    // that same update, which never returns, so the field settles on the next turn.
    if view.needsSettling { view.scheduleSettle() }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView view: KeyTextView, context: Context) -> CGSize? {
    let coordinator = context.coordinator
    let textNow = view.text ?? ""
    let font = view.font ?? Typography.preferred(style)
    let lineHeight = font.lineHeight
    let minHeight = lineHeight * CGFloat(lines.lowerBound)
    let maxHeight = lineHeight * CGFloat(lines.upperBound)

    let widthProposal = SessionViewportLayout.plainTextWidth(
      proposedWidth: proposal.width.map(Double.init),
      lastLayoutWidth: coordinator.lastLayoutWidth.map(Double.init),
      boundsWidth: Double(view.bounds.width)
    )

    let width: CGFloat
    let isExactProposal: Bool
    switch widthProposal {
    case .zero:
      return CGSize(width: 0, height: ceil(minHeight))
    case .fallback(let fallbackWidth):
      width = CGFloat(fallbackWidth)
      isExactProposal = false
    case .exact(let exactWidth):
      width = CGFloat(exactWidth)
      isExactProposal = true
    }

    if isExactProposal {
      let previousLayoutWidth = coordinator.lastLayoutWidth
      coordinator.lastLayoutWidth = width
      let widthChanged = previousLayoutWidth.map { abs($0 - width) > 0.5 } ?? true
      if widthChanged,
        view.markedTextRange == nil,
        coordinator.currentChipCount > 0 || !chipTitles.isEmpty || textNow.contains("://")
      {
        let enabled = context.environment.isEnabled
        let isDark = context.environment.colorScheme == .dark
        let colorChanged =
          coordinator.lastBaseStyle?.enabled != enabled || coordinator.lastBaseStyle?.dark != isDark
        let textColor: UIColor =
          if !colorChanged, let cached = coordinator.baseTypingColor {
            cached
          } else {
            UIColor(enabled ? Palette.ink : Palette.disabled)
          }
        syncStyles(
          in: view,
          coordinator: coordinator,
          font: font,
          textColor: textColor,
          enabled: enabled,
          dark: isDark,
          forceFullRewrite: false,
          proposedWidth: width
        )
      }
    }
    let hasChipLineSpacing = coordinator.lastBaseStyle?.hasChipLineSpacing ?? false
    let currentTextLength = (textNow as NSString).length

    if isExactProposal, let cached = coordinator.cachedSize {
      if cached.width == width,
        cached.text == textNow,
        cached.suggestionPreview == (textNow.isEmpty ? suggestionPreview : nil),
        cached.lines == lines,
        cached.fontSize == font.pointSize,
        cached.hasChipLineSpacing == hasChipLineSpacing,
        cached.chipCount == coordinator.currentChipCount
      {
        return cached.size
      }

      // Once clamped at `lines.upperBound`, avoid calling live `UITextView.sizeThatFits(_:)` on
      // monotonic inserts or during IME composition so TextKit 2 never resets the scroll viewport.
      let isComposing = view.markedTextRange != nil
      if PlainTextScrollMath.canReuseMaxHeight(
        cachedWidth: Double(cached.width),
        proposedWidth: Double(width),
        cachedLines: cached.lines,
        lines: lines,
        cachedFontSize: Double(cached.fontSize),
        fontSize: Double(font.pointSize),
        cachedHasChipLineSpacing: cached.hasChipLineSpacing,
        hasChipLineSpacing: hasChipLineSpacing,
        cachedClampedAtMax: cached.clampedAtMax,
        cachedTextLength: cached.textLength,
        currentTextLength: currentTextLength,
        cachedChipCount: cached.chipCount,
        currentChipCount: coordinator.currentChipCount,
        isComposing: isComposing,
        hadDeletionSinceCache: coordinator.hadDeletionSinceSizeCache
      ) {
        let size = CGSize(width: width, height: ceil(maxHeight))
        // Do not overwrite the cached measured text while composing, so a deletion during IME
        // composition still re-evaluates height once composition commits.
        if !isComposing {
          coordinator.cachedSize = Coordinator.SizeCache(
            width: width,
            text: textNow,
            suggestionPreview: nil,
            textLength: currentTextLength,
            lines: lines,
            fontSize: font.pointSize,
            hasChipLineSpacing: hasChipLineSpacing,
            chipCount: coordinator.currentChipCount,
            clampedAtMax: true,
            size: size
          )
        }
        return size
      }
    }

    if textNow.isEmpty {
      var targetHeight = minHeight
      if let suggestionPreview {
        let maxSuggestionLines = min(PromptSuggestion.maxPreviewLines, lines.upperBound)
        let measured = SuggestionOverlayLayout.layout(
          previewText: suggestionPreview,
          width: width,
          font: font,
          maxLines: maxSuggestionLines
        )
        let suggestionHeight = lineHeight * CGFloat(measured.lineCount)
        targetHeight = min(max(targetHeight, suggestionHeight), maxHeight)
      }
      let size = CGSize(width: width, height: ceil(targetHeight))
      if isExactProposal {
        coordinator.cachedSize = Coordinator.SizeCache(
          width: width,
          text: textNow,
          suggestionPreview: suggestionPreview,
          textLength: 0,
          lines: lines,
          fontSize: font.pointSize,
          hasChipLineSpacing: hasChipLineSpacing,
          chipCount: coordinator.currentChipCount,
          clampedAtMax: targetHeight >= maxHeight,
          size: size
        )
        coordinator.hadDeletionSinceSizeCache = false
      }
      return size
    }

    // For plain text well past the max height (e.g. deleting characters in a 15-line prompt or
    // pasting a multi-kilobyte block), measure at most a 4,000 UTF-16 prefix offscreen so live
    // TextKit 2 layout stays untouched and huge pastes never lay out 50KB+ synchronously on main.
    if !hasChipLineSpacing && coordinator.currentChipCount == 0 {
      let nsText = textNow as NSString
      let sampleLength = min(nsText.length, 4_000)
      let sample: NSString =
        sampleLength < nsText.length ? nsText.substring(to: sampleLength) as NSString : nsText
      let estimated = sample.boundingRect(
        with: CGSize(width: width, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: [.font: font],
        context: nil
      ).height
      if estimated >= maxHeight + lineHeight * 2 {
        let size = CGSize(width: width, height: ceil(maxHeight))
        if isExactProposal {
          coordinator.cachedSize = Coordinator.SizeCache(
            width: width,
            text: textNow,
            suggestionPreview: nil,
            textLength: currentTextLength,
            lines: lines,
            fontSize: font.pointSize,
            hasChipLineSpacing: false,
            chipCount: 0,
            clampedAtMax: true,
            size: size
          )
          coordinator.hadDeletionSinceSizeCache = false
        }
        return size
      }
    }

    let savedOffset = view.contentOffset
    let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    let clampedAtMax = fitting >= maxHeight
    if clampedAtMax, view.contentOffset != savedOffset {
      view.setContentOffset(savedOffset, animated: false)
    }
    let height = min(max(fitting, minHeight), maxHeight)
    let size = CGSize(width: width, height: ceil(height))
    if isExactProposal {
      coordinator.cachedSize = Coordinator.SizeCache(
        width: width,
        text: textNow,
        suggestionPreview: nil,
        textLength: currentTextLength,
        lines: lines,
        fontSize: font.pointSize,
        hasChipLineSpacing: hasChipLineSpacing,
        chipCount: coordinator.currentChipCount,
        clampedAtMax: clampedAtMax,
        size: size
      )
      coordinator.hadDeletionSinceSizeCache = false
    }
    return size
  }

  /// Synchronizes inline reference, tinted, and chip attributes with minimal `NSTextStorage`
  /// edits so plain typing and IME commits do not trigger full TextKit 2 relayout.
  private func syncStyles(
    in view: KeyTextView,
    coordinator: Coordinator,
    font: UIFont,
    textColor: UIColor,
    enabled: Bool,
    dark: Bool,
    forceFullRewrite: Bool,
    proposedWidth: CGFloat? = nil
  ) {
    let storage = view.textStorage
    let textLength = storage.length
    let textNow = storage.string
    let nsText = textNow as NSString

    let rawDesired = PlainTextStylePlanner.desiredSpans(
      in: textNow,
      references: references,
      chips: chips,
      includeLinks: true,
      chipTitles: chipTitles,
      tinted: tinted
    )

    // Resolve each candidate chip once and store its exact `trail` so desired and applied chip
    // spans match 1:1 when diffing.
    let chipMaxWidth = availableChipWidth(in: view, coordinator: coordinator, proposedWidth: proposedWidth)
    var resolvedChips: [PlainTextChipSpan] = []
    var builtChips: [PlainTextChipSpan: ComposerChip] = [:]
    if !rawDesired.chips.isEmpty {
      resolvedChips.reserveCapacity(rawDesired.chips.count)
      for candidate in rawDesired.chips {
        let trailingReserve = Self.trailingReserveWidth(after: candidate.range, in: nsText, font: font)
        if let chip = ComposerChip.of(
          candidate.token,
          title: candidate.title,
          font: font,
          maxWidth: chipMaxWidth,
          trailingReserve: trailingReserve
        ),
          candidate.range.length > chip.hidden
        {
          let resolved = PlainTextChipSpan(range: candidate.range, token: candidate.token, title: chip.trail)
          resolvedChips.append(resolved)
          builtChips[resolved] = chip
        }
      }
    }
    let desiredSpans = PlainTextStyledSpans(
      references: rawDesired.references,
      tinted: rawDesired.tinted,
      chips: resolvedChips
    )
    let nextBase = PlainTextBaseStyle(
      enabled: enabled,
      dark: dark,
      fontPointSize: Double(font.pointSize),
      hasChipLineSpacing: desiredSpans.hasChips
    )

    // Fast path: plain text with unchanged base style and no previously applied special spans.
    if !forceFullRewrite,
      coordinator.lastBaseStyle == nextBase,
      desiredSpans.isEmpty,
      !coordinator.hasAppliedSpecialSpans
    {
      coordinator.currentChipCount = 0
      coordinator.baseTypingFont = font
      coordinator.baseTypingColor = textColor
      Self.updateTypingAttributesIfNeeded(in: view, font: font, textColor: textColor, hasChipLineSpacing: false)
      _ = updateSpellChecking(in: view, hasChips: false)
      return
    }

    let actualSpans: PlainTextStyledSpans
    if coordinator.hasAppliedSpecialSpans, textLength > 0, !forceFullRewrite, coordinator.lastBaseStyle == nextBase {
      actualSpans = Self.readAppliedSpans(from: storage, text: nsText)
    } else {
      actualSpans = .empty
    }

    let update = PlainTextStylePlanner.planUpdate(
      previousBase: coordinator.lastBaseStyle,
      nextBase: nextBase,
      actualSpans: actualSpans,
      desiredSpans: desiredSpans,
      textLength: textLength,
      forceFullRewrite: forceFullRewrite
    )

    let clearMarks = updateSpellChecking(in: view, hasChips: desiredSpans.hasChips)

    switch update {
    case .none:
      break
    case .fullRewrite(let spans):
      applyStorageUpdate(in: view, coordinator: coordinator) {
        let whole = NSRange(location: 0, length: storage.length)
        Self.resetAttributes(
          in: storage, range: whole, font: font, textColor: textColor, hasChipLineSpacing: nextBase.hasChipLineSpacing)
        Self.applySpans(spans, builtChips: builtChips, to: storage, font: font)
      }
      if coordinator.lastBaseStyle != nextBase || forceFullRewrite {
        coordinator.invalidateCachedSize()
      }
    case .incremental(let resetRanges, let spansToApply):
      applyStorageUpdate(in: view, coordinator: coordinator) {
        for range in resetRanges {
          Self.resetAttributes(
            in: storage, range: range, font: font, textColor: textColor,
            hasChipLineSpacing: nextBase.hasChipLineSpacing)
        }
        Self.applySpans(spansToApply, builtChips: builtChips, to: storage, font: font)
      }
      let touchedChip =
        !spansToApply.chips.isEmpty
        || resetRanges.contains { reset in
          actualSpans.chips.contains { NSIntersectionRange($0.range, reset).length > 0 }
        }
      if touchedChip {
        coordinator.invalidateCachedSize()
      }
    }

    if clearMarks && storage.length > 0 {
      let savedSelection = view.selectedRange
      let savedOffset = view.contentOffset
      view.attributedText = NSAttributedString(attributedString: storage)
      if NSMaxRange(savedSelection) <= (view.text as NSString).length {
        view.selectedRange = savedSelection
      }
      Self.restoreOffset(savedOffset, in: view)
      if coordinator.hasRecentEdit && view.isFirstResponder {
        view.scheduleEnsureCaretVisible()
      }
    }

    coordinator.lastBaseStyle = nextBase
    coordinator.hasAppliedSpecialSpans = !desiredSpans.isEmpty && textLength > 0
    coordinator.currentChipCount = desiredSpans.chips.count
    coordinator.baseTypingFont = font
    coordinator.baseTypingColor = textColor
    Self.updateTypingAttributesIfNeeded(
      in: view, font: font, textColor: textColor, hasChipLineSpacing: nextBase.hasChipLineSpacing)
  }

  private func applyStorageUpdate(
    in view: KeyTextView,
    coordinator: Coordinator,
    changes: () -> Void
  ) {
    let storage = view.textStorage
    let savedSelection = view.selectedRange
    let savedOffset = view.contentOffset
    storage.beginEditing()
    changes()
    storage.endEditing()
    if NSMaxRange(savedSelection) <= storage.length, view.selectedRange != savedSelection {
      view.selectedRange = savedSelection
    }
    Self.restoreOffset(savedOffset, in: view)
    if coordinator.hasRecentEdit && view.isFirstResponder {
      view.scheduleEnsureCaretVisible()
    }
  }

  private func updateSpellChecking(in view: KeyTextView, hasChips: Bool) -> Bool {
    // The spell checker would underline a chip and the characters it hides, and autocorrect would
    // change them; marks it already drew go once the text is laid out again.
    let spelling: UITextSpellCheckingType = hasChips ? .no : .default
    let autocorrection: UITextAutocorrectionType = hasChips ? .no : .default
    let clearMarks = view.spellCheckingType != spelling && spelling == .no
    if view.spellCheckingType != spelling || view.autocorrectionType != autocorrection {
      view.spellCheckingType = spelling
      view.autocorrectionType = autocorrection
      // A field being typed in reads its traits again only when asked.
      if view.isFirstResponder { view.reloadInputViews() }
    }
    return clearMarks
  }

  private static func readAppliedSpans(from storage: NSTextStorage, text: NSString) -> PlainTextStyledSpans {
    let whole = NSRange(location: 0, length: storage.length)
    guard whole.length > 0 else { return .empty }

    var references: [NSRange] = []
    storage.enumerateAttribute(.plainTextReference, in: whole) { value, range, _ in
      if value != nil { references.append(range) }
    }

    var tinted: [NSRange] = []
    storage.enumerateAttribute(.plainTextTinted, in: whole) { value, range, _ in
      if value != nil { tinted.append(range) }
    }

    var chips: [PlainTextChipSpan] = []
    storage.enumerateAttribute(.composerChip, in: whole) { value, range, _ in
      guard let chip = value as? ComposerChip, NSMaxRange(range) <= text.length else { return }
      let token = text.substring(with: range)
      chips.append(PlainTextChipSpan(range: range, token: token, title: chip.trail))
    }

    return PlainTextStyledSpans(references: references, tinted: tinted, chips: chips)
  }

  private func availableChipWidth(
    in view: KeyTextView,
    coordinator: Coordinator,
    proposedWidth: CGFloat? = nil
  ) -> CGFloat? {
    let rawWidth: CGFloat
    if let proposedWidth, proposedWidth.isFinite, proposedWidth > 0 {
      rawWidth = proposedWidth
    } else if view.bounds.width.isFinite, view.bounds.width > 0 {
      rawWidth = view.bounds.width
    } else if let cached = coordinator.lastLayoutWidth, cached.isFinite, cached > 0 {
      rawWidth = cached
    } else {
      return nil
    }
    let horizontalInsets =
      view.textContainerInset.left
      + view.textContainerInset.right
      + view.textContainer.lineFragmentPadding * 2
    return max(0, rawWidth - horizontalInsets)
  }

  private static func trailingReserveWidth(after range: NSRange, in text: NSString, font: UIFont) -> CGFloat {
    guard let trailing = ComposerChipLayoutMath.trailingPunctuationRange(after: range, in: text) else { return 0 }
    let punctuation = text.substring(with: trailing)
    return (punctuation as NSString).size(withAttributes: [.font: font]).width
  }

  private static func resetAttributes(
    in storage: NSTextStorage,
    range: NSRange,
    font: UIFont,
    textColor: UIColor,
    hasChipLineSpacing: Bool
  ) {
    guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
    storage.addAttribute(.foregroundColor, value: textColor, range: range)
    storage.addAttribute(.font, value: font, range: range)
    ComposerChip.removeAttributes(in: storage, range: range)
    storage.removeAttribute(.plainTextReference, range: range)
    storage.removeAttribute(.plainTextTinted, range: range)
    if hasChipLineSpacing {
      storage.addAttribute(.paragraphStyle, value: chipParagraphStyle(), range: range)
    } else {
      storage.removeAttribute(.paragraphStyle, range: range)
    }
  }

  private static func applySpans(
    _ spans: PlainTextStyledSpans,
    builtChips: [PlainTextChipSpan: ComposerChip],
    to storage: NSTextStorage,
    font: UIFont
  ) {
    let length = storage.length
    let accent = UIColor(Palette.control)
    let mediumFont = UIFont.systemFont(ofSize: font.pointSize, weight: .medium)

    for range in spans.references where NSMaxRange(range) <= length {
      storage.addAttribute(.foregroundColor, value: accent, range: range)
      storage.addAttribute(.font, value: mediumFont, range: range)
      storage.addAttribute(.plainTextReference, value: true, range: range)
    }
    for range in spans.tinted where NSMaxRange(range) <= length {
      storage.addAttribute(.foregroundColor, value: accent, range: range)
      storage.addAttribute(.plainTextTinted, value: true, range: range)
    }
    for chipSpan in spans.chips where NSMaxRange(chipSpan.range) <= length {
      if let chip = builtChips[chipSpan] ?? ComposerChip.of(chipSpan.token, title: chipSpan.title, font: font) {
        ComposerChip.apply(chip, to: storage, range: chipSpan.range, font: font)
      }
    }
  }

  private static func chipParagraphStyle() -> NSParagraphStyle {
    // Room between lines for the chips' boxes.
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 8
    return paragraph
  }

  private static func updateTypingAttributesIfNeeded(
    in view: UITextView,
    font: UIFont,
    textColor: UIColor,
    hasChipLineSpacing: Bool
  ) {
    let current = view.typingAttributes
    let hasStaleSpecialKey =
      ComposerChip.hasChipAttributes(in: current)
      || current[.plainTextReference] != nil
      || current[.plainTextTinted] != nil
    let currentFont = current[.font] as? UIFont
    let currentParagraph = current[.paragraphStyle] as? NSParagraphStyle
    let paragraphMatches =
      hasChipLineSpacing
      ? (currentParagraph?.lineSpacing == 8)
      : (currentParagraph == nil)
    let currentColor = current[.foregroundColor] as? UIColor
    let colorMatches = currentColor == textColor

    if !hasStaleSpecialKey && currentFont == font && colorMatches && paragraphMatches {
      return
    }

    var attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: textColor,
    ]
    if hasChipLineSpacing {
      attributes[.paragraphStyle] = chipParagraphStyle()
    }
    view.typingAttributes = attributes
  }

  private static func restoreOffset(_ savedOffset: CGPoint, in view: UITextView) {
    guard view.bounds.height > 0 else { return }
    let minY = -view.adjustedContentInset.top
    let maxY = max(minY, view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
    let clampedY = min(max(savedOffset.y, minY), maxY)
    if abs(view.contentOffset.y - clampedY) > 0.5 || abs(view.contentOffset.x - savedOffset.x) > 0.5 {
      view.setContentOffset(CGPoint(x: savedOffset.x, y: clampedY), animated: false)
    }
  }

  final class Coordinator: NSObject, UITextViewDelegate, NSTextLayoutManagerDelegate {
    struct SizeCache {
      let width: CGFloat
      let text: String
      let suggestionPreview: String?
      let textLength: Int
      let lines: ClosedRange<Int>
      let fontSize: CGFloat
      let hasChipLineSpacing: Bool
      let chipCount: Int
      let clampedAtMax: Bool
      let size: CGSize
    }

    var parent: PlainTextView
    var syncState = PlainTextSyncState()
    /// Watches for the keyboard writing a message back after it was taken out of the box.
    private var lateInput = LateInputGuard()
    /// Whether the binding gave back what was last typed, so an empty one means it was emptied.
    private var bindingReadsBack = false
    /// Suppresses delegate echo while `updateUIView` programmatically unmarks or replaces text.
    var isApplyingExternalText = false
    var lastBaseStyle: PlainTextBaseStyle?
    var hasAppliedSpecialSpans = false
    var currentChipCount = 0
    var cachedSize: SizeCache?
    var lastLayoutWidth: CGFloat?
    var hadDeletionSinceSizeCache = false
    /// True after user editing so style updates can keep the caret visible without fighting manual scrolling.
    var hasRecentEdit = false
    var baseTypingFont: UIFont?
    var baseTypingColor: UIColor?

    func invalidateCachedSize() {
      cachedSize = nil
      hadDeletionSinceSizeCache = true
    }

    func noteExternalTextReplacement() {
      cachedSize = nil
      hadDeletionSinceSizeCache = true
      hasRecentEdit = false
    }

    /// Replaces `view.text` from the SwiftUI binding, ending any active IME composition first so
    /// unconfirmed marked text is discarded cleanly without echoing stale text back to the binding.
    func applyExternalText(_ nextText: String, to view: KeyTextView, endComposition: Bool) {
      isApplyingExternalText = true
      defer { isApplyingExternalText = false }

      if endComposition, view.markedTextRange != nil {
        view.unmarkText()
      }
      view.text = nextText
      if endComposition, view.markedTextRange != nil {
        view.unmarkText()
      }
      let endOffset = (nextText as NSString).length
      let targetRange = NSRange(location: endOffset, length: 0)
      if view.selectedRange != targetRange {
        view.selectedRange = targetRange
      }

      noteExternalTextReplacement()
      view.cancelPendingCaretScroll()
      if nextText.isEmpty {
        let minOffsetY = -view.adjustedContentInset.top
        if abs(view.contentOffset.y - minOffsetY) > 0.5 {
          view.setContentOffset(CGPoint(x: view.contentOffset.x, y: minOffsetY), animated: false)
        }
      }
      view.invalidateIntrinsicContentSize()

      if let caret = parent.caret, caret.wrappedValue != endOffset {
        DispatchQueue.main.async { [weak self, weak view] in
          guard let self, let view, view.markedTextRange == nil else { return }
          let location = view.selectedRange.location
          if self.parent.caret?.wrappedValue != location {
            self.parent.caret?.wrappedValue = location
          }
        }
      }
    }

    func textLayoutManager(
      _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
      in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
      ComposerChipFragment(textElement: textElement, range: textElement.elementRange)
    }

    /// A chip stays on one line: a line breaks before it or after it, never inside.
    func textLayoutManager(
      _ textLayoutManager: NSTextLayoutManager, shouldBreakLineBefore location: any NSTextLocation,
      hyphenating: Bool
    ) -> Bool {
      guard let storage = (textLayoutManager.textContentManager as? NSTextContentStorage)?.textStorage else {
        return true
      }
      let offset = textLayoutManager.offset(from: textLayoutManager.documentRange.location, to: location)
      guard offset > 0, offset < storage.length else { return true }
      var range = NSRange()
      guard
        storage.attribute(
          .composerChip, at: offset, longestEffectiveRange: &range,
          in: NSRange(location: 0, length: storage.length)) != nil
      else { return true }
      // Never lock TextKit 2 into an unbroken line for an abnormally long token.
      if range.length > 256 { return true }
      return offset == range.location
    }

    init(_ parent: PlainTextView) {
      self.parent = parent
      super.init()
      let center = NotificationCenter.default
      center.addObserver(
        self, selector: #selector(appLeavesFront), name: UIApplication.willResignActiveNotification, object: nil)
      center.addObserver(
        self, selector: #selector(appCameForward), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @objc private func appLeavesFront() { lateInput.hold() }

    @objc private func appCameForward() { lateInput.renew(at: Self.now) }

    /// Starts watching for a late copy when the binding empties the box, and stops when it fills it.
    func noteExternalText(_ action: PlainTextSyncAction, over text: String) {
      switch action {
      case .none: break
      case .replace(let next), .unmarkAndReplace(let next):
        if !next.isEmpty {
          lateInput.stop()
        } else if !text.isEmpty {
          lateInput.emptied(of: text, at: Self.now)
        }
      }
    }

    /// What the user pastes is theirs, also when it is what was just sent.
    func userPastes() { lateInput.stop() }

    /// Empties the box again when the edit was the keyboard writing back what was just taken out of
    /// it, before the binding hears of it.
    private func dropsLateInput(_ text: String, in view: KeyTextView) -> Bool {
      // Taken out already, but the view has not been updated since: it still holds the message.
      let stale = bindingReadsBack && parent.text.isEmpty && !syncState.lastSyncedText.isEmpty
      if stale { lateInput.emptied(of: syncState.lastSyncedText, at: Self.now) }
      guard lateInput.drops(text, at: Self.now) || stale else { return false }
      syncState.noteViewTextChanged("")
      // The first letters of a copy that comes in pieces are too few to tell, and went through.
      if !parent.text.isEmpty { parent.text = "" }
      if view.markedTextRange == nil {
        applyExternalText("", to: view, endComposition: false)
      } else {
        // The keyboard is still setting its marked text, which ends once it is done.
        DispatchQueue.main.async { [weak self, weak view] in
          guard let self, let view, self.parent.text.isEmpty, view.text == text else { return }
          self.applyExternalText("", to: view, endComposition: true)
        }
      }
      return true
    }

    func textViewDidChange(_ textView: UITextView) {
      guard !isApplyingExternalText else { return }
      let currentText = textView.text ?? ""
      if let view = textView as? KeyTextView, dropsLateInput(currentText, in: view) { return }
      hasRecentEdit = true
      syncState.noteViewTextChanged(currentText)
      parent.text = currentText
      bindingReadsBack = parent.text == currentText
      (textView as? KeyTextView)?.scheduleEnsureCaretVisible()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      guard !isApplyingExternalText else { return }
      guard textView.markedTextRange == nil else { return }
      if let font = baseTypingFont ?? textView.font,
        let color = baseTypingColor ?? textView.textColor
      {
        PlainTextView.updateTypingAttributesIfNeeded(
          in: textView,
          font: font,
          textColor: color,
          hasChipLineSpacing: lastBaseStyle?.hasChipLineSpacing ?? false
        )
      }
      guard let caret = parent.caret else { return }
      let location = textView.selectedRange.location
      if caret.wrappedValue != location { caret.wrappedValue = location }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
      hasRecentEdit = false
      (scrollView as? KeyTextView)?.cancelPendingCaretScroll()
    }

    /// Submits on Return when `returnToSend` is enabled (preserving IME composition and paste),
    /// and deletes a whole reference on backspace inside it.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
      let keyView = textView as? KeyTextView
      if ReturnKeyPolicy.shouldSubmitSoftReturn(
        returnToSend: parent.returnToSend,
        hasSubmitHandler: parent.onSubmit != nil,
        isComposing: textView.markedTextRange != nil,
        isPasting: keyView?.isPasting ?? false,
        isInsertingNewline: keyView?.isInsertingNewline ?? false,
        replacementText: text
      ) {
        if parent.canSubmit { parent.onSubmit?() }
        return false
      }
      guard text.isEmpty, range.length <= 1, !parent.references.isEmpty || !parent.chips.isEmpty,
        let reference = PlainTextStylePlanner.wholeWordRanges(
          of: parent.references + parent.chips, in: textView.text
        ).first(where: {
          NSIntersectionRange($0, range).length > 0
        })
      else {
        if range.length > 0 { hadDeletionSinceSizeCache = true }
        return true
      }

      hadDeletionSinceSizeCache = true
      hasRecentEdit = true
      if let start = textView.position(from: textView.beginningOfDocument, offset: reference.location),
        let end = textView.position(from: start, offset: reference.length),
        let textRange = textView.textRange(from: start, to: end)
      {
        textView.replace(textRange, withText: "")
        textView.selectedRange = NSRange(location: reference.location, length: 0)
        let currentText = textView.text ?? ""
        syncState.noteViewTextChanged(currentText)
        parent.text = currentText
      } else {
        let savedOffset = textView.contentOffset
        let next = (textView.text as NSString).replacingCharacters(in: reference, with: "")
        textView.text = next
        textView.selectedRange = NSRange(location: reference.location, length: 0)
        textView.setContentOffset(savedOffset, animated: false)
        syncState.noteViewTextChanged(next)
        parent.text = next
        noteExternalTextReplacement()
        hasRecentEdit = true
      }
      keyView?.scheduleEnsureCaretVisible()
      return false
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
      (textView as? KeyTextView)?.focus.didBeginEditing()
      if !parent.isFocused { parent.isFocused = true }
    }

    func textViewShouldEndEditing(_ textView: UITextView) -> Bool {
      // A keyboard hands over what it still has as it goes.
      lateInput.renew(at: Self.now)
      return true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      hasRecentEdit = false
      (textView as? KeyTextView)?.cancelPendingCaretScroll()
      (textView as? KeyTextView)?.focus.didEndEditing()
      if parent.isFocused { parent.isFocused = false }
    }
  }
}

private final class KeyTextView: UITextView {
  var onKey: ((UIKeyboardHIDUsage) -> Bool)?
  var onPaste: ((String) -> Bool)?
  var onFocusCleared: (() -> Void)?
  var returnToSend = false
  var canSubmit = true
  var onSubmit: (() -> Void)?
  var onCommandSubmit: (() -> Void)?
  var hasSuggestion = false
  var onAcceptSuggestion: (() -> Void)?
  private lazy var suggestionSwipe: UISwipeGestureRecognizer = {
    let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSuggestionSwipe))
    swipe.direction = .right
    return swipe
  }()
  private var suggestionSwipeInstalled = false
  /// True while `super.paste(_:)` is running so pasted newlines never trigger submission.
  private(set) var isPasting = false
  /// True while inserting a newline from Shift+Return / Option+Return on a hardware keyboard.
  private(set) var isInsertingNewline = false

  func installSuggestionSwipe() {
    guard !suggestionSwipeInstalled else { return }
    suggestionSwipeInstalled = true
    addGestureRecognizer(suggestionSwipe)
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === suggestionSwipe {
      return hasSuggestion && onAcceptSuggestion != nil && markedTextRange == nil && (text ?? "").isEmpty
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  @objc private func handleSuggestionSwipe() {
    guard hasSuggestion, markedTextRange == nil, (text ?? "").isEmpty else { return }
    onAcceptSuggestion?()
  }

  override func paste(_ sender: Any?) {
    if let onPaste, let text = UIPasteboard.general.string, onPaste(text) { return }
    // Told before, since the text goes in after `super` returns.
    (delegate as? PlainTextView.Coordinator)?.userPastes()
    isPasting = true
    defer { isPasting = false }
    super.paste(sender)
  }

  /// Tracks desired and active focus across SwiftUI updates and window detach/re-attach cycles.
  var focus = PlainTextFocusState()
  var wantsEditable = true
  private var handled: Set<UIKeyboardHIDUsage> = []
  private var awaitingTransition = false
  private var pendingSettle = false

  private var pendingCaretScroll = false
  private var needsCaretVisibleAfterLayout = false
  private var deferredCaretRetryCount = 0

  /// Schedules a coalesced pass so the active caret or IME composition end stays scrolled inside
  /// the visible viewport after SwiftUI and TextKit 2 finish layout.
  func scheduleEnsureCaretVisible() {
    needsCaretVisibleAfterLayout = true
    deferredCaretRetryCount = 0
    guard !pendingCaretScroll else { return }
    pendingCaretScroll = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.pendingCaretScroll = false
      self.ensureCaretVisibleIfNeeded(allowDeferredPass: true)
    }
  }

  /// Cancels any pending automatic caret scroll, e.g. when the user begins scrolling manually.
  func cancelPendingCaretScroll() {
    pendingCaretScroll = false
    needsCaretVisibleAfterLayout = false
    deferredCaretRetryCount = 0
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if needsCaretVisibleAfterLayout, !isTracking, !isDragging, !isDecelerating {
      ensureCaretVisibleIfNeeded(allowDeferredPass: false)
    }
  }

  private func ensureCaretVisibleIfNeeded(allowDeferredPass: Bool) {
    guard needsCaretVisibleAfterLayout else { return }
    guard window != nil, bounds.height > 0, !isTracking, !isDragging, !isDecelerating else { return }

    guard let targetPosition = markedTextRange?.end ?? selectedTextRange?.end else {
      needsCaretVisibleAfterLayout = false
      deferredCaretRetryCount = 0
      return
    }

    // Ensure TextKit 2 has laid out the paragraph containing the caret (or marked text end)
    // before reading `caretRect(for:)`.
    if let layoutManager = textLayoutManager,
      let contentManager = layoutManager.textContentManager
    {
      let utf16Offset = offset(from: beginningOfDocument, to: targetPosition)
      let clampedOffset = max(0, min(utf16Offset, textStorage.length))
      if let location = contentManager.location(contentManager.documentRange.location, offsetBy: clampedOffset) {
        layoutManager.ensureLayout(for: NSTextRange(location: location))
      } else {
        layoutManager.ensureLayout(for: layoutManager.documentRange)
      }
    }

    let caret = caretRect(for: targetPosition)
    guard !caret.isNull, !caret.isInfinite else {
      scrollRangeToVisible(selectedRange)
      needsCaretVisibleAfterLayout = false
      deferredCaretRetryCount = 0
      return
    }

    let topInset = Double(adjustedContentInset.top)
    let viewportHeight = Double(bounds.height - adjustedContentInset.top - adjustedContentInset.bottom)
    let result = PlainTextScrollMath.caretScroll(
      caretMinY: Double(caret.minY),
      caretMaxY: Double(caret.maxY),
      currentOffsetY: Double(contentOffset.y),
      viewportHeight: viewportHeight,
      contentHeight: Double(contentSize.height),
      topInset: topInset,
      textTopInset: Double(textContainerInset.top),
      textBottomInset: Double(textContainerInset.bottom)
    )

    if let targetOffsetY = result.targetOffsetY {
      setContentOffset(CGPoint(x: contentOffset.x, y: CGFloat(targetOffsetY)), animated: false)
    }

    if result.needsDeferredPass && allowDeferredPass && deferredCaretRetryCount < 2 {
      // TextKit 2 has not propagated the newly wrapped line or trailing newline into `contentSize`
      // yet. Trigger a viewport layout pass and retry on the next turn.
      textLayoutManager?.textViewportLayoutController.layoutViewport()
      deferredCaretRetryCount += 1
      pendingCaretScroll = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.pendingCaretScroll = false
        self.ensureCaretVisibleIfNeeded(allowDeferredPass: true)
      }
    } else if !result.needsDeferredPass {
      needsCaretVisibleAfterLayout = false
      deferredCaretRetryCount = 0
    } else if allowDeferredPass {
      // Final fallback if `contentSize` still lags behind `caretRect` after retries.
      scrollRangeToVisible(selectedRange)
      needsCaretVisibleAfterLayout = false
      deferredCaretRetryCount = 0
    }
  }

  var needsSettling: Bool {
    isEditable != wantsEditable || isFirstResponder != (focus.wantsFocus && window != nil)
  }

  /// Schedules `settle()` on the next turn, or after any active navigation/sheet transition so
  /// calling `becomeFirstResponder()` never breaks SwiftUI's keyboard safe-area layout.
  func scheduleSettle() {
    guard needsSettling else { return }
    if focus.wantsFocus, window != nil, !isFirstResponder, activeTransitionCoordinator != nil {
      scheduleFocusAfterTransition()
      return
    }
    guard !pendingSettle else { return }
    pendingSettle = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.pendingSettle = false
      self.settle()
    }
  }

  /// Takes the focus and editability last asked for; a field made read-only loses focus first.
  func settle() {
    if !focus.wantsFocus, isFirstResponder { resignFirstResponder() }
    isEditable = wantsEditable
    if focus.wantsFocus, window != nil, !isFirstResponder {
      if activeTransitionCoordinator != nil {
        scheduleFocusAfterTransition()
      } else {
        becomeFirstResponder()
      }
    }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    let effect = focus.willMove(toWindow: newWindow != nil)
    if effect.shouldResign, isFirstResponder { resignFirstResponder() }
    if effect.shouldClearBinding { onFocusCleared?() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    let effect = focus.didMoveToWindow(hasWindow: window != nil)
    if effect.shouldFocus { scheduleSettle() }
  }

  private var activeTransitionCoordinator: (any UIViewControllerTransitionCoordinator)? {
    var responder: UIResponder? = next
    while let current = responder {
      if let controller = current as? UIViewController,
        let coordinator = controller.transitionCoordinator ?? controller.navigationController?.transitionCoordinator
      {
        return coordinator
      }
      responder = current.next
    }
    return nil
  }

  private func scheduleFocusAfterTransition() {
    guard !awaitingTransition, let coordinator = activeTransitionCoordinator else { return }
    awaitingTransition = true
    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.awaitingTransition = false
        DispatchQueue.main.async { self.settle() }
      }
    }
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    // Never intercept hardware keys while an IME composition session is active.
    if markedTextRange != nil {
      super.pressesBegan(presses, with: event)
      return
    }
    var rest = Set<UIPress>()
    for press in presses {
      if let key = press.key?.keyCode {
        if onKey?(key) == true {
          handled.insert(key)
          continue
        }
        if key == .keyboardReturnOrEnter || key == .keypadEnter {
          let modifiers = Self.returnModifiers(press.key?.modifierFlags ?? [])
          let action = ReturnKeyPolicy.resolveHardwareReturn(
            returnToSend: returnToSend,
            hasSubmitHandler: onSubmit != nil,
            isComposing: markedTextRange != nil,
            modifiers: modifiers
          )
          switch action {
          case .submit:
            handled.insert(key)
            if canSubmit { (modifiers == .command ? onCommandSubmit ?? onSubmit : onSubmit)?() }
            continue
          case .insertNewline:
            handled.insert(key)
            isInsertingNewline = true
            insertText("\n")
            isInsertingNewline = false
            continue
          case .passthrough:
            break
          }
        }
      }
      rest.insert(press)
    }
    if !rest.isEmpty { super.pressesBegan(rest, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { press in press.key.map { handled.remove($0.keyCode) == nil } ?? true }
    if !rest.isEmpty { super.pressesEnded(rest, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { press in press.key.map { handled.remove($0.keyCode) == nil } ?? true }
    if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
  }

  private static func returnModifiers(_ flags: UIKeyModifierFlags) -> ReturnKeyModifiers {
    var out: ReturnKeyModifiers = []
    if flags.contains(.shift) { out.insert(.shift) }
    if flags.contains(.alternate) { out.insert(.alternate) }
    if flags.contains(.command) { out.insert(.command) }
    if flags.contains(.control) { out.insert(.control) }
    return out
  }
}

extension View {
  /// An alert with one text field starting at `text`, as `.alert` with a `TextField` draws it;
  /// `action` gets what the field holds.
  func textAlert(
    _ title: LocalizedStringResource, isPresented: Binding<Bool>, text: String,
    placeholder: LocalizedStringResource, confirm: LocalizedStringResource, action: @escaping (String) -> Void
  ) -> some View {
    background(
      TextAlert(
        title: String(shown: title), placeholder: String(shown: placeholder),
        confirm: String(shown: confirm), isPresented: isPresented, text: text, action: action))
  }
}

private struct TextAlert: UIViewControllerRepresentable {
  let title: String
  let placeholder: String
  let confirm: String
  @Binding var isPresented: Bool
  let text: String
  let action: (String) -> Void

  func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

  func updateUIViewController(_ controller: UIViewController, context: Context) {
    guard isPresented, controller.presentedViewController == nil else { return }
    let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
    alert.addTextField { [text, placeholder] field in
      field.text = text
      field.placeholder = placeholder
      field.clearButtonMode = .whileEditing
      field.smartDashesType = .no
      field.smartQuotesType = .no
    }
    let isPresented = $isPresented
    let action = action
    alert.addAction(
      UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in isPresented.wrappedValue = false })
    alert.addAction(
      UIAlertAction(title: confirm, style: .default) { [weak alert] _ in
        isPresented.wrappedValue = false
        action(alert?.textFields?.first?.text ?? "")
      })
    // Presenting while SwiftUI updates the hierarchy is refused, so it waits for the next turn.
    DispatchQueue.main.async {
      guard controller.presentedViewController == nil, controller.view.window != nil else { return }
      controller.present(alert, animated: true)
    }
  }
}
