import KettuKit
import SwiftUI

/// Bottom sheet for customizing a project's sidebar icon with built-in linear icons, theme-adapted
/// preset colors, curated or custom single emojis, and one-tap reset back to the default folder.
struct ProjectIconPickerSheet: View {
  private enum PickerTab: CaseIterable, Hashable {
    case icons, emoji

    var title: LocalizedStringKey {
      switch self {
      case .icons: "Icons"
      case .emoji: "Emoji"
      }
    }
  }

  let host: HostModel
  let project: Project
  /// Optional draft callback: when provided, tapping Save returns the picked icon to the caller
  /// (e.g. `EditProjectSheet`) without firing an immediate RPC.
  var onPick: ((ProjectIcon?) -> Void)? = nil
  @Environment(\.dismiss) private var dismiss

  @State private var draft: ProjectIcon?
  @State private var initialIcon: ProjectIcon?
  @State private var tab: PickerTab
  @State private var selectedColor: ProjectIconColor?
  @State private var query = ""
  @State private var customEmoji = ""
  @State private var emojiError: String?
  @State private var saving = false
  @State private var saveError: String?
  @State private var selectionTick = 0

  init(host: HostModel, project: Project, initialIcon: ProjectIcon? = nil, onPick: ((ProjectIcon?) -> Void)? = nil) {
    self.host = host
    self.project = project
    self.onPick = onPick
    let starting = onPick != nil ? initialIcon : project.icon
    _initialIcon = State(initialValue: starting)
    _draft = State(initialValue: starting)
    if case .emoji = starting {
      _tab = State(initialValue: .emoji)
    } else {
      _tab = State(initialValue: .icons)
    }
    if case .icon(_, let color) = starting {
      _selectedColor = State(initialValue: color)
    } else {
      _selectedColor = State(initialValue: nil)
    }
  }

  private var liveProject: Project { host.project(project.path) ?? project }
  private var online: Bool { host.state.isConnected }
  private var activeColor: ProjectIconColor? {
    if case .icon(_, let color) = draft { return color }
    return selectedColor
  }
  private var filteredIcons: [ProjectIconCatalogEntry] {
    ProjectIconCatalog.filterIcons(query: query) { $0.localizedName }
  }
  private var hasChanges: Bool { draft != initialIcon }

  private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

