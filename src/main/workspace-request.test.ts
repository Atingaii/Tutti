import { describe, expect, it } from 'vitest'
import { validateWorkspaceRequest } from './workspace-request'

describe('desktop workspace IPC', () => {
  const request = { method: 'POST', path: '/relay-token', sessionId: 'device', body: {} }
  it('only accepts a fixed provider and never a renderer-supplied authorization URL', () => {
    const connect = { method: 'POST', path: '/oauth/connect', body: { provider: 'github' } }
    expect(validateWorkspaceRequest(connect)).toEqual(connect)
    expect(() => validateWorkspaceRequest(connect, false)).toThrow(/disabled/)
    const profile = { ...request, path: '/profile', body: { name: 'Alice', avatarUrl: null } }
    expect(validateWorkspaceRequest(profile)).toEqual(profile)
    expect(() => validateWorkspaceRequest(profile, false)).toThrow(/disabled/)
    for (const body of [
      { provider: 'unknown' },
      { provider: 'google', url: 'https://example.org/' },
      { provider: 'github', ticket: 'fake' },
    ]) {
      expect(() => validateWorkspaceRequest({ ...connect, body })).toThrow()
    }
    expect(() => validateWorkspaceRequest({ ...connect, path: '/oauth/finish' })).toThrow()
    expect(() => validateWorkspaceRequest({ ...connect, sessionId: 'device' })).toThrow()
  })
  it('only allows session revocation when Tutti cloud is off', () => {
    const logout = { ...request, path: '/logout' }
    expect(validateWorkspaceRequest(logout, false)).toEqual(logout)
    expect(() => validateWorkspaceRequest({ ...logout, sessionId: undefined }, false)).toThrow()
    for (const input of [
      request,
      { method: 'GET', path: '' },
      { method: 'POST', path: '/login', body: { identifier: 'test', password: 'abc' } },
    ])
      expect(() => validateWorkspaceRequest(input, false)).toThrow()
  })

  it('only permits workspace actions and binds writes to a session', () => {
    expect(validateWorkspaceRequest(request)).toEqual(request)
    for (const patch of [
      { method: 'GET' },
      { sessionId: undefined },
      { sessionId: 'abc\r\nCookie: test' },
      { path: '//other.example' },
      { path: '/relay-token?redirect=other' },
      { path: '/machines/../logout', method: 'DELETE' },
      { path: '/machines/%2f', method: 'DELETE' },
      { path: '/machines/123/extra', method: 'DELETE' },
      { path: '/register' },
      { body: { url: 'https://other.example' } },
      { body: { password: ['wrong type'] } },
      { body: { identifier: 'a'.repeat(64000) } },
    ])
      expect(() => validateWorkspaceRequest({ ...request, ...patch })).toThrow()
  })

  it('keeps credentials and account actions separate', () => {
    const login = { path: '/login', method: 'POST', body: { identifier: 'test', password: 'abc' } }
    expect(validateWorkspaceRequest(login)).toEqual(login)
    expect(() => validateWorkspaceRequest({ ...login, sessionId: 'stale' })).toThrow()
    expect(() => validateWorkspaceRequest({ ...request, body: login.body })).toThrow()
    expect(() =>
      validateWorkspaceRequest({ ...login, body: { ...login.body, password: 12 } }),
    ).toThrow()
  })
  it('keeps paths, secrets and unbound writes out of account preferences', () => {
    const save = {
      ...request,
      path: '/preferences',
      method: 'PUT',
      body: { fontSize: 14, indicators: ['quota'] },
    }
    expect(validateWorkspaceRequest(save)).toEqual(save)
    expect(() => validateWorkspaceRequest({ ...save, sessionId: undefined })).toThrow()
    for (const body of [
      {},
      { fontSize: 20 },
      { shellPath: '/bin/sh' },
      { apiKey: 'secret' },
      { indicators: ['context', 'context'] },
      { memoryEnabled: 'false' },
    ]) {
      expect(() => validateWorkspaceRequest({ ...save, body })).toThrow()
    }
  })
})

it('permits a roster latency check without accepting a renderer target', () => {
  const check = { method: 'GET', path: '/route-latency' }
  expect(validateWorkspaceRequest(check)).toEqual(check)
  expect(() => validateWorkspaceRequest({ ...check, body: { url: 'http://localhost/' } })).toThrow()
  expect(() => validateWorkspaceRequest({ ...check, path: check.path + '?url=other' })).toThrow()
  expect(() => validateWorkspaceRequest(check, false)).toThrow()
})
