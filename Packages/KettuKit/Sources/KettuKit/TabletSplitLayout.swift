import Foundation

/// Pure horizontal size-class representation for `SplitMain`'s center detail column.
public enum TabletSplitSizeClass: Equatable, Hashable, Sendable {
  case regular
  case compact
}

/// Adaptive split-column docking regime derived from the split container's width.
public enum TabletSplitColumnMode: Equatable, Hashable, Sendable {
  /// Narrow regular width (`< 850 pt`): the page alone, the list as a card that slides over it.
  case singleColumn
  /// Medium regular width (`850..<1100 pt`): the list and the page. The Workbench comes in on the
  /// right as the list slides out on the left, and the page keeps its width.
  case twoColumns
  /// Wide regular width (`>= 1100 pt`, or unmeasured initial `0 pt`): all three columns dock side by side.
  case threeColumns
}

/// Pure geometry, column-visibility, size-class anti-thrashing, and sidebar/workbench coordination
/// rules for `SplitMain` on iPad and unfolded foldable displays.
public enum TabletSplitLayout {
  /// Minimum container width at which the list and the page fit side by side: an open iPhone Duo on
  /// its side (867 pt beside its bar) has it, an upright 11-inch iPad (834 pt) does not.
  public static let twoColumnDockWidth: Double = 850
  /// Minimum container width at which all three docked columns fit simultaneously.
  public static let threeColumnDockWidth: Double = 1100
  /// Width of the hairline divider rendered beside each docked side column.
  public static let dividerWidth: Double = 0.5
  /// Detail width below which `detailSizeClass` transitions from `.regular` to `.compact`.
  /// Chosen below typical 2-column and 11" 3-column detail widths (e.g., 457–590 pt) so toggling
  /// the right Workbench or Artifacts panel does not repeatedly flip `.regular <-> .compact`.
  public static let compactDetailEnterWidth: Double = 440
  /// Detail width at or above which `detailSizeClass` transitions back from `.compact` to `.regular`,
  /// creating a 60 pt hysteresis deadband against window resizing.
  public static let regularDetailExitWidth: Double = 500

  /// Inputs used to resolve a full split-shell layout plan for one frame.
  public struct Input: Equatable, Sendable {
    public var containerWidth: Double
    public var sidebarOpenWide: Bool
    public var sidebarOpenCompact: Bool
    public var hasColumn3Context: Bool
    public var workbenchOpen: Bool
    public var hasOverviewDetail: Bool
    public var isArtifactFullScreen: Bool
    public var previousDetailSizeClass: TabletSplitSizeClass

    public init(
      containerWidth: Double,
      sidebarOpenWide: Bool = true,
      sidebarOpenCompact: Bool = false,
      hasColumn3Context: Bool = false,
      workbenchOpen: Bool = false,
      hasOverviewDetail: Bool = false,
      isArtifactFullScreen: Bool = false,
      previousDetailSizeClass: TabletSplitSizeClass = .regular
    ) {
      self.containerWidth = containerWidth
      self.sidebarOpenWide = sidebarOpenWide
      self.sidebarOpenCompact = sidebarOpenCompact
      self.hasColumn3Context = hasColumn3Context
      self.workbenchOpen = workbenchOpen
      self.hasOverviewDetail = hasOverviewDetail
      self.isArtifactFullScreen = isArtifactFullScreen
      self.previousDetailSizeClass = previousDetailSizeClass
    }
  }

  /// The room the docked columns take from the page. Used with SwiftUI `.transaction(value:)` so a
  /// long session is laid out once, not every frame, when that room changes; a Workbench that
  /// takes the list's place leaves it as it is and slides.
  public struct DetailLayoutIdentity: Equatable, Hashable, Sendable {
    public var dockedRoom: Double

    public init(dockedRoom: Double) {
      self.dockedRoom = dockedRoom
    }
  }

  /// Resolved split-column layout plan for a single `SplitMain` evaluation.
  public struct Plan: Equatable, Hashable, Sendable {
    public var columnMode: TabletSplitColumnMode
    public var canDockTwoColumns: Bool
    public var canDockThreeColumns: Bool
    public var canOpenColumn3: Bool
    public var wantsColumn3: Bool
    public var showsDockedColumn3: Bool
    public var showsFloatingColumn3: Bool
    public var showsDockedSidebar: Bool
    /// The Workbench took the list's place: both stand on either side of the page, and the row of
    /// the three is moved over by the list's width.
    public var slidesSidebarOut: Bool
    public var showsDrawerSidebar: Bool
    public var sidebarVisible: Bool
    public var sidebarWidth: Double
    public var workbenchWidth: Double
    public var detailColumnWidth: Double
    public var detailSizeClass: TabletSplitSizeClass
    /// True only when Column 3 presents as a floating overlay that does not resize `detailPane`.
    public var shouldAnimateColumn3Transition: Bool
    /// True only when the sidebar presents as a slide-over drawer that does not resize `detailPane`.
    public var shouldAnimateSidebarTransition: Bool
    public var detailLayoutIdentity: DetailLayoutIdentity
  }

