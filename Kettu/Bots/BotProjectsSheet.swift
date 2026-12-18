import KettuKit
import SwiftUI

/// 半高受管项目速选 Sheet（对齐高保真设计稿帧 08）：
/// - 支持从对话输入框 `N projects` 芯片、工作台 `Work` / `Details` 以及新建表单进入；
/// - 顶部 `Any project on demand` 软方开关与按电脑分组的圆角方勾选列表联动；
/// - 当传入 `onMentionProject` 时，每行右侧提供 `@` 速指按钮将项目名直接插入对话输入框。
struct BotProjectsSheet: View {
  /// 数据持久化模式：直接更新指定 Bot 或作为草稿回调给外层表单。
  enum Mode {
    case live(bot: BotView)
    case draft(selected: [BotTargetRef], onApply: ([BotTargetRef]) -> Void)
  }

  let host: HostModel
  let mode: Mode
  /// 从对话页打开时提供，用于把项目名称以 `@project` 插入输入框。
  var onMentionProject: ((String) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var anyProject: Bool
  @State private var selectedKeys: Set<TargetKey>
  @State private var hydratedAllProjectHosts = false
  @State private var saving = false
  @State private var errorMessage: String?

  private struct TargetKey: Hashable {
    /// Nil refers to the Bot's local Home Host.
    let hostId: String?
    let projectPath: String
  }

  private struct ComputerSection: Identifiable {
    let id: String
    let hostId: String?
    let name: String
    let online: Bool
    let isSelf: Bool
    let projects: [BotHostProject]
  }

  init(host: HostModel, bot: BotView, onMentionProject: ((String) -> Void)? = nil) {
    self.host = host
    self.mode = .live(bot: bot)
    self.onMentionProject = onMentionProject
    if let authorizedHosts = bot.authorizedHosts {
      let initialKeys: Set<TargetKey> = Set(
        authorizedHosts.flatMap { entry -> [TargetKey] in
          guard entry.projectMode == .selectedProjects else { return [] }
          let normalizedHost = BotTargetAuthorization.normalizeHostId(entry.hostId, homeHostId: host.id)
          return entry.projects.map { TargetKey(hostId: normalizedHost, projectPath: $0.path) }
        }
      )
      _anyProject = State(initialValue: false)
      _selectedKeys = State(initialValue: initialKeys)
    } else {
      let initial = bot.targets
      _anyProject = State(initialValue: initial.isEmpty && bot.targetMode != .selected)
      _selectedKeys = State(
        initialValue: Set(initial.map { Self.key(for: $0, homeHostId: host.id) })
      )
    }
  }

  init(host: HostModel, selected: [BotTargetRef], onApply: @escaping ([BotTargetRef]) -> Void) {
    self.host = host
    self.mode = .draft(selected: selected, onApply: onApply)
    self.onMentionProject = nil
    _anyProject = State(initialValue: selected.isEmpty)
    _selectedKeys = State(
      initialValue: Set(selected.map { Self.key(for: $0, homeHostId: host.id) })
    )
  }

  private static func key(for ref: BotTargetRef, homeHostId: String) -> TargetKey {
    let normalizedHost = (ref.hostId == nil || ref.hostId == homeHostId) ? nil : ref.hostId
    return TargetKey(hostId: normalizedHost, projectPath: ref.projectPath)
  }

  private var liveBot: BotView? {
    if case .live(let bot) = mode { return host.bot(bot.id) ?? bot }
    return nil
  }

  /// 汇总 `host.botTargets` 与 `app.hosts` 兜底项目，确保旧版宿主机也能正常列出本地与配对电脑项目。
  private var sections: [ComputerSection] {
    var result: [ComputerSection] = []
    var seenHosts: Set<String> = []

    if !host.botTargets.isEmpty {
      for target in host.botTargets {
        let normalizedHostId: String? =
          (target.isSelf || target.hostId == nil || target.hostId == host.id)
          ? nil : target.hostId
        let id = normalizedHostId ?? "__self__"
        guard seenHosts.insert(id).inserted else { continue }
        var projects = target.projects
        // 宿主机自报为空时尝试用本地已缓存项目列表兜底。
        if projects.isEmpty, normalizedHostId == nil {
          projects = host.projects.map { BotHostProject(path: $0.path, name: $0.name) }
        }
        result.append(
          ComputerSection(
            id: id,
            hostId: normalizedHostId,
            name: target.name.isEmpty ? host.displayName : target.name,
            online: target.online,
            isSelf: normalizedHostId == nil,
            projects: projects
          )
        )
      }
    }

    // 补充当前 Home Host 与其他已配对主机（防止 listTargets 未就绪时为空）。
    if !seenHosts.contains("__self__") {
      seenHosts.insert("__self__")
      result.insert(
        ComputerSection(
          id: "__self__",
          hostId: nil,
          name: host.displayName,
          online: host.state.isConnected,
          isSelf: true,
          projects: host.projects.map { BotHostProject(path: $0.path, name: $0.name) }
        ),
        at: 0
      )
    }

    for peer in app.hosts where peer.id != host.id {
      guard seenHosts.insert(peer.id).inserted else { continue }
      guard !peer.projects.isEmpty else { continue }
      result.append(
        ComputerSection(
          id: peer.id,
          hostId: peer.id,
          name: peer.displayName,
          online: peer.state.isConnected,
          isSelf: false,
          projects: peer.projects.map { BotHostProject(path: $0.path, name: $0.name) }
        )
      )
    }

    // 把已选中但尚未出现在列表中的自定义路径补回对应分组，防止编辑时意外丢失。
    let initialRefs: [BotTargetRef] =
      switch mode {
      case .live(let bot): (host.bot(bot.id) ?? bot).targets
      case .draft(let selected, _): selected
      }
    for ref in initialRefs {
      let key = Self.key(for: ref, homeHostId: host.id)
      let sectionId = key.hostId ?? "__self__"
      if let idx = result.firstIndex(where: { $0.id == sectionId }) {
        if !result[idx].projects.contains(where: { $0.path == ref.projectPath }) {
          let extra = BotHostProject(path: ref.projectPath, name: BotDisplay.targetDisplayName(ref))
          result[idx] = ComputerSection(
            id: result[idx].id,
            hostId: result[idx].hostId,
            name: result[idx].name,
            online: result[idx].online,
            isSelf: result[idx].isSelf,
            projects: result[idx].projects + [extra]
          )
        }
      }
    }

    return result
  }

  private var effectiveSelectedCount: Int {
    anyProject ? 0 : selectedKeys.count
  }

  private var headerSubtitle: String {
    let hosts = BotDisplay.pluralized(sections.count, singular: "computer", plural: "computers")
    if anyProject {
      return String(localized: "Any project on demand · \(hosts)")
    }
    return String(localized: "\(effectiveSelectedCount) selected · \(hosts)")
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          anyProjectToggleCard
            .padding(.horizontal, 16)
            .padding(.top, 2)

          ForEach(sections) { section in
            sectionHeader(section)
            if section.projects.isEmpty {
              Text("No projects listed on this computer yet.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .hairlineCard(radius: 18)
                .padding(.horizontal, 16)
            } else {
              projectsCard(section)
                .padding(.horizontal, 16)
            }
          }

          if let errorMessage {
            Text(verbatim: errorMessage)
              .font(Typography.facts)
              .foregroundStyle(Palette.danger)
              .padding(.horizontal, 20)
              .padding(.top, 12)
          }
        }
        .padding(.bottom, 24)
      }
      .scrollIndicators(.hidden)

      SheetFooter(line: true) {
        Button(action: save) {
          if saving {
            ProgressView().controlSize(.small)
          } else {
            Text(saveButtonTitle)
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(saving || (isLiveMode && !host.state.isConnected))
      }
    }
    .kettuSheet(desk: true)
    .presentationDetents([.medium, .large])
    .task {
      if host.state.isConnected {
        await host.refreshBotTargets()
      }
      hydrateAllProjectsSelectionsIfNeeded()
    }
  }

  private var isLiveMode: Bool {
    if case .live = mode { return true }
    return false
  }

  private var saveButtonTitle: String {
    if anyProject {
      return isLiveMode ? String(localized: "Save scope (Any project)") : String(localized: "Use any project")
    }
    let projects = BotDisplay.pluralized(selectedKeys.count, singular: "project", plural: "projects")
    if isLiveMode {
      return String(localized: "Save scope (\(projects))")
    }
    return String(localized: "Done (\(projects))")
  }

  private var header: some View {
    HStack(spacing: 11) {
      Image(icon: .folder)
        .font(Typography.icon(18))
        .foregroundStyle(Palette.folder)
        .frame(width: 38, height: 38)
        .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

      VStack(alignment: .leading, spacing: 1.5) {
        Text("Managed projects")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        Text(verbatim: headerSubtitle)
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 12)
  }

  private var anyProjectToggleCard: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Any project on demand")
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Text("Let this Bot dispatch into any folder you name")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Toggle("Any project on demand", isOn: $anyProject)
        .labelsHidden()
        .toggleStyle(.soft)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .hairlineCard(radius: 18)
  }

  private func sectionHeader(_ section: ComputerSection) -> some View {
    let selectedInSection = section.projects.count { project in
      !anyProject && selectedKeys.contains(TargetKey(hostId: section.hostId, projectPath: project.path))
    }
    let allSelected = !anyProject && !section.projects.isEmpty && selectedInSection == section.projects.count
    let statusWord = section.online ? String(localized: "Online") : String(localized: "Offline")

    return HStack(spacing: 6) {
      Text(verbatim: section.name)
        .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
      Text(verbatim: "\(statusWord) · \(selectedInSection)/\(section.projects.count)")
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.faint)
        .monospacedDigit()
      Spacer(minLength: 4)
      if !section.projects.isEmpty {
        Button {
          toggleAll(in: section, selectAll: !allSelected)
        } label: {
          Text(allSelected ? "Clear" : "Select all")
            .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 16)
    .padding(.bottom, 6)
  }

  private func projectsCard(_ section: ComputerSection) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(section.projects.enumerated()), id: \.element.path) { index, project in
        let key = TargetKey(hostId: section.hostId, projectPath: project.path)
        let isSelected = !anyProject && selectedKeys.contains(key)
        let activeCount = activeCount(hostId: section.hostId, projectPath: project.path)
        let sectionHost = section.hostId.flatMap(app.host) ?? (section.isSelf ? host : nil)
        let projectIcon = sectionHost?.projectIcon(project.path)

        HStack(spacing: 11) {
          Button {
            toggleProject(key)
          } label: {
            HStack(spacing: 11) {
              checkBox(selected: isSelected)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  if let projectIcon {
                    ProjectIconMark(
                      icon: projectIcon,
                      size: 15,
                      fallback: .line(Palette.iconInk),
                      defaultIconTint: Palette.iconInk,
                      dynamicType: false
                    )
                    .fixedSize()
                  }
                  Text(verbatim: project.name)
                    .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  if activeCount > 0 {
                    BotMiniTag(verbatim: String(localized: "\(activeCount) active"))
                  }
                }
                Text(verbatim: BotDisplay.compactPath(project.path))
                  .font(Typography.mono(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
            }
          }
          .buttonStyle(.plain)

          if let onMentionProject {
            Button {
              onMentionProject(project.name)
              dismiss()
            } label: {
              Image(icon: .at)
                .font(Typography.icon(13, .medium))
                .foregroundStyle(Palette.ink2)
                .frame(width: 30, height: 30)
                .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Mention \(project.name)"))
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .overlay(alignment: .top) {
          if index > 0 {
            Rectangle()
              .fill(Palette.lineSubtle)
              .frame(height: 0.5)
              .padding(.leading, 47)
          }
        }
      }
    }
    .hairlineCard(radius: 18)
  }

  private func checkBox(selected: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return ZStack {
      if selected {
        shape.fill(Palette.control)
        Image(icon: .check)
          .font(Typography.icon(12, .bold))
          .foregroundStyle(.white)
      } else {
        shape.strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 22, height: 22)
    .animation(.easeOut(duration: 0.14), value: selected)
  }

  private func activeCount(hostId: String?, projectPath: String) -> Int {
    guard let liveBot else { return 0 }
    return host.requests(forBot: liveBot.id).count { req in
      req.archivedAt == nil && req.status.isWorking && req.projectPath == projectPath
        && ((hostId == nil && (req.targetHostId == nil || req.targetHostId == host.id))
          || (hostId != nil && req.targetHostId == hostId))
    }
  }

  private func toggleProject(_ key: TargetKey) {
    if anyProject {
      anyProject = false
      selectedKeys = [key]
      return
    }
    if selectedKeys.contains(key) {
      selectedKeys.remove(key)
    } else {
      selectedKeys.insert(key)
    }
  }

  private func toggleAll(in section: ComputerSection, selectAll: Bool) {
    let keys = section.projects.map { TargetKey(hostId: section.hostId, projectPath: $0.path) }
    if selectAll {
      anyProject = false
      selectedKeys.formUnion(keys)
    } else {
      selectedKeys.subtract(keys)
    }
  }

  private func resolvedTargets() -> [BotTargetRef] {
    guard !anyProject else { return [] }
    var nameMap: [TargetKey: String] = [:]
    for section in sections {
      for project in section.projects {
        nameMap[TargetKey(hostId: section.hostId, projectPath: project.path)] = project.name
      }
    }
    return
      selectedKeys
      .sorted { lhs, rhs in
        if lhs.hostId != rhs.hostId { return (lhs.hostId ?? "") < (rhs.hostId ?? "") }
        return lhs.projectPath < rhs.projectPath
      }
      .map { key in
        BotTargetRef(
          hostId: key.hostId,
          projectPath: key.projectPath,
          projectName: nameMap[key]
        )
      }
  }

  private func hydrateAllProjectsSelectionsIfNeeded() {
    guard !hydratedAllProjectHosts, let bot = liveBot, let authorizedHosts = bot.authorizedHosts else { return }
    hydratedAllProjectHosts = true
    let allProjectHostIds = Set(
      authorizedHosts
        .filter { $0.projectMode == .allProjects }
        .map { BotTargetAuthorization.normalizeHostId($0.hostId, homeHostId: host.id) ?? "__self__" }
    )
    guard !allProjectHostIds.isEmpty else { return }
    if !sections.isEmpty && sections.allSatisfy({ allProjectHostIds.contains($0.id) }) {
      anyProject = true
      return
    }
    for section in sections where allProjectHostIds.contains(section.id) {
      for project in section.projects {
        selectedKeys.insert(TargetKey(hostId: section.hostId, projectPath: project.path))
      }
    }
  }

  private func resolvedAuthorizedHosts() -> [BotAuthorizedHost] {
    if anyProject {
      return sections.map { section in
        BotAuthorizedHost(
          hostId: section.hostId,
          hostName: section.name,
          projectMode: .allProjects,
          projects: []
        )
      }
    }
    var result: [BotAuthorizedHost] = []
    for section in sections {
      let picked = section.projects.filter {
        selectedKeys.contains(TargetKey(hostId: section.hostId, projectPath: $0.path))
      }
      guard !picked.isEmpty else { continue }
      let mode: BotHostProjectMode =
        (!section.projects.isEmpty && picked.count == section.projects.count)
        ? .allProjects
        : .selectedProjects
      result.append(
        BotAuthorizedHost(
          hostId: section.hostId,
          hostName: section.name,
          projectMode: mode,
          projects: mode == .allProjects
            ? []
            : picked.map { BotAuthorizedProject(path: $0.path, name: $0.name) }
        )
      )
    }
    return result
  }

  private func save() {
    let targets = resolvedTargets()
    switch mode {
    case .draft(_, let onApply):
      onApply(targets)
      dismiss()
    case .live(let bot):
      saving = true
      errorMessage = nil
      let changes: BotChanges =
        if (host.bot(bot.id) ?? bot).authorizedHosts != nil {
          BotChanges(authorizedHosts: resolvedAuthorizedHosts())
        } else {
          BotChanges(targets: targets)
        }
      Task {
        do {
          _ = try await host.updateBot(bot.id, changes: changes)
          dismiss()
        } catch {
          errorMessage = host.words(for: error)
        }
        saving = false
      }
    }
  }
}
