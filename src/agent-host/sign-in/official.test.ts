import { EventEmitter } from 'node:events'
import { PassThrough } from 'node:stream'
import type { ChildProcess } from 'node:child_process'
import { describe, expect, it } from 'vitest'
import { OfficialLogins, parseChallenge, callbackPath } from './official'

const redirect = 'http://127.0.0.1:1457/auth/callback'
const link =
  'https://auth.openai.com/oauth/authorize?state=test-state&redirect_uri=' +
  encodeURIComponent(redirect)
const good = redirect + '?state=test-state&code=a%2Bb'
describe('official account login boundary', () => {
  it('binds the callback to the original challenge, never to a pasted destination', () => {
    expect(callbackPath(link, good)).toBe('/auth/callback?state=test-state&code=a%2Bb')
    for (const value of [
      good.replace('1457', '1455'),
      good.replace('127.0.0.1', 'localhost.evil'),
      good.replace('test-state', 'other'),
      good + '&code=dup',
      good + '&state=dup',
      good.replace('/auth/callback', '/cancel'),
      good + '#extra',
      good.replace('//', '//foo@'),
      good + '&error=denied',
    ]) {
      expect(callbackPath(link, value)).toBeNull()
    }
    expect(callbackPath(link.replace('1457', '9999'), good.replace('1457', '9999'))).toBeNull()
  })
  it('keeps output private and recognizes official browser and device challenges only', () => {
    expect(parseChallenge('codex-browser', 'visit ' + link + '\n')).toEqual({ url: link })
    expect(
      parseChallenge('codex-browser', link.replace('openai.com', 'openai.com.evil')),
    ).toBeNull()
    expect(
      parseChallenge('codex-device', 'https://auth.openai.com/codex/device\n  ABCD-1234\n'),
    ).toEqual({ url: 'https://auth.openai.com/codex/device', userCode: 'ABCD-1234' })
    expect(parseChallenge('claude', 'https://claude.ai/oauth/authorize?client_id=x')).toEqual({
      url: 'https://claude.ai/oauth/authorize?client_id=x',
    })
  })
  it('refuses a second browser flow and cross-port access, and kills only the owner on disconnect', async () => {
    const child = Object.assign(new EventEmitter(), {
      stdin: new PassThrough(),
      stdout: new PassThrough(),
      stderr: new PassThrough(),
      killed: false,
      kill() {
        this.killed = true
      },
    })
    const manager = new OfficialLogins(() => child as unknown as ChildProcess)
    const config = {
      program: 'codex',
      env: { CODEX_HOME: '/isolated' },
      mode: 'codex-browser' as const,
    }
    const next = manager.start('one', 'codex~test', config)
    child.stderr.write(link.slice(0, 42))
    child.stderr.write(link.slice(42) + '\n')
    const flow = await next
    expect(flow.url).toBe(link)
    await expect(manager.start('two', 'codex~work', config)).rejects.toThrow()
    expect(() => manager.read('two', 'codex~test', flow.id)).toThrow()
    expect(() => manager.read('one', 'codex~other', flow.id)).toThrow()
    expect(() => manager.read('one', 'codex~test', 'wrong')).toThrow()
    manager.disconnect('two')
    expect(child.killed).toBe(false)
    manager.disconnect('one')
    expect(child.killed).toBe(true)
    expect(() => manager.read('one', 'codex~test', flow.id)).toThrow()
  })
})

it('passes a Claude code only once via stdin and requires a successful process exit', async () => {
  const child = Object.assign(new EventEmitter(), {
    stdin: new PassThrough(),
    stdout: new PassThrough(),
    stderr: new PassThrough(),
    kill() {
      return true
    },
  })
  const manager = new OfficialLogins((_cmd, args, options) => {
    expect(args).toEqual(['auth', 'login', '--claudeai'])
    expect(options.env?.CLAUDE_CONFIG_DIR).toBe('/test/claude')
    return child as unknown as ChildProcess
  })
  const start = manager.start('browser', 'claude-code~personal', {
    mode: 'claude',
    program: 'claude',
    env: { CLAUDE_CONFIG_DIR: '/test/claude' },
  })
  child.stdout.write('https://claude.ai/oauth/authorize?sample\n')
  const { id } = await start
  const submit = (value: string) => manager.submit('browser', 'claude-code~personal', id, value)
  await expect(submit('code\nsecond')).rejects.toThrow()
  await expect(submit('sample#state')).resolves.toEqual({ id, status: 'verifying' })
  await expect(submit('sample#state')).rejects.toThrow()
  expect(child.stdin.read().toString()).toEqual('sample#state\n')
  child.emit('close', 0)
  expect(manager.read('browser', 'claude-code~personal', id)).toEqual({ id, status: 'complete' })
  manager.disconnect()
})
