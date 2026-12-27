import KettuKit
import SwiftUI

// What the pages under Settings share (`.screen.desk`, `.group`, `.group-h`, `.group-f`, `.frow`):
// a `Form` drawn as the kit's groups on the gray ground, white cards of radius 18 with the hairline
// ring, small gray section labels and footnotes, rows led by a line icon in the icon gray, the value
// at the row's end. The form keeps a `List` underneath, so swipe actions, links, pickers, fields and
// toggles behave as in any list.

/// How tight a form's rows are: `.regular` is the kit's `.frow`, `.compact` the computer pages'
/// `.group.c`, which hold many rows.
enum FormDensity {
  case regular, compact

  var minHeight: CGFloat { self == .regular ? 50 : 46 }
  var padding: CGFloat { self == .regular ? 9 : 8 }
  var font: Font {
    self == .regular
      ? Typography.scaled(16, relativeTo: .callout) : Typography.scaled(15.5, relativeTo: .callout)
  }
}

extension EnvironmentValues {
  @Entry var formDensity = FormDensity.regular
  /// Whether a form's leading marks take a 30 point column (`.group.w30`), for computer pages whose
  /// rows carry system logos and agent marks.
  @Entry var formWideIcons = false
}

extension ContainerValues {
  @Entry var formBare = false
  @Entry var formRowInsets: EdgeInsets?
  @Entry var formRowFill: Color?
  @Entry var formFootnote = false
}

/// A section's footnote. A form's sections hand their footers over among their rows, so each footer
/// carries this mark to be told apart and drawn under its card.
struct FormFootnoteMark<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 4) { content }.containerValue(\.formFootnote, true)
  }
}

/// The bar of a page that opens with its own mark and name: the mark and the name come into the bar
/// once the page's own are under it.
private struct HeroTopEdge<Mark: View>: ViewModifier {
  let name: Text
  let mark: Mark
  @State private var passed = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top > 44
      } action: { _, now in
        passed = now
      }
      .toolbar {
        ToolbarItem(placement: .principal) {
          HStack(spacing: 7) {
            mark.frame(width: 24, height: 24)
            name.font(Typography.scaled(17, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
              .lineLimit(1)
          }
          .modifier(TitleGround(color: Palette.desk))
          .opacity(passed ? 1 : 0)
          .offset(y: passed || reduceMotion ? 0 : 8)
          .animation(.easeOut(duration: 0.2), value: passed)
          .accessibilityElement(children: .combine)
          .accessibilityHidden(!passed)
        }
      }
  }
}

extension View {
  /// A page under Settings: its title small in the bar, on the gray ground.
  func formPage(_ title: Text, density: FormDensity = .regular, wideIcons: Bool = false) -> some View {
    deskForm(density, wideIcons: wideIcons)
      .kettuNavigationTitle(title, ground: Palette.desk)
      .navigationBarTitleDisplayMode(.inline)
  }

  /// 带文本副标题的表单页。
  func formPage(
    _ title: Text, subtitle: Text, density: FormDensity = .regular, wideIcons: Bool = false
  ) -> some View {
    deskForm(density, wideIcons: wideIcons)
      .kettuNavigationTitle(title, subtitle: subtitle, ground: Palette.desk)
      .navigationBarTitleDisplayMode(.inline)
  }

  /// 带自定义副标题视图的表单页，如电脑的图标和名称。
  func formPage<Subtitle: View>(
    _ title: Text, density: FormDensity = .regular, wideIcons: Bool = false,
    @ViewBuilder subtitle: @escaping () -> Subtitle
  ) -> some View {
    deskForm(density, wideIcons: wideIcons)
      .kettuNavigationTitle(title, ground: Palette.desk, subtitle: subtitle)
      .navigationBarTitleDisplayMode(.inline)
  }

  /// 归属于某台电脑的表单页：副标题显示系统图标与电脑名称。
  func formPage(
    _ title: Text, computer host: HostModel, density: FormDensity = .regular, wideIcons: Bool = false
  ) -> some View {
    formPage(title, density: density, wideIcons: wideIcons) {
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        Text(verbatim: host.displayName).lineLimit(1)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
  }

  /// A page that opens on a `PageHero` under the bar, with no title of its own.
  func heroPage<Mark: View>(_ name: Text, @ViewBuilder mark: () -> Mark) -> some View {
    formPage(Text(verbatim: "")).modifier(HeroTopEdge(name: name, mark: mark()))
  }

  /// A `Form` drawn as the kit's groups on the gray ground.
  func deskForm(_ density: FormDensity = .regular, wideIcons: Bool = false) -> some View {
    formStyle(DeskFormStyle())
      .scrollContentBackground(.hidden)
      .kettuScrollEdgeSoftTop()
      .background {
        Palette.desk.ignoresSafeArea()
        ThemeBackgroundLayer(region: .window).ignoresSafeArea()
      }
      .labelStyle(FormRowLabelStyle())
      .labeledContentStyle(FormValueStyle())
      .environment(\.formDensity, density)
      .environment(\.formWideIcons, wideIcons)
  }

  /// A row drawn on the page itself, such as a page's centered head, within the cards' margins.
  func formBareRow() -> some View {
    frame(maxWidth: .infinity)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
      .listRowSeparator(.hidden)
      .containerValue(\.formBare, true)
  }

  /// A form row's own padding inside its card, in place of the density's.
  func formRowInsets(_ insets: EdgeInsets) -> some View {
    containerValue(\.formRowInsets, insets)
  }

  /// A form row's own ground inside its card, such as a tinted warning.
  func formRowFill(_ fill: Color) -> some View {
    containerValue(\.formRowFill, fill)
  }
}

/// A `Form` as the kit's groups. Each section becomes its label, a card of its rows and its
/// footnote, as rows of a plain list, so the cards take the kit's radius and ring.
struct DeskFormStyle: FormStyle {
  func makeBody(configuration: Configuration) -> some View {
    DeskFormList(content: configuration.content)
  }
}

private struct DeskFormList<Content: View>: View {
  let content: Content
  @Environment(\.kettuAnchoredBottomBarHeight) private var anchoredBottomBarHeight

