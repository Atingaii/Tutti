import desktopIcon from '../../../../build/icon.png'

// The account page loads before the web bridge and the host's settings.
const workspace = typeof __KETTU_WORKSPACE__ !== 'undefined' && __KETTU_WORKSPACE__
export const workspaceMarket = workspace && !globalThis.window?.tutti?.workspaceRequest
// The workspace bootstrap sets this before evaluating the renderer and its static menus.
export let marketplaceBrowsing = false
export function authorizeWorkspaceMarket(admin: boolean): void {
  marketplaceBrowsing = workspaceMarket && admin
}
export const productName = 'Tutti'
export const productIcon = workspace ? '/assets/tutti-83b92370.png' : desktopIcon
