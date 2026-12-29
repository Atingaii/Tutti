// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/agent-host/settings-file.ts
// Claude Code's settings file in an agent's folder: read as a JSON object and written back whole,
// so what a caller does not touch stays as the user left it.

import { randomUUID } from 'node:crypto'
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { mutateFile } from './file-mutations'
import { t } from './i18n'
import { notifyStorageWrite } from './storage'

export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

export async function readSettings(file: string): Promise<Record<string, unknown>> {
  let text: string
  try {
    text = await readFile(file, 'utf8')
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return {}
    throw error
  }
  const normalized = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text
  if (normalized.trim() === '') return {}
  let parsed: unknown
  try {
    parsed = JSON.parse(normalized)
  } catch {
    // Rewriting a file Tutti cannot read would lose what the user wrote in it.
    throw new Error(t('agentConfig.invalidFile', { file, format: 'JSON' }))
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
    throw new Error(t('agentConfig.notJsonObject', { file }))
  }
  return parsed as Record<string, unknown>
}

/** Writes the settings as JSON beside the file and renames it over. */
export async function writeSettings(
  file: string,
  settings: Record<string, unknown>,
): Promise<void> {
  await writeTextAtomic(file, `${JSON.stringify(settings, null, 2)}\n`)
}

/** Writes beside the file and renames it over, so a crash never leaves half a settings file. */
export async function writeTextAtomic(file: string, text: string): Promise<void> {
  return mutateFile(path.resolve(file), process.platform, async () => {
    const temp = `${file}.kettu-${randomUUID()}.tmp`
    try {
      await mkdir(path.dirname(file), { recursive: true })
      await writeFile(temp, text, { mode: 0o600, flag: 'wx' })
      await rename(temp, file)
      notifyStorageWrite(file, true)
    } catch (error) {
      await rm(temp, { force: true }).catch(() => {})
      notifyStorageWrite(file, false, error)
      throw error
    }
  })
}
