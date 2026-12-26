// The log readers, one per agent that keeps its own usage on disk.

import type { LogReader } from '../model'
import { antigravityReader } from './antigravity'
import { claudeReader } from './claude'
import { codexReader } from './codex'
import { geminiReader } from './gemini'
import { grokReader } from './grok'
import { opencodeReader } from './opencode'
import { piReader } from './pi'
import { sessionReader } from './sessions'

export const LOG_READERS: readonly LogReader[] = [
  claudeReader,
  codexReader,
  geminiReader,
  opencodeReader,
  piReader,
  antigravityReader,
  grokReader,
  sessionReader('zcode'),
  sessionReader('codebuddy'),
  sessionReader('qoder'),
  sessionReader('minimax'),
  sessionReader('deepseek'),
]
