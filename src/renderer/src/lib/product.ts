// The account page loads before the web bridge and the host's settings.
const workspace = typeof __KETTU_WORKSPACE__ !== 'undefined' && __KETTU_WORKSPACE__
export const marketplaceBrowsing = !workspace
export const productName = workspace ? 'Tutti' : 'Kettu'
export const workspaceIcon = workspace ? '/assets/tutti-83b92370.png' : undefined
