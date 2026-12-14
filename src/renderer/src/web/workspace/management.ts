import { matchLocale } from '@shared/locale'
import en from '@shared/locales/en/web.json'
import zh from '@shared/locales/zh-CN/web.json'
import { workspaceWrite } from './api'

export const language = matchLocale(navigator.languages)
export const copy = (language === 'zh-CN' ? zh : en).workspace.console
export const kinds = ['skill', 'agent-plugin', 'workflow', 'theme', 'agent', 'mcp'] as const
export interface Listing {
  id: string
  name: string
  description: string
  state: 'pending' | 'published' | 'hidden' | 'rejected'
  kind: (typeof kinds)[number]
  url: string
  featured: number
  version: string
}
export async function manage<T>(sessionId: string, body: object): Promise<T> {
  const response = await workspaceWrite('/manage', 'POST', body, sessionId)
  return response.json()
}
