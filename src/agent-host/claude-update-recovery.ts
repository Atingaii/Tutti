// Helpers for distinguishing CLI vs SDK update failures, bounded retries on transient install
// faults, safe post-install Claude SDK verification with atomic rollback, and CLI backup restore.

import { lstat, rename, stat } from 'node:fs/promises'
import type { AgentTask, ProgramMethod } from '@shared/agent-host'
import {
  isCachePermissionFailure,
  isTransientNpmFailure,
  removeTree,
  type InstalledAdapter,
} from './adapter-install'
import { loadClaudeSdk } from './claude/driver'
import { t } from './i18n'
import { redactCredentialsInText } from './proxy-resolve'

export { isCachePermissionFailure, isTransientNpmFailure }

/**
 * Structured error thrown inside an update task so `runTask` records the exact layer (`cli`,
 * `sdk`, or `adapter`), command, and method that failed. This lets Retry target only the failed
 * layer (for example retrying only the SDK update when the CLI already updated).
 */
export class AgentUpdateStageError extends Error {
  readonly stage: NonNullable<AgentTask['stage']>
  readonly command?: string
  readonly method?: ProgramMethod | null

  constructor(
    message: string,
    options: {
      stage: NonNullable<AgentTask['stage']>
      command?: string
      method?: ProgramMethod | null
      cause?: unknown
    },
  ) {
    super(message, options.cause !== undefined ? { cause: options.cause } : undefined)
    this.name = 'AgentUpdateStageError'
    this.stage = options.stage
    if (options.command !== undefined) this.command = options.command
    if (options.method !== undefined) this.method = options.method
  }
}

export interface VerifyClaudeSdkOptions {
  installed: InstalledAdapter
  packageName: string
  fallbackVersion: string | null
  load?(entry: string): Promise<unknown>
  remove?(dir: string): Promise<void>
}

/**
 * Verifies a newly installed `@anthropic-ai/claude-agent-sdk` copy by loading its entry module and
 * checking its required exports. On failure, deletes the broken install directory so any prior
 * working SDK remains active, then throws a clear `AgentUpdateStageError` with `stage: 'sdk'`.
 */
export async function verifyInstalledClaudeSdk(options: VerifyClaudeSdkOptions): Promise<void> {
  const { installed, packageName, fallbackVersion } = options
  const load = options.load ?? loadClaudeSdk
  const remove = options.remove ?? removeTree
  try {
    await load(installed.entry)
  } catch (error) {
    const rawReason = error instanceof Error ? error.message : String(error)
    const reason = redactCredentialsInText(rawReason)
    let rolledBack = false
    try {
      await remove(installed.dir)
      rolledBack = true
    } catch {
      // Leave rollback flag false if cleanup fails so the message remains accurate.
    }
    const message =
      rolledBack && fallbackVersion
        ? t('agent.sdkVerifyRolledBack', {
            package: packageName,
            version: installed.version,
            reason,
            fallback: fallbackVersion,
          })
        : t('agent.sdkVerifyFailed', {
            package: packageName,
            version: installed.version,
            reason,
          })
    throw new AgentUpdateStageError(message, { stage: 'sdk', cause: error })
  }
}

export interface PreserveRestoreFs {
  stat(file: string): Promise<{ isFile(): boolean }>
  lstat(file: string): Promise<unknown>
  rename(from: string, to: string): Promise<void>
}

const DEFAULT_RESTORE_FS: PreserveRestoreFs = { stat, lstat, rename }

/**
 * Restores a preserved `.tutti-previous` executable backup when a failed CLI update removed or
 * broke the original entry on disk. Returns true when restoration was performed.
 */
export async function restorePreservedBinary(
  target: string,
  fs: PreserveRestoreFs = DEFAULT_RESTORE_FS,
): Promise<boolean> {
  const backup = `${target}.tutti-previous`
  const backupExists = await fs
    .lstat(backup)
    .then(() => true)
    .catch(() => false)
  if (!backupExists) return false
  const targetHealthy = await fs
    .stat(target)
    .then((info) => info.isFile())
    .catch(() => false)
  if (targetHealthy) return false
  try {
    await fs.rename(backup, target)
    return true
  } catch {
    return false
  }
}

/** Formats a failure message specifically for an SDK update, noting fallback if still installed. */
export function formatSdkUpdateFailure(input: {
  agentName: string
  packageName: string
  fallbackVersion: string | null
  cliUpdatedTo?: string | null
  message: string
}): string {
  const cleanMessage = redactCredentialsInText(input.message)
  if (input.cliUpdatedTo) {
    return input.fallbackVersion
      ? t('agent.cliUpdatedSdkFailedFallback', {
          agent: input.agentName,
          cliVersion: input.cliUpdatedTo,
          package: input.packageName,
          fallback: input.fallbackVersion,
          message: cleanMessage,
        })
      : t('agent.cliUpdatedSdkFailed', {
          agent: input.agentName,
          cliVersion: input.cliUpdatedTo,
          package: input.packageName,
          message: cleanMessage,
        })
  }
  return input.fallbackVersion
    ? t('agent.sdkUpdateFailedFallback', {
        agent: input.agentName,
        package: input.packageName,
        fallback: input.fallbackVersion,
        message: cleanMessage,
      })
    : t('agent.sdkUpdateFailed', {
        agent: input.agentName,
        package: input.packageName,
        message: cleanMessage,
      })
}
