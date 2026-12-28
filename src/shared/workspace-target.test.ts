import { describe, expect, it } from 'vitest'
import { resolveSessionTarget } from './workspace-target'
import { resolveNewSessionWorkspace, shouldRememberWorkspaceChoice } from './worktree-workspace'

describe('new ordinary session workspace policy', () => {
  it('keeps the resolved intent when the selected host or repository is unavailable', () => {
    const input = {
      ordinary: true,
      eligible: true,
      globalPolicy: 'local',
      projectOverride: 'layerfs',
      layerfs: 'unverified',
    } as const
    expect(resolveSessionTarget(input)).toEqual({ where: 'layerfs', blocked: 'unverified' })
    expect(resolveSessionTarget({ ...input, layerfs: 'ready' })).toEqual({ where: 'layerfs' })
    expect(resolveSessionTarget({ ...input, manualSelection: 'worktree' })).toEqual({
      where: 'worktree',
    })
    expect(resolveSessionTarget({ ...input, manualSelection: 'local' })).toEqual({ where: 'local' })
    expect(resolveSessionTarget({ ...input, eligible: false, layerfs: 'repository' })).toEqual({
      where: 'layerfs',
      blocked: 'repository',
    })
    expect(shouldRememberWorkspaceChoice({ ...input, globalPolicy: 'remember' })).toBe(false)
  })
  it('uses remembered targets only under an inherited remember policy', () => {
    const input = {
      ordinary: true,
      eligible: true,
      rememberedChoice: 'layerfs',
      globalPolicy: 'remember',
      projectOverride: 'inherit',
      layerfs: 'ready',
    } as const
    expect(resolveSessionTarget(input)).toEqual({ where: 'layerfs' })
    expect(resolveSessionTarget({ ...input, globalPolicy: 'local' })).toEqual({ where: 'local' })
    expect(resolveSessionTarget({ ...input, projectOverride: 'worktree' })).toEqual({
      where: 'worktree',
    })
    expect(resolveSessionTarget({ ...input, rememberedChoice: null })).toEqual({ where: 'local' })
    expect(resolveSessionTarget({ ...input, ordinary: false })).toEqual({ where: 'local' })
    expect(resolveNewSessionWorkspace({ eligible: true, globalPolicy: 'layerfs' })).toBe('local')
  })
})
