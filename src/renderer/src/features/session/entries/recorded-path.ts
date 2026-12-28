import { previousLayerView } from '@shared/layerfs-mount'
import { relativePath } from '@renderer/lib/format'
import { hostPath } from '@renderer/lib/host-paths'

export function earlierView(path: string, projectPath: string) {
  return previousLayerView(path, projectPath ? hostPath(projectPath) : '')
}

export function recordedPath(path: string, projectPath: string): string {
  const root = earlierView(path, projectPath) ?? projectPath
  return root ? relativePath(path, root) : path
}
