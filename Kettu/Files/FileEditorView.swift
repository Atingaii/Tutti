import KettuKit
import SwiftUI
import UIKit

/// Pure search & replace engine for `FileEditorView` supporting match case, whole word, and regex.
struct EditorFindEngine {
  struct Options: Equatable {
    var matchCase = false
    var wholeWord = false
    var useRegex = false
  }

  static func findMatches(in text: String, query: String, options: Options) -> [NSRange] {
    guard !query.isEmpty else { return [] }
    let pattern: String
    if options.useRegex {
      pattern = options.wholeWord ? "\\b(?:\(query))\\b" : query
    } else {
      let escaped = NSRegularExpression.escapedPattern(for: query)
      pattern = options.wholeWord ? "\\b\(escaped)\\b" : escaped
    }
    var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
    if !options.matchCase { regexOptions.insert(.caseInsensitive) }
    guard let regex = try? NSRegularExpression(pattern: pattern, options: regexOptions) else { return [] }
    let full = NSRange(location: 0, length: (text as NSString).length)
    return regex.matches(in: text, options: [], range: full).map(\.range).filter { $0.length > 0 }
  }

  static func replaceAll(in text: String, query: String, replacement: String, options: Options) -> String {
    let matches = findMatches(in: text, query: query, options: options)
    guard !matches.isEmpty else { return text }
    let mutable = NSMutableString(string: text)
    for range in matches.reversed() {
      mutable.replaceCharacters(in: range, with: replacement)
    }
    return mutable as String
  }
}

/// Text file editor with line-number gutter, active line highlight, git change markers, keyboard
/// accessory toolbar, floating Find & Replace card, unsaved-changes confirmation, and optimistic
/// SHA-256 save-conflict handling (`files.write`).
struct FileEditorView: View {
  let host: HostModel
  let projectPath: String
  let path: String
  let initialText: String
  let initialVersion: String?
  let changes: CodeChanges?
  let onSaved: (_ text: String, _ written: FileWritten) -> Void

  @State private var text: String
  @State private var savedText: String
  @State private var version: String?
  @State private var saving = false
  @State private var saveError: String?
  @State private var confirmDiscard = false
  @State private var conflictAlert = false

  // Editor interaction state
  @State private var editorBridge = CodeEditorBridge()
  @State private var canUndo = false
  @State private var canRedo = false

  // Find and replace state
  @State private var showingFind = false
  @State private var findQuery = ""
  @State private var replaceQuery = ""
  @State private var findOptions = EditorFindEngine.Options()
  @State private var matches: [NSRange] = []
  @State private var currentMatchIndex = 0
  @FocusState private var findFieldFocused: Bool

  @Environment(\.dismiss) private var dismiss

  init(
    host: HostModel, projectPath: String, path: String, initialText: String, initialVersion: String?,
    changes: CodeChanges? = nil, onSaved: @escaping (_ text: String, _ written: FileWritten) -> Void
  ) {
    self.host = host
    self.projectPath = projectPath
    self.path = path
    self.initialText = initialText
    self.initialVersion = initialVersion
    self.changes = changes
    self.onSaved = onSaved
    _text = State(initialValue: initialText)
    _savedText = State(initialValue: initialText)
    _version = State(initialValue: initialVersion)
  }

