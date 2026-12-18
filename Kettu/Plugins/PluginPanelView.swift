import KettuKit
import SwiftUI

/// Native Kettu renderer for a plugin's declarative view (`plugins.viewData` & `plugins.viewAction`),
/// supporting `list`, `detail`, `form`, `actions`, and `Needs setup` states (`g6-live/plugin*.html`).
struct PluginPanelView: View {
  let host: HostModel
  let pluginId: String
  let viewId: String
  var params: [String: String] = [:]
  var parentTitle: String? = nil

  @State private var plugins: HostPlugins
  @State private var loading = true
  @State private var content: PluginViewContent?
  @State private var error: PluginViewError?
  @State private var updatedAt: Date?
  @State private var runningActionId: String?
  @State private var pendingConfirm: (action: PluginViewAction, rowId: String?)?
  @State private var pushedTarget: PushedView?
  @State private var openingPluginSettings = false
  @State private var formValues: [String: PluginFormValue] = [:]
  @State private var toast: MarketToast?

  private struct PushedView: Hashable, Identifiable {
    let viewId: String
    let params: [String: String]
    let title: String?
    var id: String {
      "\(viewId)#\(params.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&"))"
    }
  }

  init(
    host: HostModel, pluginId: String, viewId: String, params: [String: String] = [:], parentTitle: String? = nil
  ) {
    self.host = host
    self.pluginId = pluginId
    self.viewId = viewId
    self.params = params
    self.parentTitle = parentTitle
    _plugins = State(initialValue: HostPlugins.of(host))
  }

  private var plugin: InstalledKettuPlugin? { plugins.plugin(pluginId) }
  private var viewDecl: PluginViewDecl? { plugin?.contents.views.first { $0.id == viewId } }

  private var pluginTitle: String {
    plugin?.contents.shownTitle(locale: WorkflowLocale.code) ?? pluginId
  }

  private var viewTitle: String {
    if case .detail(let detail) = content, let title = detail.title, !title.isEmpty {
      return parentTitle != nil ? (params["id"] ?? title) : title
    }
    return viewDecl?.shownTitle(locale: WorkflowLocale.code) ?? viewId
  }

  private var subtitle: String {
    parentTitle ?? pluginTitle
  }

  private var needsSetup: Bool {
    plugin?.state == .needsSetup
  }

  var body: some View {
    Group {
      if needsSetup, let plugin {
        needsSetupView(plugin)
      } else if loading && content == nil {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let error, content == nil {
        errorView(error)
      } else if let content {
        renderedContent(content)
      } else {
        PanelEmpty(
          icon: .puzzle,
          title: Text("Nothing to show"),
          detail: Text("This plugin view returned no content.")
        ) {
          Button("Reload") { Task { await load() } }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .bottom) {
      if let toast {
        MarketToastView(toast: toast) { self.toast = nil }
          .padding(.bottom, 84)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(2.5))
            self.toast = nil
          }
      }
    }
    .animation(.easeOut(duration: 0.2), value: toast)
    .panelPage(Text(verbatim: viewTitle), subtitle: subtitle, gradient: false)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            Task { await load() }
          } label: {
            Label("Refresh", image: .refresh)
          }
          if plugin != nil {
            Button {
              openingPluginSettings = true
            } label: {
              Label("Plugin settings", image: .settings)
            }
          }
        } label: {
          Label("More", image: .more)
        }
      }
    }
    .navigationDestination(item: $pushedTarget) { next in
      PluginPanelView(
        host: host,
        pluginId: pluginId,
        viewId: next.viewId,
        params: next.params,
        parentTitle: viewTitle
      )
    }
    .navigationDestination(isPresented: $openingPluginSettings) {
      if let plugin {
        PluginDestination(model: MarketplaceModel(host: host), plugin: plugin)
      }
    }
    .alert(
      pendingConfirm?.action.label ?? "",
      isPresented: Binding(get: { pendingConfirm != nil }, set: { if !$0 { pendingConfirm = nil } })
    ) {
      Button(
        pendingConfirm?.action.label ?? String(localized: "Confirm"),
        role: pendingConfirm?.action.destructive == true ? .destructive : nil
      ) {
        if let pending = pendingConfirm {
          pendingConfirm = nil
          Task { await executeAction(pending.action, rowId: pending.rowId) }
        }
      }
      Button("Cancel", role: .cancel) { pendingConfirm = nil }
    } message: {
      if let confirm = pendingConfirm?.action.confirm {
        Text(verbatim: confirm)
      }
    }
    .task {
      async let follow: Void = plugins.follow()
      await load()
      _ = await follow
    }
  }

  // MARK: Rendered content by kind

  @ViewBuilder private func renderedContent(_ content: PluginViewContent) -> some View {
    switch content {
    case .list(let list):
      listView(list)
    case .detail(let detail):
      detailView(detail)
    case .form(let form):
      formView(form)
    case .actions(let actions):
      actionsView(actions)
    case .unsupported(let kind):
      PanelEmpty(
        icon: .puzzle,
        title: Text("Update Tutti to view this panel"),
        detail: Text("This plugin view uses “\(kind)”, which this version of Kettu doesn’t draw yet.")
      )
    }
  }

  // MARK: List view (`plugin.html`)

  private func listView(_ list: PluginListContent) -> some View {
    VStack(spacing: 0) {
      scopeBar(list.scope ?? [])
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if list.rows.isEmpty {
            let emptyTitle = list.empty?.title ?? String(localized: "Nothing here yet")
            let emptyDetail = list.empty?.description ?? String(localized: "Pull down to check again.")
            PanelEmpty(icon: .list, title: Text(verbatim: emptyTitle), detail: Text(verbatim: emptyDetail))
          } else {
            LazyVStack(spacing: 0) {
              ForEach(Array(list.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                  Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 48)
                }
                pluginRowView(row)
              }
            }
            if list.truncated == true {
              Text("Showing the first \(list.rows.count) items.")
                .font(Typography.scaled(12.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
          }

          if let actions = list.actions, !actions.isEmpty {
            actionButtonsRow(actions)
              .padding(.horizontal, 16)
              .padding(.top, 16)
          }

          pluginFooter
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
      }
      .refreshable { await load() }
    }
  }

  private func scopeBar(_ scope: [String]) -> some View {
    HStack(spacing: 7) {
      if let plugin {
        PluginPanelMark(plugin: plugin, size: 18, cornerRadius: 5)
      }
      if !scope.isEmpty {
        Text(verbatim: scope.joined(separator: " \u{00B7} "))
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
      } else {
        Text(verbatim: pluginTitle)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      Button {
        Task { await load() }
      } label: {
        HStack(spacing: 5) {
          if loading {
            ProgressView().controlSize(.mini)
          } else {
            if let updatedAt {
              Text("Updated \(updatedAt.formatted(date: .omitted, time: .shortened))")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
            Image(icon: .refresh)
              .font(Typography.icon(14))
              .foregroundStyle(Palette.ink3)
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Refresh")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(Palette.app)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
  }

  private func pluginRowView(_ row: PluginViewRow) -> some View {
    let primaryAction = row.actions?.first
    return Button {
      if let primaryAction { trigger(primaryAction, rowId: row.id) }
    } label: {
      HStack(alignment: .top, spacing: 12) {
        if let icon = PluginViewIconMapper.icon(for: row.icon) {
          Image(icon: icon)
            .font(Typography.icon(17))
            .foregroundStyle(Palette.iconInk)
            .frame(width: 22, height: 22)
            .padding(.top, 1)
        } else {
          Circle()
            .strokeBorder(Palette.faint, lineWidth: 1.5)
            .frame(width: 15, height: 15)
            .padding(.top, 4)
            .padding(.horizontal, 3)
        }
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: row.title)
            .font(Typography.scaled(15.5, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
          if let subtitle = row.subtitle, !subtitle.isEmpty {
            Text(verbatim: subtitle)
              .font(
                row.mono == true
                  ? Typography.mono(12.5, relativeTo: .footnote) : Typography.scaled(13.5, relativeTo: .footnote)
              )
              .foregroundStyle(Palette.ink3)
              .lineLimit(2)
          }
          if let badges = row.badges, !badges.isEmpty {
            HStack(spacing: 6) {
              ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
                Pill(Text(verbatim: badge.text), tone: PluginViewIconMapper.tone(for: badge.parsedTone))
              }
            }
            .padding(.top, 2)
          }
        }
        Spacer(minLength: 8)
        if let end = row.end, !end.isEmpty {
          Text(verbatim: end)
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .padding(.top, 2)
        }
        if primaryAction?.open != nil {
          Image(icon: .chevronRight)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.faint)
            .padding(.top, 4)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
    .disabled(primaryAction == nil || primaryAction?.disabled == true)
    .contextMenu {
      if let actions = row.actions, !actions.isEmpty {
        ForEach(actions) { action in
          Button(role: action.destructive == true ? .destructive : nil) {
            trigger(action, rowId: row.id)
          } label: {
            if let icon = PluginViewIconMapper.icon(for: action.icon) {
              Label(action.label, image: icon)
            } else {
              Text(verbatim: action.label)
            }
          }
          .disabled(action.disabled == true)
        }
      }
    }
  }

  // MARK: Detail view (`plugin-item.html`)

  private func detailView(_ detail: PluginDetailContent) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let scope = detail.scope, !scope.isEmpty {
          HStack(spacing: 7) {
            if let plugin { PluginPanelMark(plugin: plugin, size: 18, cornerRadius: 5) }
            Text(verbatim: scope.joined(separator: " \u{00B7} "))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          }
        }

        if let title = detail.title, !title.isEmpty {
          Text(verbatim: title)
            .font(Typography.scaled(22, .semibold, relativeTo: .title2))
            .tracking(-0.4)
            .foregroundStyle(Palette.ink)
        }

        if let subtitle = detail.subtitle, !subtitle.isEmpty {
          Text(verbatim: subtitle)
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
        }

        if let badges = detail.badges, !badges.isEmpty {
          MarketFlow(spacing: 6) {
            ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
              Pill(Text(verbatim: badge.text), tone: PluginViewIconMapper.tone(for: badge.parsedTone))
            }
          }
        }

        if let fields = detail.fields, !fields.isEmpty {
          VStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.offset) { idx, field in
              if idx > 0 {
                Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
              }
              HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: field.label)
                  .font(Typography.scaled(14, relativeTo: .subheadline))
                  .foregroundStyle(Palette.ink3)
                  .frame(width: 96, alignment: .leading)
                Text(verbatim: field.value)
                  .font(
                    field.mono == true
                      ? Typography.mono(13.5, relativeTo: .subheadline)
                      : Typography.scaled(14.5, relativeTo: .subheadline)
                  )
                  .foregroundStyle(Palette.ink)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .textSelection(.enabled)
              }
              .padding(.vertical, 10)
            }
          }
          .padding(.top, 2)
        }

        if let body = detail.body, !body.isEmpty {
          MarkdownText(markdown: body, projectPath: nil)
            .padding(.top, 4)
        }
      }
      .padding(.horizontal, 18)
      .padding(.top, 12)
      .padding(.bottom, (detail.actions?.isEmpty == false) ? 96 : 28)
    }
    .refreshable { await load() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let actions = detail.actions, !actions.isEmpty {
        detailGlassActionBar(actions)
      }
    }
  }

  private func detailGlassActionBar(_ actions: [PluginViewAction]) -> some View {
    HStack(spacing: 8) {
      ForEach(actions.prefix(3)) { action in
        Button {
          trigger(action, rowId: nil)
        } label: {
          HStack(spacing: 6) {
            if runningActionId == action.id {
              ProgressView().controlSize(.small)
            } else if let icon = PluginViewIconMapper.icon(for: action.icon) {
              Image(icon: icon).font(Typography.icon(16))
            }
            Text(verbatim: action.label).lineLimit(1)
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(
          KettuButtonStyle(
            kind: action.destructive == true ? .danger : action.primary == true ? .primary : .secondary,
            size: .large,
            fill: true,
            pill: true
          )
        )
        .disabled(action.disabled == true || runningActionId != nil)
      }
    }
    .padding(8)
    .kettuGlass(in: Capsule(), fallback: .surface)
    .overlay(Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
    .padding(.horizontal, 14)
    .padding(.bottom, 8)
  }

  // MARK: Form view

  private func formView(_ form: PluginFormContent) -> some View {
    Form {
      Section {
        ForEach(form.fields) { field in
          formFieldRow(field)
        }
      }
      Section {
        Button {
          trigger(form.submit, rowId: nil)
        } label: {
          HStack {
            Spacer()
            if runningActionId == form.submit.id {
              ProgressView().controlSize(.small)
            } else {
              Text(verbatim: form.submit.label).fontWeight(.semibold)
            }
            Spacer()
          }
        }
        .disabled(form.submit.disabled == true || runningActionId != nil)
      }
    }
    .deskForm()
  }

  @ViewBuilder private func formFieldRow(_ field: PluginFormField) -> some View {
    switch field {
    case .toggle(let key, let label, let description, let defaultValue):
      Toggle(
        isOn: Binding(
          get: {
            if case .bool(let v)? = formValues[key] { return v }
            return defaultValue
          },
          set: { formValues[key] = .bool($0) }
        )
      ) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: label)
          if let description, !description.isEmpty {
            Text(verbatim: description).font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
      .toggleStyle(SoftToggleStyle())
    case .choice(let key, let label, _, let options, let defaultValue):
      Picker(
        label,
        selection: Binding(
          get: {
            if case .string(let v)? = formValues[key] { return v }
            return defaultValue
          },
          set: { formValues[key] = .string($0) }
        )
      ) {
        ForEach(options, id: \.value) { option in
          Text(verbatim: option.label).tag(option.value)
        }
      }
    case .text(let key, let label, let description, let defaultValue, let placeholder, _, _):
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: label).font(.subheadline).foregroundStyle(Palette.ink2)
        TextField(
          placeholder ?? label,
          text: Binding(
            get: {
              if case .string(let v)? = formValues[key] { return v }
              return defaultValue
            },
            set: { formValues[key] = .string($0) }
          )
        )
        if let description, !description.isEmpty {
          Text(verbatim: description).font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  // MARK: Actions view

  private func actionsView(_ actions: PluginActionsContent) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let text = actions.text, !text.isEmpty {
          Text(verbatim: text)
            .font(Typography.body)
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
        VStack(spacing: 8) {
          ForEach(actions.actions) { action in
            Button {
              trigger(action, rowId: nil)
            } label: {
              HStack(spacing: 12) {
                if let icon = PluginViewIconMapper.icon(for: action.icon) {
                  Image(icon: icon).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
                }
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: action.label)
                    .font(Typography.body.weight(.medium))
                    .foregroundStyle(action.destructive == true ? Palette.danger : Palette.ink)
                  if let description = action.description, !description.isEmpty {
                    Text(verbatim: description)
                      .font(Typography.scaled(13, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink3)
                  }
                }
                Spacer(minLength: 0)
                if runningActionId == action.id {
                  ProgressView().controlSize(.small)
                } else {
                  Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
                }
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(action.disabled == true || runningActionId != nil)
          }
        }
        .padding(.horizontal, 16)
        pluginFooter.padding(.top, 12)
      }
    }
    .background(Palette.desk)
  }

  private func actionButtonsRow(_ actions: [PluginViewAction]) -> some View {
    HStack(spacing: 8) {
      ForEach(actions.prefix(2)) { action in
        Button {
          trigger(action, rowId: nil)
        } label: {
          Text(verbatim: action.label).frame(maxWidth: .infinity)
        }
        .buttonStyle(
          KettuButtonStyle(
            kind: action.primary == true ? .primary : .secondary,
            size: .regular,
            fill: true,
            pill: true
          )
        )
        .disabled(action.disabled == true || runningActionId != nil)
      }
    }
  }

  private var pluginFooter: some View {
    HStack(spacing: 6) {
      Spacer()
      Text("From the \(pluginTitle) plugin")
        .foregroundStyle(Palette.ink3)
      if plugin != nil {
        Text(verbatim: "·").foregroundStyle(Palette.faint)
        Button("Plugin settings") { openingPluginSettings = true }
          .foregroundStyle(Palette.primaryInk)
      }
      Spacer()
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
  }

  // MARK: Needs setup & Error states (`plugin-setup.html`)

  private func needsSetupView(_ plugin: InstalledKettuPlugin) -> some View {
    VStack(spacing: 12) {
      Spacer()
      PluginPanelMark(plugin: plugin, size: 64, cornerRadius: 18)
      Text("Set up \(pluginTitle) to see \(viewTitle) here")
        .font(Typography.scaled(18, .semibold, relativeTo: .headline))
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)
        .padding(.top, 4)
      let missing = plugin.missingRequiredSettings.map { $0.shownTitle(locale: WorkflowLocale.code) }
      if !missing.isEmpty {
        Text("\(pluginTitle) needs \(missing.joined(separator: ", ")), set once on the plugin’s page.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
      } else {
        Text("Finish setting up \(pluginTitle) on its plugin page.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
      }
      Button {
        openingPluginSettings = true
      } label: {
        Text("Set up \(pluginTitle)")
      }
      .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, pill: true))
      .padding(.top, 8)
      Spacer()
    }
    .padding(.horizontal, 36)
  }

  private func errorView(_ error: PluginViewError) -> some View {
    let message: String =
      if let detail = error.detail, !detail.isEmpty {
        detail
      } else {
        switch error.parsedCode {
        case .notFound: String(localized: "This view isn’t available on \(host.displayName).")
        case .disabled, .crashed: String(localized: "\(pluginTitle)’s script stopped running.")
        case .timeout: String(localized: "\(pluginTitle) took too long to answer.")
        case .unavailable: String(localized: "The plugin host isn’t running on \(host.displayName).")
        default: String(localized: "Couldn’t load \(viewTitle).")
        }
      }
    return PanelEmpty(icon: .alert, title: Text("Couldn’t load \(viewTitle)"), detail: Text(verbatim: message)) {
      HStack(spacing: 10) {
        Button("Try again") { Task { await load() } }
        if plugin != nil {
          Button("Plugin settings") { openingPluginSettings = true }
        }
      }
    }
  }

  // MARK: RPCs

  private func load() async {
    guard !needsSetup else {
      loading = false
      return
    }
    loading = true
    defer { loading = false }
    do {
      let result = try await host.client.pluginViewData(pluginId: pluginId, viewId: viewId, params: params)
      if result.ok, let view = result.view {
        content = view
        error = nil
        updatedAt = .now
        if case .form(let form) = view {
          var defaults: [String: PluginFormValue] = [:]
          for field in form.fields { defaults[field.key] = field.defaultValue }
          formValues = defaults
        }
      } else {
        error = result.error ?? PluginViewError.make(code: "failed", detail: nil)
      }
    } catch {
      self.error = PluginViewError.make(
        code: "request_failed",
        detail: host.words(for: error) ?? error.localizedDescription)
    }
  }

  private func trigger(_ action: PluginViewAction, rowId: String?) {
    if let open = action.open {
      pushedTarget = PushedView(viewId: open.view, params: open.params ?? [:], title: action.label)
      return
    }
    if action.confirm != nil || action.destructive == true {
      pendingConfirm = (action, rowId)
      return
    }
    Task { await executeAction(action, rowId: rowId) }
  }

  private func executeAction(_ action: PluginViewAction, rowId: String?) async {
    runningActionId = action.id
    defer { runningActionId = nil }
    do {
      let values: [String: PluginFormValue]? = {
        if case .form = content { return formValues }
        return nil
      }()
      let result = try await host.client.pluginViewAction(
        pluginId: pluginId, viewId: viewId, params: params,
        action: action.id, row: rowId, values: values)
      if result.ok {
        if let notice = result.notice, !notice.isEmpty {
          toast = MarketToast(text: notice, ok: true)
        }
        if let open = result.open {
          pushedTarget = PushedView(viewId: open.view, params: open.params ?? [:], title: nil)
        } else {
          await load()
        }
      } else {
        toast = MarketToast(
          text: result.error?.detail ?? String(localized: "Action failed."), ok: false)
      }
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }
}
