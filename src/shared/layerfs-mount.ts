/** A missing path keeps a suspended session from launching in its source repository. */
export interface LayerTerminalRoots {
  root: string
  mounts: Array<{ cwd: string; identity: string }>
  sessions: Array<[string, string | null]>
}

const viewRoot = /^(\/.*?\/layerfs\/views\/)m-[0-9a-f]{32}(?=\/|$)/

/** Display only. A recorded diff can name a retired view. Never use its prefix for I/O. */
export function previousLayerView(path: string, active: string): string | undefined {
  if (!path.startsWith('/') || !path.includes('/layerfs/views/m-')) return
  const match = viewRoot.exec(path)
  if (!match || active === match[0]) return
  if (!active) return match[0]
  const current = viewRoot.exec(active)
  return current && current[0] === active && current[1] === match[1] ? match[0] : undefined
}

/** A handle can survive in the registry after the kernel lost the actual mount. */
export function mountIdentity(table: string, folder: string, uid: number): string | null {
  let identity: string | null = null
  for (const line of table.split('\n')) {
    const [left, right] = line.split(' - ')
    if (!right) continue
    const [mount, , device, root, target, options] = left.split(' ')
    if (
      !target ||
      target.replace(/\\([0-7]{3})/g, (_, n: string) => String.fromCharCode(parseInt(n, 8))) !==
        folder
    )
      continue
    const [type, source, flags] = right.split(' ')
    const features = flags?.split(',') ?? []
    if (
      identity ||
      root !== '/' ||
      !/^\d+$/.test(mount) ||
      !/^\d+:\d+$/.test(device) ||
      !(type === 'fuse.layerfs' || (type === 'fuse' && source === 'layerfs')) ||
      !features.includes('user_id=' + uid) ||
      features.includes('allow_other') ||
      !options?.split(',').includes('rw')
    )
      return null
    identity = mount + ':' + device
  }
  return identity
}