  private var fileName: String { FilePath.name(path) }
  private var isDirty: Bool { text != savedText }
  private var exceedsSizeLimit: Bool { Data(text.utf8).count > FileWriteLimits.limit(for: path) }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if showingFind {
          findAndReplaceCard
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
        CodeEditorRepresentable(
          text: $text,
          changes: changes,
          matches: showingFind ? matches : [],
          currentMatchIndex: currentMatchIndex,
          bridge: editorBridge,
          onUndoStateChanged: { undo, redo in
            canUndo = undo
            canRedo = redo
          }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.app)
      }
      .background(Palette.app)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if !showingFind {
          editorAccessoryBar
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Cancel") {
            if isDirty {
              confirmDiscard = true
            } else {
              dismiss()
            }
          }
        }
        ToolbarItem(placement: .principal) {
          VStack(spacing: 1) {
            Text(verbatim: fileName)
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if isDirty {
              HStack(spacing: 5) {
                Circle().fill(Palette.limitWarn).frame(width: 7, height: 7)
                Text("Unsaved changes")
              }
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
            } else {
              let folder = FilePath.folder(path)
              Text(verbatim: folder.isEmpty ? host.projectName(projectPath) : folder + "/")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await save(force: false) }
          } label: {
            if saving {
              ProgressView().controlSize(.small)
            } else {
              Text("Save").fontWeight(.semibold)
            }
          }
          .tint(Palette.control)
          .disabled(!isDirty || saving || exceedsSizeLimit)
        }
      }
      .interactiveDismissDisabled(isDirty || saving)
      .onChange(of: text) { recomputeMatches() }
      .onChange(of: findQuery) { recomputeMatches(resetIndex: true) }
      .onChange(of: findOptions) { recomputeMatches(resetIndex: true) }
      .alert("Save changes to \(fileName)?", isPresented: $confirmDiscard) {
        Button("Don't save", role: .destructive) { dismiss() }
        Button("Save") { Task { await saveAndDismiss() } }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Your changes are lost if you don't save them.")
      }
      .alert("\(fileName) changed", isPresented: $conflictAlert) {
        Button("Reload", role: .destructive) { Task { await reloadFromHost() } }
        Button("Keep mine") { Task { await save(force: true) } }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "This file changed on \(host.displayName) after you started editing. Reload shows the latest version and drops your edits. Keep mine saves yours over it."
        )
      }
      .failureAlert($saveError)
    }
  }

  // MARK: Keyboard accessory toolbar

  private var editorAccessoryBar: some View {
    HStack(spacing: 4) {
      accessoryButton(.undo, label: "Undo", disabled: !canUndo) { editorBridge.undo() }
      accessoryButton(.redo, label: "Redo", disabled: !canRedo) { editorBridge.redo() }
      accessoryDivider
      accessoryButton(.arrowRightToLine, label: "Indent") { editorBridge.indent(outdent: false) }
      accessoryButton(.arrowLeft, label: "Outdent") { editorBridge.indent(outdent: true) }
      accessoryDivider
      accessoryButton(.search, label: "Find and replace", active: showingFind) {
        withAnimation(.snappy(duration: 0.2)) {
          showingFind.toggle()
        }
        if showingFind { findFieldFocused = true }
      }
      Spacer(minLength: 0)
      accessoryButton(.keyboard, label: "Dismiss keyboard") { editorBridge.dismissKeyboard() }
    }
    .padding(.horizontal, 10)
    .frame(height: 44)
    .background(Palette.card)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  private var accessoryDivider: some View {
    Rectangle().fill(Palette.line).frame(width: 1, height: 20).padding(.horizontal, 4)
  }

  private func accessoryButton(
    _ icon: ImageResource, label: LocalizedStringKey, disabled: Bool = false, active: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(icon: icon)
        .font(Typography.icon(18))
        .foregroundStyle(disabled ? Palette.disabled : active ? Palette.primaryInk : Palette.ink)
        .frame(width: 38, height: 34)
        .background(active ? Palette.primaryBg : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityLabel(Text(label))
  }

  // MARK: Find and replace floating card

  private var findAndReplaceCard: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        HStack(spacing: 6) {
          Image(icon: .search).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
          TextField("Find", text: $findQuery)
            .font(Typography.mono(14, relativeTo: .subheadline))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($findFieldFocused)
            .submitLabel(.search)
            .onSubmit { stepMatch(by: 1) }
          if !findQuery.isEmpty {
            Text(verbatim: matchCountText)
              .font(Typography.scaled(12, relativeTo: .caption).monospacedDigit())
              .foregroundStyle(matches.isEmpty ? Palette.danger : Palette.ink3)
              .fixedSize()
          }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        Button {
          stepMatch(by: -1)
        } label: {
          Image(icon: .chevronUp).font(Typography.icon(17)).frame(width: 32, height: 34)
        }
        .buttonStyle(.plain)
        .foregroundStyle(matches.isEmpty ? Palette.disabled : Palette.ink)
        .disabled(matches.isEmpty)
        .accessibilityLabel("Previous match")

        Button {
          stepMatch(by: 1)
        } label: {
          Image(icon: .chevronDown).font(Typography.icon(17)).frame(width: 32, height: 34)
        }
        .buttonStyle(.plain)
        .foregroundStyle(matches.isEmpty ? Palette.disabled : Palette.ink)
        .disabled(matches.isEmpty)
        .accessibilityLabel("Next match")

        Button {
          withAnimation(.snappy(duration: 0.2)) { showingFind = false }
        } label: {
          Image(icon: .close).font(Typography.icon(15)).frame(width: 28, height: 34)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink3)
        .accessibilityLabel("Close find and replace")
      }

      HStack(spacing: 6) {
        HStack(spacing: 6) {
          Image(icon: .swap).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
          TextField("Replace", text: $replaceQuery)
            .font(Typography.mono(14, relativeTo: .subheadline))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        Button("Replace") { replaceCurrent() }
          .buttonStyle(.secondary(.small))
          .disabled(matches.isEmpty)

        Button("All") { replaceAll() }
          .buttonStyle(.secondary(.small))
          .disabled(matches.isEmpty)
      }

      HStack(spacing: 6) {
        findOptionChip("Match case", on: $findOptions.matchCase)
        findOptionChip("Whole word", on: $findOptions.wholeWord)
        findOptionChip("Regex", on: $findOptions.useRegex)
        Spacer(minLength: 0)
      }
    }
    .padding(10)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
  }

  private func findOptionChip(_ title: LocalizedStringKey, on: Binding<Bool>) -> some View {
    Button {
      on.wrappedValue.toggle()
    } label: {
      Text(title)
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(on.wrappedValue ? Palette.primaryInk : Palette.ink2)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(on.wrappedValue ? Palette.primaryBg : Palette.subtle, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private var matchCountText: String {
    guard !matches.isEmpty else { return String(localized: "0 of 0") }
    let shown = min(currentMatchIndex + 1, matches.count)
    return String(localized: "\(shown) of \(matches.count)")
  }

  private func recomputeMatches(resetIndex: Bool = false) {
    let found = EditorFindEngine.findMatches(in: text, query: findQuery, options: findOptions)
    matches = found
    if found.isEmpty {
      currentMatchIndex = 0
    } else if resetIndex || currentMatchIndex >= found.count {
      currentMatchIndex = 0
    }
    if showingFind, !found.isEmpty {
      editorBridge.scroll(to: found[currentMatchIndex])
    }
  }

  private func stepMatch(by delta: Int) {
    guard !matches.isEmpty else { return }
    currentMatchIndex = (currentMatchIndex + delta + matches.count) % matches.count
    editorBridge.scroll(to: matches[currentMatchIndex])
  }

  private func replaceCurrent() {
    guard matches.indices.contains(currentMatchIndex) else { return }
    let range = matches[currentMatchIndex]
    editorBridge.replace(range: range, with: replaceQuery)
  }

  private func replaceAll() {
    guard !matches.isEmpty else { return }
    let replaced = EditorFindEngine.replaceAll(
      in: text, query: findQuery, replacement: replaceQuery, options: findOptions)
    editorBridge.replaceAll(with: replaced)
  }

  // MARK: Save & conflict resolution

  private func save(force: Bool) async {
    guard !saving else { return }
    if exceedsSizeLimit {
      saveError = String(localized: "This file is larger than 1 MB and can't be saved from here.")
      return
    }
    saving = true
    defer { saving = false }
    do {
      let written = try await host.client.writeFile(
        projectPath, path: path, text: text, version: force ? nil : version)
      savedText = text
      version = written.version
      onSaved(text, written)
    } catch let error as HostRequestError where error.isFileConflict && !force {
      conflictAlert = true
    } catch {
      saveError = host.words(for: error) ?? error.localizedDescription
    }
  }

  private func saveAndDismiss() async {
    await save(force: false)
    if !isDirty && !conflictAlert && saveError == nil {
      dismiss()
    }
  }

  private func reloadFromHost() async {
    saving = true
    defer { saving = false }
    do {
      if case .text(_, _, let latest, let latestVersion, _) = try await host.client.readFile(projectPath, path: path) {
        text = latest
        savedText = latest
        version = latestVersion
        onSaved(latest, FileWritten(version: latestVersion, size: Data(latest.utf8).count))
      }
    } catch {
      saveError = host.words(for: error) ?? error.localizedDescription
    }
  }
}

// MARK: - UIKit-backed monospace editor with line numbers, active-line tint, and git gutter

@MainActor
final class CodeEditorBridge {
  fileprivate weak var textView: GutterCodeTextView?

  func undo() {
    textView?.undoManager?.undo()
    textView?.notifyChange()
  }

  func redo() {
    textView?.undoManager?.redo()
    textView?.notifyChange()
  }

  func indent(outdent: Bool) {
    textView?.adjustIndent(outdent: outdent)
  }

  func dismissKeyboard() {
    textView?.resignFirstResponder()
  }

  func scroll(to range: NSRange) {
    textView?.scrollToMatch(range)
  }

  func replace(range: NSRange, with replacement: String) {
    textView?.replaceRangeWithUndo(range, with: replacement)
  }

  func replaceAll(with replacement: String) {
    guard let tv = textView else { return }
    let full = NSRange(location: 0, length: (tv.text as NSString).length)
    tv.replaceRangeWithUndo(full, with: replacement)
  }
}

private struct CodeEditorRepresentable: UIViewRepresentable {
  @Binding var text: String
  let changes: CodeChanges?
  let matches: [NSRange]
  let currentMatchIndex: Int
  let bridge: CodeEditorBridge
  let onUndoStateChanged: (Bool, Bool) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

  func makeUIView(context: Context) -> GutterCodeTextView {
    let view = GutterCodeTextView()
    view.delegate = context.coordinator
    view.onUndoState = onUndoStateChanged
    view.text = text
    view.changes = changes
    view.applyHighlights(matches: matches, currentIndex: currentMatchIndex)
    bridge.textView = view
    return view
  }

  func updateUIView(_ view: GutterCodeTextView, context: Context) {
    context.coordinator.parent = self
    bridge.textView = view
    view.onUndoState = onUndoStateChanged
    view.changes = changes
    if view.text != text {
      let selected = view.selectedRange
      view.text = text
      let clamped = min(selected.location, (text as NSString).length)
      view.selectedRange = NSRange(location: clamped, length: 0)
    }
    view.applyHighlights(matches: matches, currentIndex: currentMatchIndex)
    view.setNeedsDisplay()
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: CodeEditorRepresentable
    init(parent: CodeEditorRepresentable) { self.parent = parent }

    func textViewDidChange(_ textView: UITextView) {
      let next = textView.text ?? ""
      if parent.text != next { parent.text = next }
      (textView as? GutterCodeTextView)?.refreshVisuals()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      (textView as? GutterCodeTextView)?.setNeedsDisplay()
    }
  }
}

/// `UITextView` subclass drawing synchronized line numbers, git change bars, and current-line tint.
private final class GutterCodeTextView: UITextView {
  var changes: CodeChanges?
  var onUndoState: ((Bool, Bool) -> Void)?
  private let gutterWidth: CGFloat = 46
  private var lastMatches: [NSRange] = []
  private var lastCurrentIndex = 0

  init() {
    super.init(frame: .zero, textContainer: nil)
    backgroundColor = .clear
    font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    textColor = UIColor(Palette.ink)
    tintColor = UIColor(Palette.control)
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    smartQuotesType = .no
    smartDashesType = .no
    smartInsertDeleteType = .no
    alwaysBounceVertical = true
    keyboardDismissMode = .interactive
    textContainerInset = UIEdgeInsets(top: 10, left: gutterWidth + 8, bottom: 32, right: 12)
    textContainer.lineFragmentPadding = 0
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func notifyChange() {
    delegate?.textViewDidChange?(self)
    refreshVisuals()
  }

  func refreshVisuals() {
    onUndoState?(undoManager?.canUndo ?? false, undoManager?.canRedo ?? false)
    setNeedsDisplay()
  }

  func adjustIndent(outdent: Bool) {
    let ns = text as NSString
    let sel = selectedRange
    let lineRange = ns.lineRange(for: sel)
    let lines = ns.substring(with: lineRange).components(separatedBy: "\n")
    let updated: [String] = lines.enumerated().map { idx, line in
      // Preserve trailing empty element produced by terminating newline
      if idx == lines.count - 1 && line.isEmpty && lines.count > 1 { return line }
      if outdent {
        if line.hasPrefix("  ") { return String(line.dropFirst(2)) }
        if line.hasPrefix("\t") || line.hasPrefix(" ") { return String(line.dropFirst(1)) }
        return line
      } else {
        return "  " + line
      }
    }
    let replacement = updated.joined(separator: "\n")
    replaceRangeWithUndo(lineRange, with: replacement)
  }

  func replaceRangeWithUndo(_ range: NSRange, with replacement: String) {
    guard range.location != NSNotFound,
      let start = position(from: beginningOfDocument, offset: range.location),
      let end = position(from: start, offset: range.length),
      let textRange = textRange(from: start, to: end)
    else { return }
    replace(textRange, withText: replacement)
    notifyChange()
  }

  func scrollToMatch(_ range: NSRange) {
    guard range.location + range.length <= (text as NSString).length else { return }
    selectedRange = range
    scrollRangeToVisible(range)
    setNeedsDisplay()
  }

  func applyHighlights(matches: [NSRange], currentIndex: Int) {
    guard matches != lastMatches || currentIndex != lastCurrentIndex else { return }
    lastMatches = matches
    lastCurrentIndex = currentIndex
    let full = NSRange(location: 0, length: textStorage.length)
    textStorage.beginEditing()
    textStorage.removeAttribute(.backgroundColor, range: full)
    let matchBg = UIColor(Palette.searchMark)
    let currentBg = UIColor(Palette.paneAgent).withAlphaComponent(0.36)
    for (idx, range) in matches.enumerated() where range.location + range.length <= textStorage.length {
      textStorage.addAttribute(.backgroundColor, value: idx == currentIndex ? currentBg : matchBg, range: range)
    }
    textStorage.endEditing()
  }

  override func draw(_ rect: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext() else {
      super.draw(rect)
      return
    }
    let ns = text as NSString
    let visibleRect = CGRect(origin: contentOffset, size: bounds.size)
    let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
    let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

    // Current line highlight
    let currentLineRange = ns.lineRange(for: NSRange(location: min(selectedRange.location, ns.length), length: 0))
    let currentGlyphs = layoutManager.glyphRange(forCharacterRange: currentLineRange, actualCharacterRange: nil)
    if currentGlyphs.length > 0 {
      var lineRect = layoutManager.lineFragmentRect(forGlyphAt: currentGlyphs.location, effectiveRange: nil)
      lineRect.origin.y += textContainerInset.top
      let highlightRect = CGRect(x: 0, y: lineRect.minY, width: bounds.width, height: lineRect.height)
      ctx.setFillColor(UIColor(Palette.control).withAlphaComponent(0.08).cgColor)
      ctx.fill(highlightRect)
    }

    // Compute line number at start of visible range
    var lineNumber = 1
    var scan = 0
    while scan < charRange.location {
      let r = ns.lineRange(for: NSRange(location: scan, length: 0))
      if r.length == 0 { break }
      lineNumber += 1
      scan = NSMaxRange(r)
    }

    let numFont = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    let activeNumFont = UIFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
    let mutedAttrs: [NSAttributedString.Key: Any] = [
      .font: numFont,
      .foregroundColor: UIColor(Palette.faint),
    ]
    let activeAttrs: [NSAttributedString.Key: Any] = [
      .font: activeNumFont,
      .foregroundColor: UIColor(Palette.control),
    ]

    var pos = charRange.location
    let endPos = min(NSMaxRange(charRange), ns.length)
    repeat {
      let lineRange = ns.lineRange(for: NSRange(location: pos, length: 0))
      let glyphs = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
      let fragmentRect: CGRect
      if glyphs.length > 0 {
        fragmentRect = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      } else {
        fragmentRect = layoutManager.extraLineFragmentRect
      }
      if fragmentRect.height > 0 {
        let y = fragmentRect.minY + textContainerInset.top
        let isCurrent = lineRange.location == currentLineRange.location
        let label = "\(lineNumber)" as NSString
        let attrs = isCurrent ? activeAttrs : mutedAttrs
        let size = label.size(withAttributes: attrs)
        label.draw(
          at: CGPoint(x: gutterWidth - size.width - 4, y: y + (fragmentRect.height - size.height) / 2),
          withAttributes: attrs)

        // Git gutter change bar / deletion notch
        if changes?.changed.contains(lineNumber) == true {
          ctx.setFillColor(UIColor(Palette.ghOpen).cgColor)
          ctx.fill(CGRect(x: 4, y: y, width: 3, height: fragmentRect.height))
        } else if changes?.removedBefore.contains(lineNumber) == true {
          ctx.setFillColor(UIColor(Palette.ghClosed).cgColor)
          let path = CGMutablePath()
          path.move(to: CGPoint(x: 4, y: y - 4))
          path.addLine(to: CGPoint(x: 11, y: y))
          path.addLine(to: CGPoint(x: 4, y: y + 4))
          path.closeSubpath()
          ctx.addPath(path)
          ctx.fillPath()
        }
      }
      if lineRange.length == 0 { break }
      pos = NSMaxRange(lineRange)
      lineNumber += 1
    } while pos < endPos

    super.draw(rect)
  }
}
