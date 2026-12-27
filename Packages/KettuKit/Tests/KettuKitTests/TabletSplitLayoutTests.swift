import Foundation
import Testing

@testable import KettuKit

@Suite("Tablet split layout thresholds, detailSizeClass stability, and Workbench panel machine")
struct TabletSplitLayoutTests {
  private enum TestPanel: String, Equatable, Sendable {
    case files
    case artifacts
    case changes
  }

  @Test("Classifies container width into single-, two-, and three-column regimes including boundaries")
  func classifiesColumnModesAcrossBreakpoints() {
    // Unmeasured / degenerate widths default cleanly to threeColumns.
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 0) == .threeColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: -100) == .threeColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: .nan) == .threeColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: .infinity) == .threeColumns)

    // Narrow regular (open iPhone Duo upright 669 pt, iPad mini 744 pt and iPad 11" 834 pt upright).
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 669) == .singleColumn)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 744) == .singleColumn)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 834) == .singleColumn)

    // Medium regular (open iPhone Duo on its side 867 pt beside its bar, iPad 13" upright 1024 pt).
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 850) == .twoColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 867) == .twoColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 951) == .twoColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 1099.5) == .twoColumns)

    // Wide regular (iPad mini/11"/13" landscape).
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 1100) == .threeColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 1194) == .threeColumns)
    #expect(TabletSplitLayout.columnMode(forContainerWidth: 1366) == .threeColumns)
  }

  @Test("With two columns the Workbench is as wide as the list whose place it takes")
  func resolvesColumnWidthsAcrossBreakpoints() {
    #expect(TabletSplitLayout.sidebarWidth(containerWidth: 867) == 320)
    #expect(TabletSplitLayout.workbenchWidth(containerWidth: 867) == 320)
    #expect(TabletSplitLayout.sidebarWidth(containerWidth: 1099.5) == 320)
    #expect(TabletSplitLayout.workbenchWidth(containerWidth: 1099.5) == 320)
    #expect(TabletSplitLayout.sidebarWidth(containerWidth: 1194) == 340)
    #expect(TabletSplitLayout.workbenchWidth(containerWidth: 1194) == 382)
    #expect(TabletSplitLayout.workbenchWidth(containerWidth: 1366) == 402)
    #expect(TabletSplitLayout.workbenchWidth(containerWidth: 669) == 360)
  }

  @Test("A tab's root counts as shown beside an open page, and not once something covers it")
  func showsTabRootBesideAnOpenPage() {
    func shows(
      _ width: Double, open: Bool, wide: Bool = true, over: Bool = false, workbench: Bool = false,
      artifact: Bool = false, you: Bool = false
    ) -> Bool {
      let plan = TabletSplitLayout.resolve(
        .init(
          containerWidth: width, sidebarOpenWide: wide, sidebarOpenCompact: over, hasColumn3Context: open,
          workbenchOpen: workbench, isArtifactFullScreen: artifact))
      return TabletSplitLayout.showsTabRoot(in: plan, nothingOpen: !open, youInList: you)
    }
    // Docked beside the page.
    for width in [867.0, 1024, 1194, 1366] {
      #expect(shows(width, open: true))
      #expect(shows(width, open: false))
      #expect(!shows(width, open: true, artifact: true))
      #expect(!shows(width, open: true, you: true))
      // Put aside, the tabs still fill the page's place while nothing is open.
      #expect(!shows(width, open: true, wide: false))
      #expect(shows(width, open: false, wide: false))
    }
    // The Workbench takes the list's place with two columns, and stands beside it with three.
    #expect(!shows(1024, open: true, workbench: true))
    #expect(shows(1194, open: true, workbench: true))
    // One column: the page covers the tabs until the list slides over it.
    #expect(!shows(669, open: true))
    #expect(shows(834, open: true, over: true))
    #expect(!shows(834, open: true, over: true, you: true))
    #expect(shows(669, open: false))
    #expect(!shows(669, open: false, you: true))
  }

  @Test("Keeps detailSizeClass stable across Workbench and Artifacts toggles on Duo and iPad widths")
  func keepsDetailSizeClassStableOnPanelToggle() {
    // Representative real-world regular widths that previously crossed the 520 pt cliff on toggle:
    // - iPhone Duo unfolded portrait (669) & landscape (880, 951)
    // - iPad 10.9"/11" portrait (820, 834) & landscape (1180, 1194)
    // - iPad 13" portrait (1024) & landscape (1366)
    let widths: [Double] = [669, 820, 834, 880, 951, 1024, 1180, 1194, 1366]

    for width in widths {
      var currentSizeClass: TabletSplitSizeClass = .regular
      for open in [false, true, false, true, false] {
        let plan = TabletSplitLayout.resolve(
          TabletSplitLayout.Input(
            containerWidth: width,
            sidebarOpenWide: true,
            sidebarOpenCompact: false,
            hasColumn3Context: true,
            workbenchOpen: open,
            hasOverviewDetail: false,
            isArtifactFullScreen: false,
            previousDetailSizeClass: currentSizeClass
          )
        )
        #expect(plan.detailSizeClass == .regular, "Width \(width) should stay .regular when workbenchOpen=\(open)")
        currentSizeClass = plan.detailSizeClass
      }
    }
  }

  @Test("Applies 60 pt hysteresis deadband to detailSizeClass and ignores unmeasured widths")
  func appliesDetailSizeClassHysteresis() {
    // Starts regular and stays regular down to 440 pt.
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 520, previous: .regular) == .regular)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 471, previous: .regular) == .regular)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 440, previous: .regular) == .regular)

    // Ultra-narrow squeeze (< 440 pt, e.g., 1100 pt 3-col = 377 pt or iPad Mini landscape 3-col = 410 pt) enters .compact.
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 439.5, previous: .regular) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 410, previous: .regular) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 377, previous: .regular) == .compact)

    // Once compact, fluctuations inside [440, 500) stay .compact without thrashing.
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 440, previous: .compact) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 471, previous: .compact) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 499.5, previous: .compact) == .compact)

    // Crossing >= 500 pt returns cleanly to .regular.
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 500, previous: .compact) == .regular)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 643, previous: .compact) == .regular)

    // Unmeasured or non-finite widths never flip the current size class.
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 0, previous: .regular) == .regular)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: 0, previous: .compact) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: .nan, previous: .compact) == .compact)
    #expect(TabletSplitLayout.resolveDetailSizeClass(detailColumnWidth: -10, previous: .regular) == .regular)
  }

  @Test("Resolves two-column sidebar yielding, three-column docking, floating overlays, and full-screen artifacts")
  func resolvesColumnVisibilityAndLayoutIdentity() {
    // Unfolded iPhone Duo landscape (951 pt): the Workbench slides in as the list slides out.
    let duoClosed = TabletSplitLayout.resolve(
      .init(containerWidth: 951, sidebarOpenWide: true, hasColumn3Context: true, workbenchOpen: false)
    )
    #expect(duoClosed.showsDockedSidebar == true)
    #expect(duoClosed.showsDockedColumn3 == false)
    #expect(duoClosed.showsFloatingColumn3 == false)
    #expect(duoClosed.detailColumnWidth == 951 - 320.5)
    #expect(duoClosed.shouldAnimateColumn3Transition == true)
    #expect(duoClosed.shouldAnimateSidebarTransition == false)

    let duoOpen = TabletSplitLayout.resolve(
      .init(containerWidth: 951, sidebarOpenWide: true, hasColumn3Context: true, workbenchOpen: true)
    )
    #expect(duoOpen.showsDockedSidebar == false)
    #expect(duoOpen.showsDockedColumn3 == true)
    #expect(duoOpen.showsFloatingColumn3 == false)
    #expect(duoOpen.detailColumnWidth == 951 - 320.5)
    #expect(duoOpen.slidesSidebarOut == true)
    #expect(duoOpen.detailLayoutIdentity == duoClosed.detailLayoutIdentity)

    // Unfolded iPhone Duo portrait (669 pt): floating overlay & drawer never alter detailLayoutIdentity.
    let portraitClosed = TabletSplitLayout.resolve(
      .init(containerWidth: 669, sidebarOpenCompact: false, hasColumn3Context: true, workbenchOpen: false)
    )
    let portraitOpen = TabletSplitLayout.resolve(
      .init(containerWidth: 669, sidebarOpenCompact: true, hasColumn3Context: true, workbenchOpen: true)
    )
    #expect(portraitOpen.showsFloatingColumn3 == true)
    #expect(portraitOpen.showsDrawerSidebar == true)
    #expect(portraitOpen.showsDockedSidebar == false)
    #expect(portraitOpen.showsDockedColumn3 == false)
    #expect(portraitOpen.shouldAnimateColumn3Transition == true)
    #expect(portraitOpen.shouldAnimateSidebarTransition == true)
    #expect(portraitOpen.detailColumnWidth == 669)
    #expect(portraitOpen.detailLayoutIdentity == portraitClosed.detailLayoutIdentity)

    // Wide landscape (1194 pt): all 3 columns dock simultaneously.
    let ipadThree = TabletSplitLayout.resolve(
      .init(containerWidth: 1194, sidebarOpenWide: true, hasColumn3Context: true, workbenchOpen: true)
    )
    #expect(ipadThree.showsDockedSidebar == true)
    #expect(ipadThree.showsDockedColumn3 == true)
    #expect(ipadThree.slidesSidebarOut == false)
    #expect(ipadThree.detailColumnWidth == 1194 - 340.5 - 382.5)

    // Artifact full-screen hides both sidebar and Column 3.
    let artifactFS = TabletSplitLayout.resolve(
      .init(
        containerWidth: 1194,
        sidebarOpenWide: true,
        hasColumn3Context: true,
        workbenchOpen: true,
        isArtifactFullScreen: true
      )
    )
    #expect(artifactFS.showsDockedSidebar == false)
    #expect(artifactFS.showsDockedColumn3 == false)
    #expect(artifactFS.showsFloatingColumn3 == false)
    #expect(artifactFS.detailColumnWidth == 1194)
  }

  @Test("Coordinates the sidebar button and the edge swipe with the Workbench")
  func coordinatesSidebarTransitions() {
    // 2-column mode with Workbench docked: the sidebar button slides the Workbench out and the list back in.
    let swap = TabletSplitLayout.toggleSidebar(
      containerWidth: 951,
      sidebarOpenWide: true,
      sidebarOpenCompact: false,
      showsDockedColumn3: true
    )
    #expect(swap.sidebarOpenWide == true)
    #expect(swap.dismissWorkbench == true)
    #expect(swap.animate == true)

    // 3-column mode: sidebar toggle flips sidebarOpenWide without dismissing Workbench or animating.
    let wideToggle = TabletSplitLayout.toggleSidebar(
      containerWidth: 1194,
      sidebarOpenWide: true,
      sidebarOpenCompact: false,
      showsDockedColumn3: true
    )
    #expect(wideToggle.sidebarOpenWide == false)
    #expect(wideToggle.dismissWorkbench == false)
    #expect(wideToggle.animate == false)

    // Single-column mode: sidebar toggle animates the slide-over drawer.
    let drawerToggle = TabletSplitLayout.toggleSidebar(
      containerWidth: 669,
      sidebarOpenWide: true,
      sidebarOpenCompact: false,
      showsDockedColumn3: false
    )
    #expect(drawerToggle.sidebarOpenCompact == true)
    #expect(drawerToggle.animate == true)

    // Edge swipe in 2-column mode yields docked Workbench without animation.
    let swipe2 = TabletSplitLayout.openSidebarFromEdgeSwipe(
      containerWidth: 951,
      sidebarOpenWide: false,
      sidebarOpenCompact: false,
      showsDockedColumn3: true
    )
    #expect(swipe2.sidebarOpenWide == true)
    #expect(swipe2.dismissWorkbench == true)
    #expect(swipe2.animate == false)
  }

  @Test(
    "Workbench panel machine snaps docked open/close, animates floating & in-column switches, and suppresses no-ops")
  func drivesWorkbenchPanelStateMachine() {
    // Docked toggle: never animates HStack squeeze.
    let dockedOpen = TabletWorkbenchPanelMachine.toggle(isOpen: false, selectedPanel: TestPanel?.none, canDock: true)
    #expect(dockedOpen == .init(isOpen: true, selectedPanel: nil, changed: true, animate: false))

    let dockedClose = TabletWorkbenchPanelMachine.toggle(
      isOpen: true, selectedPanel: TestPanel.artifacts, canDock: true)
    #expect(dockedClose == .init(isOpen: false, selectedPanel: .artifacts, changed: true, animate: false))

    // Floating toggle: animates overlay smoothly.
    let floatingOpen = TabletWorkbenchPanelMachine.toggle(isOpen: false, selectedPanel: TestPanel?.none, canDock: false)
    #expect(floatingOpen == .init(isOpen: true, selectedPanel: nil, changed: true, animate: true))

    // Direct open(.artifacts) from closed docked state: single-frame snap.
    let directArtifactsDocked = TabletWorkbenchPanelMachine.open(
      currentOpen: false, currentPanel: TestPanel?.none, targetPanel: .artifacts, canDock: true
    )
    #expect(directArtifactsDocked == .init(isOpen: true, selectedPanel: .artifacts, changed: true, animate: false))

    // Repeated open(.artifacts) when already open on .artifacts: pure no-op.
    let repeatedArtifacts = TabletWorkbenchPanelMachine.open(
      currentOpen: true, currentPanel: TestPanel.artifacts, targetPanel: .artifacts, canDock: true
    )
    #expect(repeatedArtifacts.changed == false)
    #expect(repeatedArtifacts.animate == false)

    // Switching panel while already open in docked mode: animates inside Column 3 (detailPane doesn't move).
    let switchInPlace = TabletWorkbenchPanelMachine.open(
      currentOpen: true, currentPanel: TestPanel.files, targetPanel: .artifacts, canDock: true
    )
    #expect(switchInPlace == .init(isOpen: true, selectedPanel: .artifacts, changed: true, animate: true))

    // Close when already closed: no-op.
    let redundantClose = TabletWorkbenchPanelMachine.close(isOpen: false, selectedPanel: TestPanel.files, canDock: true)
    #expect(redundantClose.changed == false)
    #expect(redundantClose.animate == false)

    // Back to grid when already on grid: no-op; when on a panel: animates back to grid.
    let noopBack = TabletWorkbenchPanelMachine.backToGrid(isOpen: true, currentPanel: TestPanel?.none)
    #expect(noopBack.changed == false)
    let validBack = TabletWorkbenchPanelMachine.backToGrid(isOpen: true, currentPanel: TestPanel.artifacts)
    #expect(validBack == .init(isOpen: true, selectedPanel: nil, changed: true, animate: true))
  }

  @Test("Builds single-pass session and project artifact snapshots excluding scratch and deleted items")
  func buildsSessionArtifactsSnapshot() {
    let items: [ArtifactSummary] = [
      makeArtifact(id: "a1", project: "/repo", sessionId: "s1", updatedAt: 100),
      makeArtifact(id: "a2", project: "/repo", sessionId: "s2", updatedAt: 300),
      makeArtifact(id: "a3", project: "/repo", sessionId: "s1", updatedAt: 200),
      makeArtifact(id: "a4", project: "/repo", sessionId: "s1", updatedAt: 400, scratch: true),
      makeArtifact(id: "a5", project: "/repo", sessionId: "s1", updatedAt: 500, deletedAt: 501),
      makeArtifact(id: "a6", project: "/other", sessionId: "s1", updatedAt: 600),
    ]

    let projectView = SessionArtifactsSnapshot.build(
      from: items, projectPath: "/repo", sessionId: "s1", filter: .project
    )
    #expect(projectView.projectCount == 3)
    #expect(projectView.sessionCount == 2)
    #expect(projectView.shownArtifacts.map(\.id) == ["a2", "a3", "a1"])
    #expect(projectView.sessionArtifacts.map(\.id) == ["a3", "a1"])

    let sessionView = SessionArtifactsSnapshot.build(
      from: items, projectPath: "/repo", sessionId: "s1", filter: .session
    )
    #expect(sessionView.shownArtifacts.map(\.id) == ["a3", "a1"])

    // When projectPath is nil, falls back to matching sessionId across non-scratch, non-deleted items.
    let noProject = SessionArtifactsSnapshot.build(
      from: items, projectPath: nil, sessionId: "s1", filter: .project
    )
    #expect(noProject.shownArtifacts.map(\.id) == ["a6", "a3", "a1"])
  }

  private func makeArtifact(
    id: String,
    project: String,
    sessionId: String,
    updatedAt: Double,
    scratch: Bool = false,
    deletedAt: Double? = nil
  ) -> ArtifactSummary {
    ArtifactSummary(
      id: id,
      title: id,
      project: project,
      scratch: scratch,
      sessionId: sessionId,
      version: 1,
      pages: 1,
      size: 1024,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
      editing: [],
      canvas: false,
      type: "document"
    )
  }
}
