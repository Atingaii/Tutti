import {
  ComputerIcon,
  UserGroupIcon,
  KanbanIcon,
  PieChartIcon,
  StackStarIcon,
  Store01Icon,
  TimeScheduleIcon,
} from '@hugeicons/core-free-icons'
import type { IconSvgElement } from '@hugeicons/react'
import type { SidebarPage } from '@shared/settings'

/** Each page's icon, the same wherever the page is named. */
export const PAGE_ICON: Record<SidebarPage, IconSvgElement> = {
  overview: KanbanIcon,
  artifacts: StackStarIcon,
  routines: TimeScheduleIcon,
  rooms: UserGroupIcon,
  marketplace: Store01Icon,
  usage: PieChartIcon,
  remoteDesktop: ComputerIcon,
}