  var body: some View {
    List {
      Group(sections: content) { sections in
        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
          if section.header.isEmpty {
            Color.clear.frame(height: index == 0 ? 10 : 22).formPlainRow(EdgeInsets())
          } else {
            FormSectionLabel { section.header }
          }
          FormCard(rows: section.content)
          if !section.footer.isEmpty {
            FormFootnote { section.footer }
          }
        }
      }
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
    .contentMargins(.bottom, 28 + anchoredBottomBarHeight, for: .scrollContent)
  }
}

/// A section's label (`.group-h`): 13.5 points, medium, in the tertiary gray.
private struct FormSectionLabel<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 6) { content }
      .font(Typography.section)
      .foregroundStyle(Palette.ink3)
      .textCase(nil)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityAddTraits(.isHeader)
      .formPlainRow(EdgeInsets(top: 22, leading: 32, bottom: 8, trailing: 32))
  }
}

/// A section's footnote (`.group-f`): 13 points in the tertiary gray, 8 points under the card.
private struct FormFootnote<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 4) { content }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineSpacing(2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .formPlainRow(EdgeInsets(top: 8, leading: 32, bottom: 0, trailing: 32))
  }
}

/// A section's rows on one card; a bare row breaks the card around it.
private struct FormCard: View {
  let rows: SubviewsCollection
  @Environment(\.formDensity) private var density

  var body: some View {
    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
      if row.containerValues.formFootnote {
        FormFootnote { row }
      } else if row.containerValues.formBare {
        row
      } else {
        let first = index == 0 || Self.breaks(rows[index - 1])
        let last = index == rows.count - 1 || Self.breaks(rows[index + 1])
        let pad = density.padding
        let inner = row.containerValues.formRowInsets ?? EdgeInsets(top: pad, leading: 14, bottom: pad, trailing: 14)
        row
          .font(density.font)
          .frame(maxWidth: .infinity, minHeight: density.minHeight - 2 * pad, alignment: .leading)
          .listRowInsets(
            EdgeInsets(top: inner.top, leading: 16 + inner.leading, bottom: inner.bottom, trailing: 16 + inner.trailing)
          )
          .listRowBackground(
            FormCardSlice(first: first, last: last, fill: row.containerValues.formRowFill).padding(.horizontal, 16)
          )
          .listRowSeparator(first ? .hidden : .visible, edges: .top)
          .listRowSeparator(last ? .hidden : .visible, edges: .bottom)
          .listRowSeparatorTint(Palette.line)
          .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] + inner.trailing }
      }
    }
  }
}

extension FormCard {
  fileprivate static func breaks(_ row: Subview) -> Bool {
    row.containerValues.formBare || row.containerValues.formFootnote
  }
}

/// One row's share of a card (`.group`): radius from the active theme (built-in 18) at the
/// card's ends, the hairline ring with its soft shadow, and no edge where it meets the next row.
private struct FormCardSlice: View {
  let first: Bool
  let last: Bool
  var fill: Color?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.kettuProtectedSurface) private var protectedSurface

  var body: some View {
    let radius = Palette.radii(dark: colorScheme == .dark, protected: protectedSurface).card
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0,
      bottomTrailingRadius: last ? radius : 0, topTrailingRadius: first ? radius : 0, style: .continuous)
    Color.clear
      .raised(.card, in: shape)
      .overlay { if let fill { shape.fill(fill) } }
      .padding(.top, first ? 0 : -1)
      .padding(.bottom, last ? 0 : -1)
      .mask {
        Rectangle().padding(.horizontal, -4).padding(.top, first ? -4 : 0).padding(.bottom, last ? -4 : 0)
      }
  }
}

extension View {
  fileprivate func formPlainRow(_ insets: EdgeInsets) -> some View {
    listRowInsets(insets).listRowBackground(Color.clear).listRowSeparator(.hidden)
  }
}

