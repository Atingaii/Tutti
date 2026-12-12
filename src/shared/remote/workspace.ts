export interface WorkspaceBinding {
  origin: string
  accountId: string
  familyId: string
  relayId: string
}

export const TUTTI_ORIGIN = 'https://tutti.sparkon.cn'
export const WORKSPACE_RELAY_PATH = '/workspace/relay'

export function workspaceRelayAddress(origin: string, target: string): string {
  const url = new URL(target)
  if (url.origin.replace(/^ws/, 'http') !== origin) {
    throw new Error('The workspace relay must use the account origin')
  }
  url.pathname = WORKSPACE_RELAY_PATH + url.pathname
  return url.href
}
