import type { LayerReason } from './layerfs'
import {
  resolveNewSessionWorkspace,
  type ResolveNewSessionWorkspaceInput,
  type WorkspaceWhere,
} from './worktree-workspace'

export type SessionWorkspaceWhere = WorkspaceWhere | 'layerfs'
export interface SessionTargetInput extends Omit<
  ResolveNewSessionWorkspaceInput,
  'manualSelection' | 'rememberedChoice'
> {
  ordinary: boolean
  manualSelection?: SessionWorkspaceWhere | null
  rememberedChoice?: SessionWorkspaceWhere | null
  layerfs: LayerReason | 'ready'
}

export type SessionTarget = { where: WorkspaceWhere } | { where: 'layerfs'; blocked?: LayerReason }

/** An unavailable LayerFS selection remains visible until the user changes it. */
export function resolveSessionTarget(input: SessionTargetInput): SessionTarget {
  const { ordinary, manualSelection, rememberedChoice, projectOverride, globalPolicy, layerfs } =
    input
  const inherited = !projectOverride || projectOverride === 'inherit'
  const intended =
    manualSelection ??
    (!inherited ? projectOverride : globalPolicy === 'remember' ? rememberedChoice : globalPolicy)
  if (ordinary && intended === 'layerfs') {
    return layerfs === 'ready' ? { where: 'layerfs' } : { where: 'layerfs', blocked: layerfs }
  }
  return {
    where: resolveNewSessionWorkspace({
      ...input,
      manualSelection: manualSelection === 'layerfs' ? null : manualSelection,
      rememberedChoice: rememberedChoice === 'layerfs' ? null : rememberedChoice,
    }),
  }
}
