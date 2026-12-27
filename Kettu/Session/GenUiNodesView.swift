import KettuKit
import SwiftUI

/// Render context threaded through all Tier-1 GenUI node views.
struct GenUiRenderContext {
  let state: GenUiState
  let readOnly: Bool
  let busy: Bool
  let onChange: (String, GenUiValue) -> Void
  let onButton: (GenUiButtonNode) -> Void
}

/// Renders an ordered list of Tier-1 GenUI nodes, skipping nodes whose `visibleWhen` is false.
struct GenUiNodeListView: View {
  let nodes: [GenUiNode]
  let ctx: GenUiRenderContext

  var body: some View {
    ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
      if GenUiEvaluator.evaluateCondition(node.visibleWhen, state: ctx.state) {
        GenUiNodeView(node: node, ctx: ctx)
          .id(node.id ?? "\(node.typeName)-\(index)")
      }
    }
  }
}

/// Dispatches a single Tier-1 GenUI node to its native SwiftUI representation.
struct GenUiNodeView: View {
  let node: GenUiNode
  let ctx: GenUiRenderContext

  var body: some View {
    switch node {
    case .stack(let n):
      GenUiStackView(node: n, ctx: ctx)
    case .grid(let n):
      GenUiGridView(node: n, ctx: ctx)
    case .tabs(let n):
      GenUiTabsView(node: n, ctx: ctx)
    case .section(let n):
      GenUiSectionView(node: n, ctx: ctx)
    case .divider:
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.vertical, 2)
    case .text(let n):
      GenUiTextView(node: n, ctx: ctx)
    case .metric(let n):
      GenUiMetricView(node: n, ctx: ctx)
    case .badge(let n):
      GenUiBadgeView(node: n, ctx: ctx)
    case .progress(let n):
      GenUiProgressView(node: n, ctx: ctx)
    case .kv(let n):
      GenUiKvView(node: n, ctx: ctx)
    case .callout(let n):
      GenUiCalloutView(node: n, ctx: ctx)
    case .table(let n):
      GenUiTableView(node: n, ctx: ctx)
    case .chart(let n):
      GenUiChartView(node: n, ctx: ctx)
    case .slider(let n):
      GenUiSliderView(node: n, ctx: ctx)
    case .numberInput(let n):
      GenUiNumberInputView(node: n, ctx: ctx)
    case .textInput(let n):
      GenUiTextInputView(node: n, ctx: ctx)
    case .toggle(let n):
      GenUiSwitchView(node: n, ctx: ctx)
    case .segmented(let n):
      GenUiSegmentedView(node: n, ctx: ctx)
    case .select(let n):
      GenUiSelectView(node: n, ctx: ctx)
    case .radioGroup(let n):
      GenUiRadioGroupView(node: n, ctx: ctx)
    case .checkboxGroup(let n):
      GenUiCheckboxGroupView(node: n, ctx: ctx)
    case .datePicker(let n):
      GenUiDatePickerView(node: n, ctx: ctx)
    case .button(let n):
      GenUiButtonView(button: n, ctx: ctx)
    case .unknown(let type, _, _):
      // Gracefully degrade unknown future node types without breaking the card.
      if !type.isEmpty {
        HStack(spacing: 6) {
          Image(icon: .info).font(Typography.icon(13)).foregroundStyle(Palette.faint)
          Text("Unsupported block (\(type))")
            .threadFont(12, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
  }
}

// MARK: - Tone Helpers

enum GenUiStyle {
  static func textColor(_ tone: GenUiTone?) -> Color {
    switch tone {
    case .neutral: Palette.ink2
    case .accent: Palette.primaryInk
    case .ok: Palette.success
    case .warn: Palette.warning
    case .danger: Palette.danger
    case .fox: Palette.att
    case nil: Palette.ink
    }
  }

  static func fillColor(_ tone: GenUiTone?) -> Color {
    switch tone {
    case .ok: Palette.success
    case .warn: Palette.warning
    case .danger: Palette.danger
    case .fox: Palette.attDot
    case .neutral: Palette.ink3
    case .accent, nil: Palette.control
    }
  }

  static func badgeTint(_ tone: GenUiTone?) -> Color {
    switch tone {
    case .accent: Palette.primaryBg
    case .ok: Palette.successTint
    case .warn: Palette.warningTint
    case .danger: Palette.dangerTint
    case .fox: Palette.attTint
    case .neutral, nil: Palette.subtle
    }
  }

  static func badgeInk(_ tone: GenUiTone?) -> Color {
    switch tone {
    case .accent: Palette.primaryInk
    case .ok: Palette.success
    case .warn: Palette.warning
    case .danger: Palette.danger
    case .fox: Palette.att
    case .neutral, nil: Palette.ink2
    }
  }

  static func calloutTint(_ tone: GenUiTone?) -> Color {
    switch tone {
    case .accent: Palette.primaryBg
    case .ok: Palette.successTint
    case .warn: Palette.warningTint
    case .danger: Palette.dangerTint
    case .fox: Palette.attTint
    case .neutral, nil: Palette.infoTint
    }
  }

  static func chartColor(_ tone: GenUiTone?, index: Int) -> Color {
    switch tone {
    case .accent:
      return Palette.control
    case .ok:
      return Palette.success
    case .warn:
      return Palette.warning
    case .danger:
      return Palette.danger
    case .fox:
      return Palette.attDot
    case .neutral:
      return Palette.ink3
    case nil:
      let palette: [Color] = [
        Palette.control, Palette.success, Palette.attDot, Palette.merged, Palette.warning,
        Palette.danger, Palette.ink3,
      ]
      return palette[index % palette.count]
    }
  }

  static func formatMetric(_ value: GenUiValue?, precision: Int?) -> String {
    guard let value else { return "—" }
    switch value {
    case .null:
      return "—"
    case .number(let number):
      guard number.isFinite else { return "—" }
      let formatter = NumberFormatter()
      formatter.numberStyle = .decimal
      formatter.usesGroupingSeparator = true
      if let precision {
        let clamped = max(0, min(6, precision))
        formatter.minimumFractionDigits = clamped
        formatter.maximumFractionDigits = clamped
      } else {
        let isWhole = number.rounded(.towardZero) == number
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = isWhole ? 0 : 2
      }
      let normalized = number == 0 ? 0.0 : number
      return formatter.string(from: NSNumber(value: normalized)) ?? GenUiValue.formatNumber(number)
    default:
      return value.displayString
    }
  }
}

// MARK: - Layout Nodes

private struct GenUiStackView: View {
  let node: GenUiStackNode
  let ctx: GenUiRenderContext

  private var spacing: CGFloat {
    switch node.gap {
    case .sm: 6
    case .lg: 16
    case .md, nil: 10
    }
  }

  var body: some View {
    if node.direction == .horizontal {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .center, spacing: spacing) {
          GenUiNodeListView(nodes: node.children, ctx: ctx)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: spacing) {
        GenUiNodeListView(nodes: node.children, ctx: ctx)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

private struct GenUiGridView: View {
  let node: GenUiGridNode
  let ctx: GenUiRenderContext
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  private var columnCount: Int {
    let requested = max(1, min(4, node.columns ?? 2))
    // Keep narrow phone widths legible by capping 4-column grids at 2 columns.
    if horizontalSizeClass == .compact && requested >= 4 { return 2 }
    return requested
  }

  var body: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: columnCount)
    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
      GenUiNodeListView(nodes: node.children, ctx: ctx)
    }
  }
}

private struct GenUiTabsView: View {
  let node: GenUiTabsNode
  let ctx: GenUiRenderContext
  @State private var activeId: String

  init(node: GenUiTabsNode, ctx: GenUiRenderContext) {
    self.node = node
    self.ctx = ctx
    _activeId = State(initialValue: node.defaultTab ?? node.tabs.first?.id ?? "")
  }

  private var activeTab: GenUiTabsNode.TabItem? {
    node.tabs.first(where: { $0.id == activeId }) ?? node.tabs.first
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 2) {
          ForEach(node.tabs) { tab in
            let selected = activeTab?.id == tab.id
            Button {
              withAnimation(.snappy(duration: 0.2)) { activeId = tab.id }
            } label: {
              Text(verbatim: tab.label)
                .threadFont(12.5, selected ? .semibold : .medium, relativeTo: .caption)
                .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background {
                  if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                      .fill(Palette.raised)
                      .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                  }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
        .padding(3)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      }

      if let activeTab {
        VStack(alignment: .leading, spacing: 10) {
          GenUiNodeListView(nodes: activeTab.children, ctx: ctx)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}

private struct GenUiSectionView: View {
  let node: GenUiSectionNode
  let ctx: GenUiRenderContext
  @Environment(\.openInPlace) private var openInPlace
  @State private var open: Bool

  init(node: GenUiSectionNode, ctx: GenUiRenderContext) {
    self.node = node
    self.ctx = ctx
    _open = State(initialValue: node.defaultOpen ?? true)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if node.collapsible == true {
        Button {
          openInPlace { open.toggle() }
        } label: {
          HStack(spacing: 8) {
            heading
            Spacer(minLength: 4)
            Image(icon: open ? .chevronDown : .chevronRight)
              .font(Typography.icon(13))
              .foregroundStyle(Palette.ink3)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        heading
      }

      if open {
        VStack(alignment: .leading, spacing: 10) {
          GenUiNodeListView(nodes: node.children, ctx: ctx)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var heading: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: node.title)
        .threadFont(13.5, .semibold, relativeTo: .footnote)
        .foregroundStyle(Palette.ink)
      if let subtitle = node.subtitle, !subtitle.isEmpty {
        Text(verbatim: subtitle)
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
      }
    }
  }
}

// MARK: - Display Nodes

private struct GenUiTextView: View {
  let node: GenUiTextNode
  let ctx: GenUiRenderContext

  var body: some View {
    let text = GenUiEvaluator.interpolate(node.content, state: ctx.state)
    let font: Font =
      if node.mono == true {
        Typography.mono(node.size == .sm ? 12 : node.size == .lg ? 14 : 13, relativeTo: .footnote)
      } else {
        switch node.size {
        case .sm: Typography.scaled(12.5, relativeTo: .caption)
        case .lg: Typography.scaled(15, .medium, relativeTo: .callout)
        case .md, nil: Typography.scaled(13.5, relativeTo: .footnote)
        }
      }
    Text(verbatim: text)
      .font(font)
      .foregroundStyle(GenUiStyle.textColor(node.tone))
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct GenUiMetricView: View {
  let node: GenUiMetricNode
  let ctx: GenUiRenderContext

  var body: some View {
    let evaluated: GenUiValue? =
      if let expr = node.expr {
        GenUiEvaluator.evaluate(expr, state: ctx.state)
      } else {
        node.value
      }
    let formatted = GenUiStyle.formatMetric(evaluated, precision: node.precision)
    let deltaText: String? =
      if let deltaExpr = node.deltaExpr {
        GenUiEvaluator.evaluate(deltaExpr, state: ctx.state)?.displayString
      } else if let delta = node.delta {
        GenUiEvaluator.interpolate(delta, state: ctx.state)
      } else {
        nil
      }

    VStack(alignment: .leading, spacing: 3) {
      Text(verbatim: GenUiEvaluator.interpolate(node.label, state: ctx.state))
        .threadFont(11.5, relativeTo: .caption)
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
      Text(verbatim: "\(node.prefix ?? "")\(formatted)\(node.suffix ?? "")")
        .threadFont(20, .semibold, relativeTo: .title3)
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      if let deltaText, !deltaText.isEmpty {
        Text(verbatim: deltaText)
          .threadFont(11.5, relativeTo: .caption)
          .foregroundStyle(GenUiStyle.textColor(node.deltaTone ?? .neutral))
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

private struct GenUiBadgeView: View {
  let node: GenUiBadgeNode
  let ctx: GenUiRenderContext

  var body: some View {
    Text(verbatim: GenUiEvaluator.interpolate(node.text, state: ctx.state))
      .threadFont(11.5, .medium, relativeTo: .caption)
      .foregroundStyle(GenUiStyle.badgeInk(node.tone))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(GenUiStyle.badgeTint(node.tone), in: Capsule())
      .fixedSize()
  }
}

private struct GenUiProgressView: View {
  let node: GenUiProgressNode
  let ctx: GenUiRenderContext

  var body: some View {
    let rawVal: Double =
      if let expr = node.expr {
        GenUiEvaluator.evaluate(expr, state: ctx.state)?.numericCoercion ?? 0
      } else {
        node.value ?? 0
      }
    let maxValue = (node.max ?? 100) > 0 ? (node.max ?? 100) : 100
    let fraction = min(1, max(0, rawVal.isFinite ? rawVal / maxValue : 0))

    VStack(alignment: .leading, spacing: 5) {
      if let label = node.label {
        HStack {
          Text(verbatim: GenUiEvaluator.interpolate(label, state: ctx.state))
            .threadFont(12.5, relativeTo: .caption)
            .foregroundStyle(Palette.ink2)
          Spacer(minLength: 8)
          Text(verbatim: "\(Int((fraction * 100).rounded()))%")
            .threadFont(12.5, .medium, relativeTo: .caption)
            .monospacedDigit()
            .foregroundStyle(Palette.ink2)
        }
      }
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(Palette.subtle)
          Capsule()
            .fill(GenUiStyle.fillColor(node.tone))
            .frame(width: max(0, proxy.size.width * fraction))
            .animation(.easeOut(duration: 0.2), value: fraction)
        }
      }
      .frame(height: 6)
    }
  }
}

private struct GenUiKvView: View {
  let node: GenUiKvNode
  let ctx: GenUiRenderContext

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      ForEach(Array(node.items.enumerated()), id: \.offset) { _, item in
        let display: String = {
          if let expr = item.expr {
            guard let v = GenUiEvaluator.evaluate(expr, state: ctx.state), v != .null else { return "—" }
            return v.displayString
          }
          if let value = item.value {
            if case .string(let s) = value {
              return GenUiEvaluator.interpolate(s, state: ctx.state)
            }
            return value == .null ? "—" : value.displayString
          }
          return "—"
        }()

        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(verbatim: item.label)
            .threadFont(13, relativeTo: .footnote)
            .foregroundStyle(Palette.ink3)
          Spacer(minLength: 8)
          Text(verbatim: display)
            .font(
              item.mono == true
                ? Typography.mono(12.5, relativeTo: .footnote).weight(.medium)
                : Typography.scaled(13, .medium, relativeTo: .footnote)
            )
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 7)
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      }
    }
  }
}

private struct GenUiCalloutView: View {
  let node: GenUiCalloutNode
  let ctx: GenUiRenderContext

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(alignment: .leading, spacing: 3) {
      if let title = node.title, !title.isEmpty {
        Text(verbatim: GenUiEvaluator.interpolate(title, state: ctx.state))
          .threadFont(13, .semibold, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
      }
      Text(verbatim: GenUiEvaluator.interpolate(node.content, state: ctx.state))
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(GenUiStyle.calloutTint(node.tone), in: shape)
    .overlay(
      shape.strokeBorder(node.tone == .danger ? Palette.dangerBorder : Palette.lineSubtle, lineWidth: 0.5)
    )
  }
}

// MARK: - Interactive Table Node

private struct GenUiTableView: View {
  let node: GenUiTableNode
  let ctx: GenUiRenderContext

  @State private var query = ""
  @State private var activeFilterIndex: Int?
  @State private var sortKey: String?
  @State private var sortDesc: Bool

  init(node: GenUiTableNode, ctx: GenUiRenderContext) {
    self.node = node
    self.ctx = ctx
    _sortKey = State(initialValue: node.defaultSort?.key)
    _sortDesc = State(initialValue: node.defaultSort?.desc ?? false)
  }

  private var selectable: GenUiTableNode.Selectable { node.selectable ?? .none }

  private var selectedIds: Set<String> {
    guard let key = node.bindSelection, let raw = ctx.state[key] else { return [] }
    switch raw {
    case .stringArray(let values): return Set(values)
    case .string(let value) where !value.isEmpty: return [value]
    default: return []
    }
  }

  private var filteredRows: [GenUiTableNode.Row] {
    var rows = node.rows
    if let idx = activeFilterIndex, let filters = node.filters, filters.indices.contains(idx) {
      let filter = filters[idx]
      rows = rows.filter { $0.cells[filter.key] == filter.value }
    }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !trimmed.isEmpty {
      rows = rows.filter { row in
        node.columns.contains { col in
          (row.cells[col.key]?.displayString ?? "").lowercased().contains(trimmed)
        }
      }
    }
    if let sortKey {
      rows.sort { a, b in
        let va = a.cells[sortKey]
        let vb = b.cells[sortKey]
        if case .number(let na)? = va, case .number(let nb)? = vb {
          return sortDesc ? na > nb : na < nb
        }
        let cmp = (va?.displayString ?? "").localizedStandardCompare(vb?.displayString ?? "")
        return sortDesc ? cmp == .orderedDescending : cmp == .orderedAscending
      }
    }
    return rows
  }

  private func toggleSort(_ key: String) {
    if sortKey == key {
      sortDesc.toggle()
    } else {
      sortKey = key
      sortDesc = false
    }
  }

  private func toggleRow(_ rowId: String) {
    guard !ctx.readOnly, !ctx.busy, selectable != .none, let bindKey = node.bindSelection else { return }
    if selectable == .single {
      ctx.onChange(bindKey, .string(selectedIds.contains(rowId) ? "" : rowId))
      return
    }
    var next = selectedIds
    if next.contains(rowId) {
      next.remove(rowId)
    } else {
      next.insert(rowId)
    }
    // Preserve row order for deterministic output.
    let ordered = node.rows.map(\.id).filter { next.contains($0) }
    ctx.onChange(bindKey, .stringArray(ordered))
  }

  private func toggleAllVisible(_ rows: [GenUiTableNode.Row]) {
    guard !ctx.readOnly, !ctx.busy, selectable == .multi, let bindKey = node.bindSelection else { return }
    let allSelected = !rows.isEmpty && rows.allSatisfy { selectedIds.contains($0.id) }
    var next = selectedIds
    for row in rows {
      if allSelected { next.remove(row.id) } else { next.insert(row.id) }
    }
    let ordered = node.rows.map(\.id).filter { next.contains($0) }
    ctx.onChange(bindKey, .stringArray(ordered))
  }

  var body: some View {
    let rows = filteredRows
    let showToolbar = node.searchable == true || (node.filters?.isEmpty == false)

    VStack(alignment: .leading, spacing: 8) {
      if showToolbar {
        VStack(alignment: .leading, spacing: 6) {
          if node.searchable == true {
            HStack(spacing: 6) {
              Image(icon: .search).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
              TextField(
                node.searchPlaceholder ?? String(localized: "Search…"),
                text: $query
              )
              .threadFont(13, relativeTo: .footnote)
              .foregroundStyle(Palette.ink)
              if !query.isEmpty {
                Button {
                  query = ""
                } label: {
                  Image(icon: .xCircle).font(Typography.icon(14)).foregroundStyle(Palette.faint)
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          }

          if let filters = node.filters, !filters.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 5) {
                filterChip(label: String(localized: "All"), active: activeFilterIndex == nil) {
                  activeFilterIndex = nil
                }
                ForEach(Array(filters.enumerated()), id: \.offset) { idx, filter in
                  filterChip(label: filter.label, active: activeFilterIndex == idx) {
                    activeFilterIndex = activeFilterIndex == idx ? nil : idx
                  }
                }
              }
            }
          }
        }
      }

      ScrollView(.horizontal, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 0) {
          // Header row
          HStack(spacing: 0) {
            if selectable != .none {
              Group {
                if selectable == .multi {
                  let allSelected = !rows.isEmpty && rows.allSatisfy { selectedIds.contains($0.id) }
                  Button {
                    toggleAllVisible(rows)
                  } label: {
                    ChoiceMark(multi: true, on: allSelected)
                  }
                  .buttonStyle(.plain)
                  .disabled(ctx.readOnly || ctx.busy)
                  .accessibilityLabel(Text("Select all"))
                } else {
                  Color.clear.frame(width: 18, height: 18)
                }
              }
              .frame(width: 34, alignment: .center)
            }

            ForEach(node.columns) { col in
              let isSorted = sortKey == col.key
              let labelText = col.label + (col.sortable == true && isSorted ? (sortDesc ? " ↓" : " ↑") : "")
              Group {
                if col.sortable == true {
                  Button {
                    toggleSort(col.key)
                  } label: {
                    Text(verbatim: labelText)
                      .frame(maxWidth: .infinity, alignment: col.numeric == true ? .trailing : .leading)
                  }
                  .buttonStyle(.plain)
                } else {
                  Text(verbatim: labelText)
                    .frame(maxWidth: .infinity, alignment: col.numeric == true ? .trailing : .leading)
                }
              }
              .threadFont(12, .medium, relativeTo: .caption)
              .foregroundStyle(isSorted ? Palette.ink : Palette.ink3)
              .padding(.horizontal, 8)
              .padding(.vertical, 7)
              .frame(minWidth: col.numeric == true ? 76 : 112)
            }
          }

          Rectangle().fill(Palette.line).frame(height: 0.5)

          if rows.isEmpty {
            Text("No matching rows")
              .threadFont(12.5, relativeTo: .caption)
              .foregroundStyle(Palette.ink3)
              .padding(.vertical, 16)
              .padding(.horizontal, 12)
          } else {
            ForEach(rows) { row in
              let isSelected = selectedIds.contains(row.id)
              HStack(spacing: 0) {
                if selectable != .none {
                  ChoiceMark(multi: selectable == .multi, on: isSelected)
                    .frame(width: 34, alignment: .center)
                }
                ForEach(node.columns) { col in
                  let cell = row.cells[col.key]
                  let text = (cell == nil || cell == .null) ? "—" : (cell?.displayString ?? "—")
                  Text(verbatim: text)
                    .font(
                      col.mono == true
                        ? Typography.mono(12, relativeTo: .caption)
                        : Typography.scaled(12.5, relativeTo: .caption)
                    )
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .frame(
                      minWidth: col.numeric == true ? 76 : 112,
                      alignment: col.numeric == true ? .trailing : .leading)
                }
              }
              .background(isSelected ? Palette.controlTint : Color.clear)
              .contentShape(Rectangle())
              .onTapGesture {
                if selectable != .none { toggleRow(row.id) }
              }
              Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
            }
          }
        }
      }
    }
  }

  private func filterChip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: label)
        .threadFont(12, active ? .medium : .regular, relativeTo: .caption)
        .foregroundStyle(active ? Palette.primaryInk : Palette.ink2)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(active ? Palette.primaryBg : Color.clear, in: Capsule())
        .overlay(
          Capsule().strokeBorder(active ? Palette.control.opacity(0.36) : Palette.line, lineWidth: 0.5)
        )
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Interactive Chart Node (Bar / Line / Donut)

private struct GenUiChartView: View {
  let node: GenUiChartNode
  let ctx: GenUiRenderContext
  @State private var localSelected: String?

  private var selectedLabel: String? {
    if let bind = node.bindSelected, case .string(let val)? = ctx.state[bind] {
      return val.isEmpty ? nil : val
    }
    return localSelected
  }

  private func pick(_ label: String) {
    let next = selectedLabel == label ? "" : label
    localSelected = next.isEmpty ? nil : next
    if let bind = node.bindSelected, !ctx.readOnly, !ctx.busy {
      ctx.onChange(bind, .string(next))
    }
  }

  private var chartHeight: CGFloat {
    CGFloat(max(140, min(360, node.height ?? 180)))
  }

  private var activePoint: GenUiChartNode.Point? {
    guard let selectedLabel else { return nil }
    return node.data.first(where: { $0.label == selectedLabel })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      switch node.chartType {
      case .bar:
        barChart
      case .line:
        lineChart
      case .donut:
        donutChart
      }

      if let note = activePoint?.note, !note.isEmpty {
        Text(verbatim: note)
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
  }

  private var barChart: some View {
    let maxVal = max(1.0, node.data.map { abs($0.value) }.max() ?? 1.0)
    let plotH = max(72, chartHeight - 44)
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .bottom, spacing: 10) {
        ForEach(Array(node.data.enumerated()), id: \.offset) { idx, pt in
          let isSelected = selectedLabel == pt.label
          let ratio = max(0, pt.value) / maxVal
          let barH = max(4, CGFloat(ratio) * plotH)
          Button {
            pick(pt.label)
          } label: {
            VStack(spacing: 4) {
              Text(verbatim: "\(GenUiValue.formatNumber(pt.value))\(node.unit ?? "")")
                .threadFont(10.5, relativeTo: .caption2)
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(GenUiStyle.chartColor(pt.tone, index: idx))
                .frame(width: 28, height: barH)
                .opacity(selectedLabel != nil && !isSelected ? 0.38 : 1)
              Text(verbatim: pt.label)
                .threadFont(10.5, isSelected ? .semibold : .regular, relativeTo: .caption2)
                .foregroundStyle(isSelected ? Palette.primaryInk : Palette.ink3)
                .lineLimit(1)
            }
            .frame(minWidth: 40)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 4)
      .frame(minHeight: chartHeight, alignment: .bottom)
    }
  }

  private var lineChart: some View {
    let maxVal = max(1.0, node.data.map { abs($0.value) }.max() ?? 1.0)
    return GeometryReader { proxy in
      let width = max(120, proxy.size.width)
      let padTop: CGFloat = 24
      let padBottom: CGFloat = 24
      let padX: CGFloat = 18
      let plotW = max(20, width - padX * 2)
      let plotH = max(50, chartHeight - padTop - padBottom)
      let count = max(1, node.data.count)
      let points: [(CGPoint, GenUiChartNode.Point, Int)] = node.data.enumerated().map { idx, pt in
        let x = padX + (count == 1 ? plotW / 2 : (CGFloat(idx) / CGFloat(count - 1)) * plotW)
        let y = padTop + plotH - CGFloat(max(0, pt.value) / maxVal) * plotH
        return (CGPoint(x: x, y: y), pt, idx)
      }

      ZStack(alignment: .topLeading) {
        // Baseline + area + polyline
        Path { path in
          path.move(to: CGPoint(x: padX, y: padTop + plotH))
          path.addLine(to: CGPoint(x: width - padX, y: padTop + plotH))
        }
        .stroke(Palette.lineSubtle, lineWidth: 1)

        if points.count > 1 {
          Path { path in
            path.move(to: CGPoint(x: points[0].0.x, y: padTop + plotH))
            for item in points { path.addLine(to: item.0) }
            path.addLine(to: CGPoint(x: points[points.count - 1].0.x, y: padTop + plotH))
            path.closeSubpath()
          }
          .fill(Palette.control.opacity(0.12))

          Path { path in
            path.move(to: points[0].0)
            for item in points.dropFirst() { path.addLine(to: item.0) }
          }
          .stroke(Palette.control, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }

        ForEach(points, id: \.2) { pos, pt, idx in
          let isSelected = selectedLabel == pt.label
          Button {
            pick(pt.label)
          } label: {
            Circle()
              .fill(GenUiStyle.chartColor(pt.tone, index: 0))
              .frame(width: isSelected ? 11 : 8, height: isSelected ? 11 : 8)
              .overlay(Circle().stroke(Palette.card, lineWidth: 1.5))
              .frame(width: 28, height: 28)
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .position(pos)

          Text(verbatim: "\(GenUiValue.formatNumber(pt.value))\(node.unit ?? "")")
            .threadFont(10, relativeTo: .caption2)
            .monospacedDigit()
            .foregroundStyle(Palette.ink2)
            .position(x: pos.x, y: max(10, pos.y - 14))

          Text(verbatim: pt.label)
            .threadFont(10, isSelected ? .semibold : .regular, relativeTo: .caption2)
            .foregroundStyle(isSelected ? Palette.primaryInk : Palette.ink3)
            .position(x: pos.x, y: chartHeight - 10)
        }
      }
    }
    .frame(height: chartHeight)
  }

  private var donutChart: some View {
    let total = node.data.reduce(0.0) { $0 + max(0, $1.value) }
    let size = min(chartHeight, 148)
    let slices: [(pt: GenUiChartNode.Point, idx: Int, start: Double, end: Double)] = {
      var cursor = 0.0
      return node.data.enumerated().map { idx, pt in
        let frac = total > 0 ? max(0, pt.value) / total : 0
        let start = cursor
        cursor += frac
        return (pt, idx, start, cursor)
      }
    }()

    return HStack(alignment: .center, spacing: 14) {
      ZStack {
        ForEach(slices, id: \.idx) { slice in
          let isSelected = selectedLabel == slice.pt.label
          Circle()
            .trim(from: slice.start, to: max(slice.start, slice.end - 0.004))
            .stroke(
              GenUiStyle.chartColor(slice.pt.tone, index: slice.idx),
              style: StrokeStyle(lineWidth: isSelected ? 20 : 16, lineCap: .butt)
            )
            .rotationEffect(.degrees(-90))
            .opacity(selectedLabel != nil && !isSelected ? 0.38 : 1)
        }
        VStack(spacing: 1) {
          let displayVal = activePoint?.value ?? total
          Text(verbatim: "\(GenUiValue.formatNumber(displayVal))\(node.unit ?? "")")
            .threadFont(14, .semibold, relativeTo: .subheadline)
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
          Text(verbatim: activePoint?.label ?? String(localized: "Total"))
            .threadFont(10.5, relativeTo: .caption2)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        .padding(.horizontal, 22)
      }
      .frame(width: size, height: size)

      VStack(alignment: .leading, spacing: 4) {
        ForEach(Array(node.data.enumerated()), id: \.offset) { idx, pt in
          let isSelected = selectedLabel == pt.label
          let pct = total > 0 ? Int(((max(0, pt.value) / total) * 100).rounded()) : 0
          Button {
            pick(pt.label)
          } label: {
            HStack(spacing: 6) {
              Circle()
                .fill(GenUiStyle.chartColor(pt.tone, index: idx))
                .frame(width: 8, height: 8)
              Text(verbatim: pt.label)
                .threadFont(12, isSelected ? .semibold : .regular, relativeTo: .caption)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              Text(verbatim: "\(GenUiValue.formatNumber(pt.value))\(node.unit ?? "") (\(pct)%)")
                .threadFont(11.5, relativeTo: .caption)
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(isSelected ? Palette.controlTint : Color.clear, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

// MARK: - Input Nodes

private struct GenUiSliderView: View {
  let node: GenUiSliderNode
  let ctx: GenUiRenderContext

  var body: some View {
    let raw = ctx.state[node.bind]?.numberValue ?? node.min
    let clamped = min(node.max, max(node.min, raw))
    let step = (node.step ?? 1) > 0 ? (node.step ?? 1) : 1
    let binding = Binding<Double>(
      get: { clamped },
      set: { next in
        guard !ctx.readOnly, !ctx.busy else { return }
        ctx.onChange(node.bind, .number(next))
      }
    )

    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(verbatim: node.label)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        let suffix = node.unit.map { $0.hasPrefix(" ") ? $0 : " \($0)" } ?? ""
        Text(verbatim: "\(GenUiValue.formatNumber(clamped))\(suffix)")
          .threadFont(13, .semibold, relativeTo: .footnote)
          .monospacedDigit()
          .foregroundStyle(Palette.ink)
      }
      Slider(value: binding, in: node.min...node.max, step: step)
        .tint(Palette.control)
        .disabled(ctx.readOnly || ctx.busy)
      if let marks = node.marks, !marks.isEmpty {
        HStack {
          ForEach(Array(marks.enumerated()), id: \.offset) { idx, mark in
            if idx > 0 { Spacer(minLength: 0) }
            Text(verbatim: mark.label)
              .threadFont(11, relativeTo: .caption2)
              .foregroundStyle(Palette.ink3)
          }
        }
      }
    }
  }
}

private struct GenUiNumberInputView: View {
  let node: GenUiNumberInputNode
  let ctx: GenUiRenderContext

  private var current: Double {
    ctx.state[node.bind]?.numberValue ?? node.min ?? 0
  }

  private var step: Double { (node.step ?? 1) > 0 ? (node.step ?? 1) : 1 }

  private func clamp(_ value: Double) -> Double {
    var out = value
    if let lo = node.min { out = max(lo, out) }
    if let hi = node.max { out = min(hi, out) }
    return out
  }

  var body: some View {
    let textBinding = Binding<String>(
      get: { GenUiValue.formatNumber(current) },
      set: { raw in
        guard !ctx.readOnly, !ctx.busy else { return }
        if let parsed = Double(raw.trimmingCharacters(in: .whitespaces)), parsed.isFinite {
          ctx.onChange(node.bind, .number(clamp(parsed)))
        }
      }
    )

    VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: node.label)
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.ink)
      HStack(spacing: 6) {
        stepButton(icon: .minus, disabled: ctx.readOnly || ctx.busy || (node.min.map { current <= $0 } ?? false)) {
          ctx.onChange(node.bind, .number(clamp(current - step)))
        }
        TextField(node.placeholder ?? "", text: textBinding)
          .keyboardType(.decimalPad)
          .multilineTextAlignment(.center)
          .threadFont(14, .medium, relativeTo: .subheadline)
          .monospacedDigit()
          .foregroundStyle(Palette.ink)
          .disabled(ctx.readOnly || ctx.busy)
          .padding(.horizontal, 10)
          .frame(height: 34)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
        stepButton(icon: .plus, disabled: ctx.readOnly || ctx.busy || (node.max.map { current >= $0 } ?? false)) {
          ctx.onChange(node.bind, .number(clamp(current + step)))
        }
        if let unit = node.unit, !unit.isEmpty {
          Text(verbatim: unit)
            .threadFont(12.5, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
        }
      }
    }
  }

  private func stepButton(icon: ImageResource, disabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon)
        .font(Typography.icon(15))
        .foregroundStyle(disabled ? Palette.disabled : Palette.ink)
        .frame(width: 34, height: 34)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(disabled)
  }
}

private struct GenUiTextInputView: View {
  let node: GenUiTextInputNode
  let ctx: GenUiRenderContext

  var body: some View {
    let binding = Binding<String>(
      get: { ctx.state[node.bind]?.stringValue ?? "" },
      set: { next in
        guard !ctx.readOnly, !ctx.busy else { return }
        let limited: String
        if let maxLen = node.maxLength, next.count > maxLen {
          limited = String(next.prefix(maxLen))
        } else {
          limited = next
        }
        ctx.onChange(node.bind, .string(limited))
      }
    )

    VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: node.label)
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.ink)
      Group {
        if node.multiline == true {
          TextField(node.placeholder ?? "", text: binding, axis: .vertical)
            .lineLimit(3...6)
        } else {
          TextField(node.placeholder ?? "", text: binding)
        }
      }
      .threadFont(14, relativeTo: .subheadline)
      .foregroundStyle(Palette.ink)
      .disabled(ctx.readOnly || ctx.busy)
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    }
  }
}

private struct GenUiSwitchView: View {
  let node: GenUiSwitchNode
  let ctx: GenUiRenderContext

  var body: some View {
    let binding = Binding<Bool>(
      get: { ctx.state[node.bind]?.isTruthy ?? false },
      set: { next in
        guard !ctx.readOnly, !ctx.busy else { return }
        ctx.onChange(node.bind, .bool(next))
      }
    )

    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: node.label)
          .threadFont(13.5, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
        if let desc = node.description, !desc.isEmpty {
          Text(verbatim: desc)
            .threadFont(12, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 8)
      SoftSwitch(on: binding)
        .disabled(ctx.readOnly || ctx.busy)
        .accessibilityLabel(Text(verbatim: node.label))
    }
  }
}

private struct GenUiSegmentedView: View {
  let node: GenUiSegmentedNode
  let ctx: GenUiRenderContext

  var body: some View {
    let fallback = node.options.first?.value ?? ""
    let current = ctx.state[node.bind]?.displayString ?? fallback
    let binding = Binding<String>(
      get: { current.isEmpty ? fallback : current },
      set: { next in
        guard !ctx.readOnly, !ctx.busy else { return }
        ctx.onChange(node.bind, .string(next))
      }
    )

    VStack(alignment: .leading, spacing: 6) {
      if let label = node.label, !label.isEmpty {
        Text(verbatim: label)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
      }
      if node.options.count <= 4 {
        Segmented(selection: binding, options: node.options.map(\.value), small: true) { value in
          let title = node.options.first(where: { $0.value == value })?.label ?? value
          return Text(verbatim: title)
        }
        .disabled(ctx.readOnly || ctx.busy)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(node.options, id: \.value) { opt in
              let selected = binding.wrappedValue == opt.value
              Button {
                binding.wrappedValue = opt.value
              } label: {
                Text(verbatim: opt.label)
                  .threadFont(12.5, .medium, relativeTo: .caption)
                  .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                  .padding(.horizontal, 10)
                  .frame(height: 28)
                  .background(selected ? Palette.raised : Color.clear, in: RoundedRectangle(cornerRadius: 7))
              }
              .buttonStyle(.plain)
              .disabled(ctx.readOnly || ctx.busy)
            }
          }
          .padding(3)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      }
    }
  }
}

private struct GenUiSelectView: View {
  let node: GenUiSelectNode
  let ctx: GenUiRenderContext

  var body: some View {
    let fallback = node.options.first?.value ?? ""
    let currentVal = ctx.state[node.bind]?.displayString ?? fallback
    let currentLabel = node.options.first(where: { $0.value == currentVal })?.label ?? currentVal

    VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: node.label)
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.ink)
      Menu {
        ForEach(node.options, id: \.value) { opt in
          Button {
            guard !ctx.readOnly, !ctx.busy else { return }
            ctx.onChange(node.bind, .string(opt.value))
          } label: {
            if opt.value == currentVal {
              Label(opt.label, systemImage: "checkmark")
            } else {
              Text(verbatim: opt.label)
            }
          }
        }
      } label: {
        HStack {
          Text(verbatim: currentLabel)
            .threadFont(14, relativeTo: .subheadline)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 8)
          Image(icon: .chevronDown)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      }
      .disabled(ctx.readOnly || ctx.busy)
    }
  }
}

private struct GenUiRadioGroupView: View {
  let node: GenUiRadioGroupNode
  let ctx: GenUiRenderContext

  private var columnCount: Int {
    let requested = node.columns ?? (node.options.count <= 3 ? node.options.count : 2)
    return max(1, min(3, requested))
  }

  var body: some View {
    let current = ctx.state[node.bind]?.displayString ?? ""
    let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: columnCount)

    VStack(alignment: .leading, spacing: 6) {
      if let label = node.label, !label.isEmpty {
        Text(verbatim: label)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
      }
      LazyVGrid(columns: gridColumns, spacing: 8) {
        ForEach(node.options, id: \.value) { opt in
          let selected = current == opt.value
          let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
          Button {
            guard !ctx.readOnly, !ctx.busy else { return }
            ctx.onChange(node.bind, .string(opt.value))
          } label: {
            HStack(alignment: .top, spacing: 8) {
              ChoiceMark(multi: false, on: selected).padding(.top, 1)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: opt.label)
                  .threadFont(13.5, .medium, relativeTo: .footnote)
                  .foregroundStyle(Palette.ink)
                  .multilineTextAlignment(.leading)
                if let desc = opt.description, !desc.isEmpty {
                  Text(verbatim: desc)
                    .threadFont(12, relativeTo: .caption)
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.leading)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(selected ? Palette.controlTint : Palette.card, in: shape)
            .overlay(
              shape.strokeBorder(selected ? Palette.control : Palette.line, lineWidth: selected ? 1.2 : 0.5)
            )
          }
          .buttonStyle(.plain)
          .disabled(ctx.readOnly || ctx.busy)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }
}

private struct GenUiCheckboxGroupView: View {
  let node: GenUiCheckboxGroupNode
  let ctx: GenUiRenderContext

  var body: some View {
    let selected = Set(ctx.state[node.bind]?.stringArrayValue ?? [])
    VStack(alignment: .leading, spacing: 6) {
      if let label = node.label, !label.isEmpty {
        Text(verbatim: label)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
      }
      VStack(alignment: .leading, spacing: 6) {
        ForEach(node.options, id: \.value) { opt in
          let on = selected.contains(opt.value)
          Button {
            guard !ctx.readOnly, !ctx.busy else { return }
            var next = selected
            if on { next.remove(opt.value) } else { next.insert(opt.value) }
            let ordered = node.options.map(\.value).filter { next.contains($0) }
            ctx.onChange(node.bind, .stringArray(ordered))
          } label: {
            HStack(alignment: .top, spacing: 9) {
              ChoiceMark(multi: true, on: on).padding(.top, 1)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: opt.label)
                  .threadFont(13.5, relativeTo: .footnote)
                  .foregroundStyle(Palette.ink)
                if let desc = opt.description, !desc.isEmpty {
                  Text(verbatim: desc)
                    .threadFont(12, relativeTo: .caption)
                    .foregroundStyle(Palette.ink3)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(ctx.readOnly || ctx.busy)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
    }
  }
}

private struct GenUiDatePickerView: View {
  let node: GenUiDatePickerNode
  let ctx: GenUiRenderContext

  private static let formatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()

  private func parseDate(_ value: String?) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    return Self.formatter.date(from: value)
  }

  var body: some View {
    let currentDate = parseDate(ctx.state[node.bind]?.stringValue) ?? Date()
    let binding = Binding<Date>(
      get: { currentDate },
      set: { next in
        guard !ctx.readOnly, !ctx.busy else { return }
        ctx.onChange(node.bind, .string(Self.formatter.string(from: next)))
      }
    )
    let minDate = parseDate(node.min)
    let maxDate = parseDate(node.max)

    HStack(spacing: 12) {
      Text(verbatim: node.label)
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      Group {
        if let minDate, let maxDate, minDate <= maxDate {
          DatePicker("", selection: binding, in: minDate...maxDate, displayedComponents: .date)
        } else if let minDate {
          DatePicker("", selection: binding, in: minDate..., displayedComponents: .date)
        } else if let maxDate {
          DatePicker("", selection: binding, in: ...maxDate, displayedComponents: .date)
        } else {
          DatePicker("", selection: binding, displayedComponents: .date)
        }
      }
      .labelsHidden()
      .disabled(ctx.readOnly || ctx.busy)
    }
  }
}

// MARK: - Button Node

struct GenUiButtonView: View {
  let button: GenUiButtonNode
  let ctx: GenUiRenderContext

  private var behavior: GenUiButtonNode.Behavior { button.behavior ?? .submit }

  private var variant: GenUiButtonNode.Variant {
    button.variant ?? (behavior == .submit ? .primary : .subtle)
  }

  private var styleKind: KettuButtonStyle.Kind {
    switch variant {
    case .primary: .primary
    case .subtle: .secondary
    case .ghost: .ghost
    case .danger: .danger
    }
  }

  var body: some View {
    if GenUiEvaluator.evaluateCondition(button.visibleWhen, state: ctx.state) {
      let condDisabled =
        button.disabledWhen.map { GenUiEvaluator.evaluateCondition($0, state: ctx.state) } ?? false
      let disabled = ctx.busy || condDisabled || (ctx.readOnly && behavior != .copy)
      let labelText = GenUiEvaluator.interpolate(button.label, state: ctx.state)

      Button {
        ctx.onButton(button)
      } label: {
        HStack(spacing: 5) {
          if behavior == .copy {
            Image(icon: .copy).font(Typography.icon(13))
          } else if behavior == .submit && variant == .primary {
            Image(icon: .check).font(Typography.icon(13, .semibold))
          }
          Text(verbatim: labelText)
        }
      }
      .buttonStyle(KettuButtonStyle(kind: styleKind, size: .small))
      .disabled(disabled)
    }
  }
}