  /// Pure state mutation plan for the sidebar button and the edge swipe.
  public struct SidebarTransition: Equatable, Hashable, Sendable {
    public var sidebarOpenWide: Bool
    public var sidebarOpenCompact: Bool
    public var dismissWorkbench: Bool
    public var animate: Bool
  }

  /// Normalizes a raw geometry width into a finite non-negative point width (`0` for unmeasured or invalid).
  public static func normalizedWidth(_ width: Double) -> Double {
    guard width.isFinite, width > 0 else { return 0 }
    return width
  }

  /// Classifies a container width into the 1-, 2-, or 3-column docking regime.
  /// Unmeasured (`<= 0` or non-finite) defaults to `.threeColumns` to match initial split boot.
  public static func columnMode(forContainerWidth containerWidth: Double) -> TabletSplitColumnMode {
    let width = normalizedWidth(containerWidth)
    if width == 0 || width >= threeColumnDockWidth {
      return .threeColumns
    }
    if width >= twoColumnDockWidth {
      return .twoColumns
    }
    return .singleColumn
  }

  /// The room the list takes, with the margin around its card where there are three columns.
  public static func sidebarWidth(containerWidth: Double) -> Double {
    columnMode(forContainerWidth: containerWidth) == .threeColumns ? 340 : 320
  }

  /// The Workbench's width: with two columns exactly the list's, whose place it takes, and with
  /// three about a third of the window.
  public static func workbenchWidth(containerWidth: Double) -> Double {
    switch columnMode(forContainerWidth: containerWidth) {
    case .singleColumn: 360
    case .twoColumns: sidebarWidth(containerWidth: containerWidth)
    case .threeColumns: min(402, max(360, (normalizedWidth(containerWidth) * 0.32).rounded(.down)))
    }
  }

  /// Resolves `detailPane`'s horizontal size class with hysteresis so panel toggles and narrow
  /// resize fluctuations do not repeatedly flip `.regular <-> .compact` and rebuild `SessionScreen`.
  public static func resolveDetailSizeClass(
    detailColumnWidth: Double,
    previous: TabletSplitSizeClass = .regular
  ) -> TabletSplitSizeClass {
    guard detailColumnWidth.isFinite, detailColumnWidth > 0 else {
      return previous
    }
    switch previous {
    case .regular:
      return detailColumnWidth < compactDetailEnterWidth ? .compact : .regular
    case .compact:
      return detailColumnWidth >= regularDetailExitWidth ? .regular : .compact
    }
  }

  /// Resolves the full split-column plan from `input`.
  public static func resolve(_ input: Input) -> Plan {
    let width = normalizedWidth(input.containerWidth)
    let mode = columnMode(forContainerWidth: width)
    let canDockTwo = mode != .singleColumn
    let canDockThree = mode == .threeColumns

    let canOpenCol3 = input.hasColumn3Context && !input.isArtifactFullScreen
    let wantsCol3 = canOpenCol3 && (input.workbenchOpen || input.hasOverviewDetail)
    let showsDockedCol3 = canDockTwo && wantsCol3
    let showsFloatingCol3 = !canDockTwo && canOpenCol3 && input.workbenchOpen

    let showsDockedSide: Bool =
      if !canDockTwo || !input.sidebarOpenWide || input.isArtifactFullScreen {
        false
      } else if !canDockThree && showsDockedCol3 {
        false
      } else {
        true
      }
    let slides = canDockTwo && !canDockThree && showsDockedCol3 && input.sidebarOpenWide
    let showsDrawerSide = !canDockTwo && input.sidebarOpenCompact && !input.isArtifactFullScreen

    let sideWidth = sidebarWidth(containerWidth: width)
    let wbWidth = workbenchWidth(containerWidth: width)
    let sidebarRoom = showsDockedSide ? sideWidth + dividerWidth : 0
    let workbenchRoom = showsDockedCol3 ? wbWidth + dividerWidth : 0
    let detailWidth = width > 0 ? max(0, width - sidebarRoom - workbenchRoom) : 0
    let detailSizeClass = resolveDetailSizeClass(
      detailColumnWidth: detailWidth,
      previous: input.previousDetailSizeClass
    )

    return Plan(
      columnMode: mode,
      canDockTwoColumns: canDockTwo,
      canDockThreeColumns: canDockThree,
      canOpenColumn3: canOpenCol3,
      wantsColumn3: wantsCol3,
      showsDockedColumn3: showsDockedCol3,
      showsFloatingColumn3: showsFloatingCol3,
      showsDockedSidebar: showsDockedSide,
      slidesSidebarOut: slides,
      showsDrawerSidebar: showsDrawerSide,
      sidebarVisible: showsDockedSide || showsDrawerSide,
      sidebarWidth: sideWidth,
      workbenchWidth: wbWidth,
      detailColumnWidth: detailWidth,
      detailSizeClass: detailSizeClass,
      shouldAnimateColumn3Transition: !canDockTwo || (!canDockThree && input.sidebarOpenWide),
      shouldAnimateSidebarTransition: !canDockTwo,
      detailLayoutIdentity: DetailLayoutIdentity(dockedRoom: sidebarRoom + workbenchRoom)
    )
  }

