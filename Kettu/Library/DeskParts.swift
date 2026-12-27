import SwiftUI

// The desk pages' parts: a quiet section name, white cards of rows on the gray ground with
// hairlines that start at the text, and the small link at a section's end. Library, Workflow
// tasks, Routines and the Marketplace share them.

/// A section's name with its count, and what goes at its end, such as See all.
struct DeskHeader<Trail: View>: View {
  let title: Text
  var count: Int?
  /// What waits for the user reads in orange, and what failed in red.
  var tone: Tone?
  @ViewBuilder var trail: Trail

  init(_ title: Text, count: Int? = nil, tone: Tone? = nil, @ViewBuilder trail: () -> Trail) {
    self.title = title
    self.count = count
    self.tone = tone
    self.trail = trail()
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      title.foregroundStyle(tone?.ink ?? Palette.ink3).accessibilityAddTraits(.isHeader)
      if let count {
        Text(count, format: .number).monospacedDigit().fontWeight(.regular)
          .foregroundStyle(tone?.ink ?? Palette.faint)
      }
      Spacer(minLength: 8)
      trail
    }
    .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
    .lineLimit(1)
    .padding(.horizontal, 32)
    .frame(minHeight: 28)
    .padding(.top, 14)
    .padding(.bottom, 2)
  }
}

extension DeskHeader where Trail == EmptyView {
  init(_ title: Text, count: Int? = nil, tone: Tone? = nil) {
    self.init(title, count: count, tone: tone) { EmptyView() }
  }
}

/// A section's link, such as See all or Browse, tall enough to tap.
struct DeskLink: View {
  let title: Text
  let action: () -> Void

  init(_ title: Text, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      title.fontWeight(.regular).foregroundStyle(Palette.primaryInk)
        .padding(.horizontal, 12).padding(.vertical, 14)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, -12).padding(.vertical, -14)
  }
}

/// Rows on one white card, a hairline between them from `inset` on.
struct DeskCard<Content: View>: View {
  var inset: CGFloat = 48
  var margin: CGFloat = 16
  @ViewBuilder var content: Content

  init(inset: CGFloat = 48, margin: CGFloat = 16, @ViewBuilder content: () -> Content) {
    self.inset = inset
    self.margin = margin
    self.content = content()
  }

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 { Palette.line.frame(height: 0.5).padding(.leading, inset) }
          row
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .hairlineCard()
    .padding(.horizontal, margin)
  }
}

/// A row of a `DeskCard`: its icon or mark, the name, a gray line under it, and what goes at the
/// end. Without a gray line the name stands whole, and the value at the end takes what is left.
struct DeskRow<Lead: View, Trail: View>: View {
  let title: Text
  var note: Text?
  var noteTint = Palette.ink3
  var noteLines = 1
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail
  @Environment(\.dynamicTypeSize) private var type

  init(
    _ title: Text, note: Text? = nil, noteTint: Color = Palette.ink3, noteLines: Int = 1,
    @ViewBuilder lead: () -> Lead, @ViewBuilder trail: () -> Trail
  ) {
    self.title = title
    self.note = note
    self.noteTint = noteTint
    self.noteLines = noteLines
    self.lead = lead()
    self.trail = trail()
  }

  var body: some View {
    HStack(spacing: 12) {
      lead.foregroundStyle(Palette.iconInk).frame(width: 20)
      VStack(alignment: .leading, spacing: 2) {
        title.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .lineLimit(type.isAccessibilitySize ? 3 : 1)
        if let note {
          note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(noteTint)
            .lineLimit(type.isAccessibilitySize ? nil : noteLines)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: note == nil ? nil : .infinity, alignment: .leading)
      .layoutPriority(note == nil ? 1 : 0)
      if note == nil { Spacer(minLength: 0) }
      trail
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .frame(minHeight: note == nil ? 48 : 58)
    .contentShape(Rectangle())
  }
}

extension DeskRow where Lead == DeskIcon {
  init(
    _ title: Text, icon: ImageResource, note: Text? = nil, noteTint: Color = Palette.ink3, noteLines: Int = 1,
    @ViewBuilder trail: () -> Trail
  ) {
    self.init(title, note: note, noteTint: noteTint, noteLines: noteLines) {
      DeskIcon(icon: icon)
    } trail: {
      trail()
    }
  }
}

/// A row's icon.
struct DeskIcon: View {
  let icon: ImageResource

  var body: some View { Image(icon: icon).font(Typography.icon(20)) }
}

/// What a row that opens a page ends with: a value and a chevron.
struct DeskChevron: View {
  var value: Text?

  var body: some View {
    HStack(spacing: 8) {
      if let value {
        value.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3).monospacedDigit()
          .lineLimit(1)
      }
      Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
        .accessibilityHidden(true)
    }
  }
}

/// A line of small print under a card.
struct DeskNote: View {
  let text: Text

  init(_ text: Text) { self.text = text }

  var body: some View {
    text.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
      .lineSpacing(3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 32)
      .padding(.top, 8)
  }
}

/// A row in place while its section is read for the first time.
struct DeskLoadingRow: View {
  var body: some View {
    HStack(spacing: 10) {
      DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
      Text("Loading…").font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 52)
    .accessibilityElement(children: .combine)
  }
}

/// What a section with nothing in it says: one line, and the way to start.
struct DeskEmpty: View {
  let text: Text
  var action: Text?
  var start: () -> Void = {}

  var body: some View {
    HStack(spacing: 12) {
      text.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let action {
        Button(action: start) { action }.buttonStyle(.secondary(.small)).fixedSize()
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(minHeight: 56)
  }
}

/// A pressed row's wash, clipped by its card.
struct DeskPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.background(configuration.isPressed ? Palette.subtle : .clear)
  }
}

extension View {
  /// The gray ground under a desk page.
  func deskGround() -> some View {
    background {
      ZStack {
        Palette.desk
        ThemeBackgroundLayer(region: .window)
      }
      .ignoresSafeArea()
    }
  }
}

/// A whole page with nothing on it yet: what goes here, and the way to start.
struct DeskBlank<Action: View>: View {
  let icon: ImageResource
  let title: Text
  let text: Text
  @ViewBuilder var action: Action

  init(icon: ImageResource, title: Text, text: Text, @ViewBuilder action: () -> Action) {
    self.icon = icon
    self.title = title
    self.text = text
    self.action = action()
  }

  var body: some View {
    VStack(spacing: 6) {
      Image(icon: icon).font(Typography.icon(30)).foregroundStyle(Palette.faint).padding(.bottom, 8)
      title.font(Typography.scaled(17, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
      text.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3).lineSpacing(3)
      action.padding(.top, 14)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: 320)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.top, 110)
  }
}

extension DeskBlank where Action == EmptyView {
  init(icon: ImageResource, title: Text, text: Text) {
    self.init(icon: icon, title: title, text: text) { EmptyView() }
  }
}
