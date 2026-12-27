import KettuKit
import SwiftUI

/// Every project on a computer, searchable with full path and recent activity.
struct HostProjectsPage: View {
  let host: HostModel
  @State private var query = ""
  @State private var iconPickerProject: Project?
  @State private var openingFolder = false

  private var allProjects: [Project] {
    host.projects.filter { !$0.missing }.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private var filteredProjects: [Project] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return allProjects }
    return allProjects.filter {
      $0.name.localizedCaseInsensitiveContains(trimmed) || $0.path.localizedCaseInsensitiveContains(trimmed)
    }
  }

  var body: some View {
    let model = UIDevice.current.model
    Form {
      Section {
        SearchField(prompt: Text("Filter projects"), text: $query)
      }
      .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

      Section {
        if filteredProjects.isEmpty {
          Text(query.isEmpty ? "No projects yet." : "No matching projects.")
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(filteredProjects) { project in
            NavigationLink(value: AppRoute.project(hostId: host.id, path: project.path)) {
              projectDetailRow(project)
            }
            .contextMenu {
              Button {
                iconPickerProject = project
              } label: {
                Label("Customize icon…", image: .paint)
              }
              .disabled(!host.state.isConnected)
            }
          }
        }
        Button {
          openingFolder = true
        } label: {
          Label("Open a project…", image: .folderAdd)
            .foregroundStyle(Palette.primaryInk)
            .fontWeight(.medium)
        }
        .labelStyle(TintedLabelStyle())
        .disabled(!host.state.isConnected)
      } header: {
        CountedHeader(title: Text("Projects"), count: filteredProjects.count)
      }
    }
    .formPage(Text("Projects"), computer: host, density: .compact)
    .sheet(item: $iconPickerProject) { project in
      ProjectIconPickerSheet(host: host, project: project)
    }
    .sheet(isPresented: $openingFolder) {
      HostFolderBrowser(
        host: host,
        note: Text(
          "The project stays on \(host.displayName) and is not copied to this \(model); the agent reads and writes it there."
        )
      ) { path in
        _ = try await host.client.addProject(path)
      }
    }
  }

  private func projectDetailRow(_ project: Project) -> some View {
    let sessionsCount = host.visibleSessions.count { $0.projectPath == project.path }
    let lastActive: String? =
      project.lastOpenedAt > 0
      ? Date(timeIntervalSince1970: host.clock.local(project.lastOpenedAt) / 1000).formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated))
      : nil
    return HStack(alignment: .top, spacing: 12) {
      ProjectIconMark(
        icon: project.icon,
        size: 20,
        fallback: .line(Palette.iconInk),
        defaultIconTint: Palette.iconInk
      )
      .frame(width: 30)
      .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: project.name)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: NewSessionView.shortPath(project.path))
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
        HStack(spacing: 5) {
          Text("^[\(sessionsCount) session](inflect: true)")
          if let lastActive {
            Text(verbatim: "·")
            Text(verbatim: lastActive)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.faint)
        .lineLimit(1)
      }
    }
    .padding(.vertical, 2.5)
  }
}