  /// Whether a tab's root is on screen, whatever is open beside it: in the list, docked or slid over
  /// the page, or in the page's own place while nothing is open. You covers the list's root.
  public static func showsTabRoot(in plan: Plan, nothingOpen: Bool, youInList: Bool) -> Bool {
    if plan.sidebarVisible { return !youInList }
    guard nothingOpen else { return false }
    // With no room for two columns the list itself fills the window, and You can cover it there too.
    return plan.canDockTwoColumns || !youInList
  }

  /// Resolves the state transition for tapping the toolbar's sidebar button or `⌘B`.
  public static func toggleSidebar(
    containerWidth: Double,
    sidebarOpenWide: Bool,
    sidebarOpenCompact: Bool,
    showsDockedColumn3: Bool
  ) -> SidebarTransition {
    let mode = columnMode(forContainerWidth: containerWidth)
    switch mode {
    case .singleColumn:
      return SidebarTransition(
        sidebarOpenWide: sidebarOpenWide,
        sidebarOpenCompact: !sidebarOpenCompact,
        dismissWorkbench: false,
        animate: true
      )
    case .twoColumns:
      if showsDockedColumn3 {
        return SidebarTransition(
          sidebarOpenWide: true,
          sidebarOpenCompact: sidebarOpenCompact,
          dismissWorkbench: true,
          animate: true
        )
      }
      return SidebarTransition(
        sidebarOpenWide: !sidebarOpenWide,
        sidebarOpenCompact: sidebarOpenCompact,
        dismissWorkbench: false,
        animate: false
      )
    case .threeColumns:
      return SidebarTransition(
        sidebarOpenWide: !sidebarOpenWide,
        sidebarOpenCompact: sidebarOpenCompact,
        dismissWorkbench: false,
        animate: false
      )
    }
  }

  /// Resolves the state transition for opening the sidebar from the leading-edge swipe gesture.
  public static func openSidebarFromEdgeSwipe(
    containerWidth: Double,
    sidebarOpenWide: Bool,
    sidebarOpenCompact: Bool,
    showsDockedColumn3: Bool
  ) -> SidebarTransition {
    let mode = columnMode(forContainerWidth: containerWidth)
    switch mode {
    case .singleColumn:
      return SidebarTransition(
        sidebarOpenWide: sidebarOpenWide,
        sidebarOpenCompact: true,
        dismissWorkbench: false,
        animate: true
      )
    case .twoColumns:
      return SidebarTransition(
        sidebarOpenWide: true,
        sidebarOpenCompact: sidebarOpenCompact,
        dismissWorkbench: showsDockedColumn3,
        animate: showsDockedColumn3 && sidebarOpenWide
      )
    case .threeColumns:
      return SidebarTransition(
        sidebarOpenWide: true,
        sidebarOpenCompact: sidebarOpenCompact,
        dismissWorkbench: false,
        animate: false
      )
    }
  }
}

/// Pure, idempotent state machine governing Column 3 (Workbench / Artifacts / Bot / Inbox detail)
/// panel transitions and single-source animation policy.
public enum TabletWorkbenchPanelMachine {
  /// Resulting panel state and whether the UI should perform a state update and animation.
  public struct Transition<Panel: Equatable & Sendable>: Equatable, Sendable {
    public var isOpen: Bool
    public var selectedPanel: Panel?
    public var changed: Bool
    public var animate: Bool

