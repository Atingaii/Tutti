import { SIDEBAR_DISPLAY_PAGES, type SettingsPatch, type SidebarPage } from '@shared/settings'
import { marketplaceBrowsing } from '@renderer/lib/product'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage } from '@renderer/lib/host'
import { useSettingsStore } from '@renderer/stores/settings'
import {
  openArtifacts,
  openMarketplace,
  openOverview,
  openRemoteDesktopHub,
  openRoutines,
  openRooms,
  openSettingsRow,
  openUsage,
} from '@renderer/stores/view'

export { PAGE_ICON } from './page-icons'

export function availablePage(page: SidebarPage): boolean {
  return page !== 'marketplace' || marketplaceBrowsing
}

export const OPEN_PAGE: Record<SidebarPage, () => void> = {
  overview: openOverview,
  artifacts: openArtifacts,
  routines: openRoutines,
  rooms: openRooms,
  marketplace: openMarketplace,
  usage: openUsage,
  remoteDesktop: () => openRemoteDesktopHub(),
}

/** The page's row in Settings › Appearance, as its catalog entry names it. */
export function pageRow(page: SidebarPage): string {
  return `sidebar-${page}`
}

/** Whether the order and hidden pages are as they first come. */
export function isDefaultPages(order: readonly SidebarPage[], hidden: readonly SidebarPage[]) {
  const defaults = SIDEBAR_DISPLAY_PAGES.filter(availablePage)
  return (
    !hidden.some(availablePage) &&
    order.filter(availablePage).every((page, i) => page === defaults[i])
  )
}

function update(patch: SettingsPatch): void {
  useSettingsStore
    .getState()
    .update(patch)
    .catch((e: unknown) => toast(errorMessage(e)))
}

export function hidePage(page: SidebarPage): void {
  const { sidebarHidden } = useSettingsStore.getState().settings.appearance
  if (!sidebarHidden.includes(page))
    update({ appearance: { sidebarHidden: [...sidebarHidden, page] } })
}

/** Opens the sidebar's group in Settings at a page's row, or at the first page's. */
export function customizeSidebar(page?: SidebarPage): void {
  const first = useSettingsStore.getState().settings.appearance.sidebarOrder.find(availablePage)
  openSettingsRow('appearance', null, pageRow(page ?? first ?? SIDEBAR_DISPLAY_PAGES[0]))
}