/// A form row's label (`.frow`): the icon in the icon gray at 20 points in its column, 12 points
/// before the title; the divider under the row starts 2 points before the title.
struct FormRowLabelStyle: LabelStyle {
  @Environment(\.formWideIcons) private var wide
  @ScaledMetric(relativeTo: .callout) private var iconSize: CGFloat = 20

  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 12) {
      configuration.icon
        .foregroundStyle(Palette.iconInk)
        .font(.system(size: iconSize - 1))
        .frame(width: iconSize, height: iconSize)
        .padding(.horizontal, wide ? 5 : 1)
      configuration.title
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] - (wide ? 0 : 2) }
    }
  }
}

/// A form row's value (`.frow .val`): 15 points in the secondary gray at the row's end.
struct FormValueStyle: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 0) {
      configuration.label.layoutPriority(1)
      Spacer(minLength: 12)
      configuration.content
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    }
  }
}

/// A section's title with how many rows it holds: "Online  2", the count in the faint gray.
struct CountedHeader: View {
  let title: Text
  let count: Int

  var body: some View {
    HStack(spacing: 6) {
      title
      Text(count, format: .number).monospacedDigit().fontWeight(.regular).foregroundStyle(Palette.faint)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A section's title that names a computer, with its system's mark.
struct ComputerHeader: View {
  let info: HostInfo
  let name: String
  var offline = false

  var body: some View {
    HStack(spacing: 6) {
      HostIcon(info, size: 14, relativeTo: .subheadline)
      Text(verbatim: name)
      if offline { Text("Offline").fontWeight(.regular).foregroundStyle(Palette.faint) }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A row that leaves the app for a web page or iOS Settings.
struct OutLink: View {
  let title: Text
  var icon: ImageResource?
  var value: Text?
  let url: URL

  var body: some View {
    Link(destination: url) {
      LabeledContent {
        HStack(spacing: 6) {
          if let value { value }
          Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
      } label: {
        if let icon {
          Label {
            title
          } icon: {
            Image(icon: icon)
          }
        } else {
          title
        }
      }
    }
    .foregroundStyle(.primary)
  }
}

/// One of a few choices; the chosen one carries the check.
struct ChoiceRow: View {
  let title: Text
  var note: Text?
  let on: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack {
        VStack(alignment: .leading, spacing: 1) {
          // A button's label takes the tint, the secondary style included.
          title.foregroundStyle(Palette.ink)
          if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
        }
        Spacer()
        if on { Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control) }
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// A row's value that opens a menu: the value, then the up-down mark.
struct MenuValue: View {
  let text: Text

  var body: some View {
    HStack(spacing: 5) {
      text.lineLimit(1)
      Image(icon: .upDown).font(Typography.icon(14))
    }
    .foregroundStyle(Palette.ink2)
  }
}

/// A destructive action alone in its section, centered in red.
struct DestructiveRow: View {
  let title: Text
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      title.foregroundStyle(Palette.dangerStrong).frame(maxWidth: .infinity)
    }
  }
}

/// A row with a second line under its title, led by an icon.
struct TwoLineLabel: View {
  let title: Text
  var note: Text?
  let icon: ImageResource

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 1) {
        title
        if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
      }
    } icon: {
      Image(icon: icon)
    }
  }
}

/// A row that stands in while its section reads from a computer or the account.
struct FormLoadingRow: View {
  var body: some View {
    DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
      .frame(maxWidth: .infinity)
      .accessibilityLabel(Text("Loading"))
  }
}

/// A button's row drawn like a link's, with the chevron at its end, for one that opens a sheet.
struct ChevronRow<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 4) {
      HStack { content }.frame(maxWidth: .infinity, alignment: .leading)
      Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
    }
    .contentShape(Rectangle())
  }
}

/// A form row that acts (`.frow.link`): the icon and the title in the primary blue.
struct TintedLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    Label {
      configuration.title.foregroundStyle(Palette.primaryInk)
    } icon: {
      configuration.icon.foregroundStyle(Palette.primaryInk)
    }
  }
}

/// One of a few choices in a card (`.orow`): the radio at the left, the title, its note, and what
/// the choice holds once chosen.
struct RadioRow<Extra: View>: View {
  let title: Text
  var note: Text?
  let on: Bool
  let action: () -> Void
  @ViewBuilder var extra: Extra

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: action) {
        HStack(alignment: .top, spacing: 12) {
          Circle()
            .fill(on ? Palette.control : .clear)
            .overlay {
              if on {
                Circle().fill(.white).frame(width: 8, height: 8)
              } else {
                Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
              }
            }
            .frame(width: 20, height: 20)
            .padding(.top, 1)
          VStack(alignment: .leading, spacing: 1) {
            title.foregroundStyle(Palette.ink)
            if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(on ? .isSelected : [])
      if on { extra.padding(.leading, 32) }
    }
    .padding(.vertical, 2)
  }
}

extension RadioRow where Extra == EmptyView {
  init(title: Text, note: Text? = nil, on: Bool, action: @escaping () -> Void) {
    self.init(title: title, note: note, on: on, action: action) { EmptyView() }
  }
}

/// A destructive form row (`.frow.danger`): the icon and the title in red.
struct DangerLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    Label {
      configuration.title.foregroundStyle(Palette.dangerStrong)
    } icon: {
      configuration.icon.foregroundStyle(Palette.dangerStrong)
    }
  }
}