    public init(isOpen: Bool, selectedPanel: Panel?, changed: Bool, animate: Bool) {
      self.isOpen = isOpen
      self.selectedPanel = selectedPanel
      self.changed = changed
      self.animate = animate
    }
  }

  /// Toggles Column 3 open/closed. Animates only when presented as a floating overlay (`!canDock`),
  /// avoiding animated per-frame `detailPane` width relayouts when docked.
  public static func toggle<Panel: Equatable & Sendable>(
    isOpen: Bool,
    selectedPanel: Panel?,
    canDock: Bool
  ) -> Transition<Panel> {
    Transition(
      isOpen: !isOpen,
      selectedPanel: selectedPanel,
      changed: true,
      animate: !canDock
    )
  }

  /// Opens Column 3 on `targetPanel` (or the grid when `nil`).
  /// Returns `changed == false` when already open on the exact same panel so callers skip
  /// redundant `@Observable` mutations and animations. Animates floating opens and in-column panel
  /// switches when already open; snaps docked `closed -> open` transitions in a single frame.
  public static func open<Panel: Equatable & Sendable>(
    currentOpen: Bool,
    currentPanel: Panel?,
    targetPanel: Panel?,
    canDock: Bool
  ) -> Transition<Panel> {
    let openChanged = !currentOpen
    let panelChanged = currentPanel != targetPanel
    guard openChanged || panelChanged else {
      return Transition(isOpen: currentOpen, selectedPanel: currentPanel, changed: false, animate: false)
    }
    let animate = openChanged ? !canDock : true
    return Transition(
      isOpen: true,
      selectedPanel: targetPanel,
      changed: true,
      animate: animate
    )
  }

  /// Closes Column 3. Returns `changed == false` when already closed.
  public static func close<Panel: Equatable & Sendable>(
    isOpen: Bool,
    selectedPanel: Panel?,
    canDock: Bool
  ) -> Transition<Panel> {
    guard isOpen else {
      return Transition(isOpen: false, selectedPanel: selectedPanel, changed: false, animate: false)
    }
    return Transition(
      isOpen: false,
      selectedPanel: selectedPanel,
      changed: true,
      animate: !canDock
    )
  }

  /// Returns from a drilled-in Workbench panel back to the Workbench tile grid without changing
  /// Column 3 visibility or `detailPane` width.
  public static func backToGrid<Panel: Equatable & Sendable>(
    isOpen: Bool,
    currentPanel: Panel?
  ) -> Transition<Panel> {
    guard currentPanel != nil else {
      return Transition(isOpen: isOpen, selectedPanel: nil, changed: false, animate: false)
    }
    return Transition(isOpen: isOpen, selectedPanel: nil, changed: true, animate: true)
  }
}

/// Filter scope for `SessionArtifactsPane`.
public enum SessionArtifactsFilter: Equatable, Hashable, Sendable {
  case session
  case project
}

/// Single-pass filtered, sorted, and counted artifact snapshot for `SessionArtifactsPane`,
/// eliminating repeated per-body filter/sort passes on first mount and updates.
public struct SessionArtifactsSnapshot: Equatable, Sendable {
  public var projectArtifacts: [ArtifactSummary]
  public var sessionArtifacts: [ArtifactSummary]
  public var shownArtifacts: [ArtifactSummary]

  public var projectCount: Int { projectArtifacts.count }
  public var sessionCount: Int { sessionArtifacts.count }

  public static func build(
    from artifacts: [ArtifactSummary],
    projectPath: String?,
    sessionId: String,
    filter: SessionArtifactsFilter
  ) -> SessionArtifactsSnapshot {
    var projectList: [ArtifactSummary] = []
    projectList.reserveCapacity(artifacts.count)
    for item in artifacts {
      guard !item.scratch, item.deletedAt == nil else { continue }
      if let projectPath {
        guard item.project == projectPath else { continue }
      } else {
        guard item.sessionId == sessionId else { continue }
      }
      projectList.append(item)
    }
    projectList.sort { lhs, rhs in
      if lhs.updatedAt != rhs.updatedAt {
        return lhs.updatedAt > rhs.updatedAt
      }
      return lhs.id < rhs.id
    }
    var sessionList: [ArtifactSummary] = []
    for item in projectList where item.sessionId == sessionId {
      sessionList.append(item)
    }
    let shown = filter == .session ? sessionList : projectList
    return SessionArtifactsSnapshot(
      projectArtifacts: projectList,
      sessionArtifacts: sessionList,
      shownArtifacts: shown
    )
  }
}
