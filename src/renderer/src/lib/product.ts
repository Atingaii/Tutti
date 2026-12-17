import desktopIcon from '../../../../build/icon.png'

// The account page loads before the web bridge and the host's settings.
const workspace = typeof __KETTU_WORKSPACE__ !== 'undefined' && __KETTU_WORKSPACE__
export const workspaceMarket = workspace && !globalThis.window?.tutti?.workspaceRequest
export const marketplaceBrowsing = true
export let workspaceMarketAdmin = false
export function authorizeWorkspaceMarket(admin: boolean): void {
  workspaceMarketAdmin = workspaceMarket && admin
}
export const productName = 'Tutti'
export const productIcon = workspace ? '/assets/tutti-83b92370.png' : desktopIcon
