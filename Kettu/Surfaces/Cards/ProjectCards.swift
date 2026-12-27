import KettuKit
import SwiftUI

/// One project, small: its folder, who is at work in it, and the counts.
struct ProjectSmallCard: View {
  let project: ProjectCard
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    CardCanvas(size: .small) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          CardFolder(size: 38, repo: project.isRepo == true)
          Spacer(minLength: 0)
          let active = project.rows.filter { $0.endedAt == nil }
          if !active.isEmpty { MarkStack(rows: active, count: min(active.count, 3), size: 26) }
        }
        .frame(height: 38)
        Text(verbatim: project.name).cardText(.name).lineLimit(1).padding(.top, 7)
        VStack(alignment: .leading, spacing: 5) { counts }
          .font(.system(size: 14))
          .foregroundStyle(inks.second)
          .padding(.top, 6)
        Spacer(minLength: 0)
        if project.needs == 0, project.unread == 0, let host = project.hostName {
          ComputerName(name: host, platform: project.platform)
        }
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var counts: some View {
    if project.needs > 0 {
      count(Text("\(project.needs) need you").foregroundStyle(inks.hot).fontWeight(.medium)) {
        WaitMark(size: 8).padding(-3)
      }
    }
    if project.working > 0 {
      count(Text("\(project.working) working")) { StillDots(size: 12) }
    }
    if project.unread > 0 {
      count(Text("\(project.unread) to read")) { ReadMark() }
    }
    if project.needs == 0, project.unread == 0 {
      if project.working > 0, let line = project.rows.first(where: { $0.endedAt == nil })?.title {
        Text(verbatim: line).cardText(.faint, size: 13).lineLimit(1)
      } else if project.working == 0 {
        (project.updatedAt.map { Text("Quiet since \(CardTime.since($0, now: now))") } ?? Text("Quiet"))
          .cardText(.faint, size: 13).lineLimit(2)
      }
    }
  }

  private func count(_ text: Text, @ViewBuilder mark: () -> some View) -> some View {
    HStack(spacing: 6) {
      mark().frame(width: 13)
      text.lineLimit(1)
    }
    .frame(height: 17)
  }
}

private struct ProjectHead: View {
  let project: ProjectCard
  let folder: CGFloat
  let font: CGFloat

  var body: some View {
    HStack(spacing: 8) {
      Link(destination: project.url) {
        HStack(spacing: 8) {
          CardFolder(size: folder, repo: project.isRepo == true)
          Text(verbatim: project.name).cardText(.title, size: font).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      PlusLink(url: project.newSessionURL)
    }
    .frame(height: max(22, folder))
  }
}

/// One project, medium: its three liveliest sessions.
struct ProjectMediumCard: View {
  let project: ProjectCard
  @Environment(\.cardDate) private var now

  var body: some View {
    CardCanvas(size: .medium) {
      VStack(alignment: .leading, spacing: 0) {
        ProjectHead(project: project, folder: 22, font: 16)
        VStack(spacing: 0) {
          ForEach(project.rows.prefix(3)) { CardSessionRow(row: $0) }
        }
        .padding(.top, 5)
        if project.rows.isEmpty {
          Text("No sessions yet").cardText(.small).padding(.top, 6)
        }
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// One project, large: its first request to answer, its sessions, and what they changed.
struct ProjectLargeCard: View {
  let project: ProjectCard
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .large) {
      VStack(alignment: .leading, spacing: 0) {
        ProjectHead(project: project, folder: 26, font: 19)
        let request = project.rows.first(where: \.waits)
        if let request { RequestBox(row: request).padding(.top, 12) }
        VStack(spacing: 0) {
          ForEach(project.rows.filter { $0.id != request?.id }.prefix(request == nil ? 7 : 3)) {
            CardSessionRow(row: $0)
          }
        }
        .padding(.top, 5)
        if project.rows.isEmpty {
          Text("No sessions yet").cardText(.small).padding(.top, 6)
        }
        Spacer(minLength: 0)
        HStack(spacing: 8) {
          if let files = project.files, files > 0 {
            Text("\(files) files")
            if let added = project.added { Text(verbatim: "+\(added)").foregroundStyle(inks.added) }
            if let removed = project.removed { Text(verbatim: "−\(removed)").foregroundStyle(inks.removed) }
          } else if let host = project.hostName {
            ComputerName(name: host, platform: project.platform, font: 13)
          }
          Spacer(minLength: 0)
          if let number = project.pullRequest { PullRequestMark(number: number) }
        }
        .font(.system(size: 13, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(inks.second)
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// Up to four projects, each with its counts; six on the large card.
struct ProjectsCard: View {
  let projects: [ProjectCard]
  let size: CardSize
  @Environment(\.inks) private var inks

  var body: some View {
    let most = size == .large ? 10 : 4
    let shown = Array(projects.prefix(most))
    CardCanvas(size: size) {
      VStack(spacing: 8) {
        ForEach(0..<max(1, (most / 2)), id: \.self) { line in
          HStack(spacing: 8) {
            ForEach(0..<2, id: \.self) { column in
              let index = line * 2 + column
              if index < shown.count {
                Link(destination: shown[index].url) { ProjectCell(project: shown[index]) }
              } else {
                Color.clear
              }
            }
          }
        }
      }
      .padding(14)
    }
  }
}

private struct ProjectCell: View {
  let project: ProjectCard
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 7) {
        CardFolder(size: 19, repo: project.isRepo == true)
        Text(verbatim: project.name).font(.system(size: 14.5, weight: .semibold)).tracking(-0.25)
          .foregroundStyle(inks.ink).lineLimit(1)
      }
      HStack(spacing: 10) {
        if project.needs > 0 { count(project.needs) { WaitMark(size: 7).padding(-2) }.foregroundStyle(inks.hot) }
        if project.working > 0 { count(project.working) { StillDots(size: 12) } }
        if project.unread > 0 { count(project.unread) { ReadMark(size: 7) } }
        if project.needs + project.working + project.unread == 0 {
          (project.updatedAt.map { Text(verbatim: CardTime.ago($0, now: now)) } ?? Text("Quiet"))
            .foregroundStyle(inks.third)
        }
      }
      .font(.system(size: 13, weight: .medium))
      .monospacedDigit()
      .foregroundStyle(inks.second)
      .frame(height: 16)
    }
    .padding(.horizontal, 11)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(inks.tile, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      Text("\(project.name), \(project.needs) need you, \(project.working) working, \(project.unread) to read"))
  }

  private func count(_ number: Int, @ViewBuilder mark: () -> some View) -> some View {
    HStack(spacing: 5) {
      mark()
      Text(number, format: .number)
    }
  }
}
