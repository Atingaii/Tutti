import SwiftUI
import WidgetKit

@main
struct KettuWidgets: WidgetBundle {
  var body: some Widget {
    HomeWidgets().body
    LockWidgets().body
    KettuControls().body
  }
}

private struct HomeWidgets: WidgetBundle {
  var body: some Widget {
    SessionsWidget()
    BotWidget()
    BotsWidget()
    ProjectWidget()
    ProjectsWidget()
    PlanLimitsWidget()
    UsageWidget()
    OverviewWidget()
  }
}

private struct LockWidgets: WidgetBundle {
  var body: some Widget {
    NewSessionWidget()
    WaitingRequestsActivity()
    FollowActivity()
  }
}

private struct KettuControls: WidgetBundle {
  var body: some Widget {
    RequestsControlWidget()
    NewSessionControlWidget()
    BotControlWidget()
    ProjectControlWidget()
  }
}