  var body: some View {
    VStack(spacing: 0) {
      header
      Segmented(selection: $tab, options: PickerTab.allCases, large: true) { tab in
        Text(tab.title)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
      .onChange(of: tab) { emojiError = nil }

      Group {
        switch tab {
        case .icons: iconsPane
        case .emoji: emojiPane
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

      if !online {
        Banner(tone: .warn, icon: .wifiOff) {
          Text("This computer is offline.")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
      }

      if let saveError {
        Banner(tone: .bad, icon: .alertCircle) {
          Text(verbatim: saveError)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
      }

      SheetFooter(line: true) {
        Button(action: reset) {
          Label("Reset", image: .undo)
        }
        .buttonStyle(.secondary(.large, fill: true))
        .disabled(saving || draft == nil)

        Button(action: save) {
          if saving {
            HStack(spacing: 8) {
              DotMatrix(phase: .fetch, size: 14, tint: Palette.primaryInk)
              Text("Saving…")
            }
          } else {
            Text(onPick != nil ? "Done" : "Save")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(onPick == nil && (!online || saving || !hasChanges))
      }
    }
    .kettuSheet()
    .presentationDetents([.large])
    .interactiveDismissDisabled(saving)
    .sensoryFeedback(.selection, trigger: selectionTick)
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 12) {
      MarkTile(size: .regular) {
        ProjectIconMark(
          icon: draft,
          size: 22,
          fallback: .folder(repo: liveProject.isRepository),
          defaultIconTint: Palette.iconInk,
          dynamicType: false
        )
      }
      VStack(alignment: .leading, spacing: 1) {
        Text("Customize icon")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: liveProject.name)
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      SheetCloseButton()
        .disabled(saving)
    }
    .padding(.leading, 16)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 12)
  }

  // MARK: Icons tab

  private var iconsPane: some View {
    VStack(alignment: .leading, spacing: 12) {
      SearchField(prompt: Text("Search icons…"), text: $query)
        .disabled(saving)
        .padding(.horizontal, 16)

      VStack(alignment: .leading, spacing: 6) {
        Text("Icon color")
          .font(Typography.tag)
          .foregroundStyle(Palette.ink3)
        HStack(spacing: 0) {
          ForEach(Array(ProjectIconCatalog.colorSwatches.enumerated()), id: \.offset) { _, swatch in
            colorSwatchButton(swatch)
              .frame(maxWidth: .infinity)
          }
        }
      }
      .padding(.horizontal, 16)

      ScrollView {
        if filteredIcons.isEmpty {
          Text("No matching icons.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity, minHeight: 140)
        } else {
          let tint = activeColor?.paletteColor ?? Palette.iconInk
          LazyVGrid(columns: Self.gridColumns, spacing: 6) {
            ForEach(filteredIcons) { entry in
              iconCell(entry, tint: tint)
            }
          }
          .padding(8)
        }
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Palette.desk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
      )
      .padding(.horizontal, 16)
      .padding(.bottom, 4)
    }
  }

  private func colorSwatchButton(_ swatch: ProjectIconColor?) -> some View {
    let selected = activeColor == swatch
    let label = swatch?.localizedName ?? String(localized: "Default")
    return Button {
      selectedColor = swatch
      saveError = nil
      draft = ProjectIconCatalog.pickColor(swatch, current: draft)
      selectionTick += 1
    } label: {
      ZStack {
        if selected {
          Circle().strokeBorder(Palette.ink, lineWidth: 2).frame(width: 30, height: 30)
        }
        if let swatch {
          Circle().fill(swatch.paletteColor).frame(width: 22, height: 22)
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 2).frame(width: 22, height: 22)
        }
      }
      .frame(width: 32, height: 36)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(saving)
    .accessibilityLabel(Text(verbatim: label))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func iconCell(_ entry: ProjectIconCatalogEntry, tint: Color) -> some View {
    let selected: Bool =
      if case .icon(let chosen, _) = draft { chosen == entry.name } else { false }
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return Button {
      saveError = nil
      draft = ProjectIconCatalog.pickBuiltInIcon(entry.name, activeColor: activeColor)
      selectionTick += 1
    } label: {
      Image(icon: entry.name.imageResource)
        .font(.system(size: 20))
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(selected ? Palette.controlTint : .clear, in: shape)
        .overlay {
          if selected {
            shape.strokeBorder(Palette.control.opacity(0.45), lineWidth: 1)
          }
        }
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(saving)
    .accessibilityLabel(Text(verbatim: entry.name.localizedName))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  // MARK: Emoji tab

  private var emojiPane: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          TextField(
            text: $customEmoji,
            prompt: Text("Type or paste an emoji…").foregroundStyle(Palette.faint)
          ) {
            Text("Type or paste an emoji…")
          }
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .disabled(saving)
          .onSubmit(applyCustomEmoji)
          .onChange(of: customEmoji) { emojiError = nil }
          .padding(.horizontal, 12)
          .frame(minHeight: 38)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .strokeBorder(emojiError == nil ? Palette.line : Palette.dangerStrong, lineWidth: 0.5)
          )

          Button("Use", action: applyCustomEmoji)
            .buttonStyle(.secondary(.regular))
            .disabled(saving || customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let emojiError {
          Text(verbatim: emojiError)
            .font(Typography.tag)
            .foregroundStyle(Palette.dangerStrong)
        }
      }
      .padding(.horizontal, 16)

      ScrollView {
        LazyVGrid(columns: Self.gridColumns, spacing: 6) {
          ForEach(ProjectIconCatalog.curatedEmojis, id: \.self) { emoji in
            emojiCell(emoji)
          }
        }
        .padding(8)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Palette.desk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
      )
      .padding(.horizontal, 16)
      .padding(.bottom, 4)
    }
  }

  private func emojiCell(_ emoji: String) -> some View {
    let selected: Bool =
      if case .emoji(let chosen) = draft { chosen == emoji } else { false }
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return Button {
      emojiError = nil
      saveError = nil
      draft = .emoji(emoji)
      selectionTick += 1
    } label: {
      ProjectIconMark(icon: .emoji(emoji), size: 24, dynamicType: false)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(selected ? Palette.controlTint : .clear, in: shape)
        .overlay {
          if selected {
            shape.strokeBorder(Palette.control.opacity(0.45), lineWidth: 1)
          }
        }
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(saving)
    .accessibilityLabel(Text(verbatim: emoji))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  // MARK: Actions

  private func applyCustomEmoji() {
    guard let parsed = ProjectIconCatalog.applyCustomEmoji(customEmoji) else {
      emojiError = String(localized: "Enter a single emoji.")
      return
    }
    emojiError = nil
    saveError = nil
    customEmoji = ""
    draft = parsed
    selectionTick += 1
  }

  private func reset() {
    selectedColor = nil
    emojiError = nil
    saveError = nil
    customEmoji = ""
    draft = nil
    selectionTick += 1
  }

  private func save() {
    if let onPick {
      onPick(draft)
      dismiss()
      return
    }
    guard online, !saving, hasChanges else { return }
    saving = true
    saveError = nil
    let target = draft
    Task {
      defer { saving = false }
      do {
        _ = try await host.updateProjectIcon(project.path, icon: target)
        dismiss()
      } catch {
        let message = error.localizedDescription
        saveError = message.isEmpty ? String(localized: "Could not update project icon") : message
      }
    }
  }
}
