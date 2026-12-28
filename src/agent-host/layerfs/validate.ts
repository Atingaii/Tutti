import type { LayerContract, LayerStart } from '@shared/layerfs'
import { invalidParams } from '../errors'
import { isCommit, isOid, isRow, layerId } from './failure'
import { privatePath, safeRelative } from './paths'

type Fields = Record<string, unknown>
function check(value: unknown): asserts value {
  if (!value) throw invalidParams('Invalid LayerFS request')
}
function read(input: unknown, allowed: string) {
  check(isRow(input) && Object.keys(input).every((k) => allowed.split(' ').includes(k)))
  return input
}
function string(value: unknown) {
  check(
    typeof value === 'string' &&
      value.length > 0 &&
      value.length <= 256 &&
      !/[\p{Cc}\p{Cf}]/u.test(value),
  )
  return value
}
function uuid(value: unknown) {
  check(layerId(value))
  return value
}
function commit(value: unknown) {
  check(isCommit(value))
  return value
}
function generation(value: unknown) {
  check(typeof value === 'number' && Number.isSafeInteger(value) && value >= 1)
  return value
}
function flag(value: unknown) {
  check(typeof value === 'boolean')
  return value
}
function path(value: unknown) {
  check(typeof value === 'string')
  const name = value.replace(/\/$/, '')
  check(safeRelative(name) && !privatePath(name) && !/[?*[\]{}]/.test(name))
  return name
}
function paths(value: unknown, allowEmpty = false) {
  check(Array.isArray(value) && (allowEmpty || value.length > 0) && value.length <= 24)
  return [...new Set(value.map(path))]
}
function readSession(p: unknown) {
  return { sessionId: string(read(p, 'sessionId').sessionId) }
}
function intent(p: unknown) {
  return { intentId: uuid(read(p, 'intentId').intentId) }
}
function mutate(o: Fields) {
  return {
    sessionId: uuid(o.sessionId),
    generation: generation(o.generation),
    operationId: uuid(o.operationId),
  }
}
const mutation = 'sessionId generation operationId'
const start =
  'agentId projectPath requestId intentId baseOid baseBranch options provider prompt role language'
function baseBranch(o: Fields) {
  if (o.baseBranch === undefined) return {}
  const value = string(o.baseBranch)
  check(
    !value.startsWith('-') &&
      !value.includes('@{') &&
      !value.includes('..') &&
      !value.includes(':'),
  )
  return { baseBranch: value }
}
type Validators = { [M in keyof LayerContract]: (params: unknown) => LayerContract[M]['params'] }
export function layerValidators(
  project: (o: Fields) => string,
  launch: (
    o: Fields,
  ) => Pick<
    LayerStart,
    'agentId' | 'requestId' | 'options' | 'provider' | 'prompt' | 'role' | 'language'
  >,
): Validators {
  const create = (o: Fields): LayerStart => {
    check(isOid(o.baseOid))
    return {
      ...launch(o),
      projectPath: project(o),
      baseOid: o.baseOid,
      ...baseBranch(o),
      intentId: uuid(o.intentId),
    }
  }
  return {
    'sessions.createLayerfs': (p) => create(read(p, start)),
    'layerfs.fork': (p) => {
      const o = read(p, start + ' sessionId checkpoint grantId')
      return {
        ...create(o),
        sessionId: uuid(o.sessionId),
        checkpoint: commit(o.checkpoint),
        ...(o.grantId === undefined ? {} : { grantId: uuid(o.grantId) }),
      }
    },
    'layerfs.capabilities': (p) => {
      const o = read(p, 'protocol verify projectPath baseBranch')
      check(o.protocol === 1)
      return {
        protocol: 1,
        ...(o.verify === undefined ? {} : { verify: flag(o.verify) }),
        ...(o.projectPath === undefined ? {} : { projectPath: project(o) }),
        ...baseBranch(o),
      }
    },
    'layerfs.status': readSession,
    'layerfs.access': readSession,
    'layerfs.operation': intent,
    'layerfs.cancel': intent,
    'layerfs.history': (p) => {
      const o = read(p, 'sessionId before')
      return {
        sessionId: uuid(o.sessionId),
        ...(o.before === undefined ? {} : { before: commit(o.before) }),
      }
    },
    'layerfs.save': (p) => {
      const o = read(p, mutation + ' expectedCommit')
      return { ...mutate(o), expectedCommit: commit(o.expectedCommit) }
    },
    'layerfs.reviewDispatch': (p) => mutate(read(p, mutation)),
    'layerfs.autoSave': (p) => {
      const o = read(p, mutation + ' enabled')
      return { ...mutate(o), enabled: flag(o.enabled) }
    },
    'layerfs.suspend': (p) => mutate(read(p, mutation)),
    'layerfs.resume': (p) => mutate(read(p, mutation)),
    'layerfs.previewDelivery': (p) => {
      const o = read(p, 'sessionId generation')
      return { sessionId: uuid(o.sessionId), generation: generation(o.generation) }
    },
    'layerfs.deliver': (p) => {
      const o = read(p, mutation + ' token')
      return { ...mutate(o), token: uuid(o.token) }
    },
    'layerfs.share': (p) => {
      if (isRow(p) && p.revoke !== undefined) {
        const o = read(p, 'sessionId revoke')
        return { sessionId: uuid(o.sessionId), revoke: uuid(o.revoke) }
      }
      const o = read(p, 'sessionId target requestId paths details fork durationMs history')
      const durationMs = generation(o.durationMs)
      check(durationMs >= 60_000 && durationMs <= 30 * 86400_000)
      const requestId = o.requestId === undefined ? undefined : string(o.requestId)
      check(!requestId || (!o.fork && !o.details))
      return {
        sessionId: uuid(o.sessionId),
        target: string(o.target),
        paths: paths(o.paths),
        details: flag(o.details),
        fork: flag(o.fork),
        durationMs,
        history: flag(o.history),
        ...(requestId ? { requestId } : {}),
      }
    },
    'layerfs.query': (p) => {
      const o = read(p, 'sessionId paths grantId cursor unread')
      return {
        sessionId: string(o.sessionId),
        ...(o.paths === undefined ? {} : { paths: paths(o.paths) }),
        ...(o.grantId === undefined ? {} : { grantId: uuid(o.grantId) }),
        ...(o.cursor === undefined ? {} : { cursor: uuid(o.cursor) }),
        ...(o.unread === undefined ? {} : { unread: flag(o.unread) }),
      }
    },
    'layerfs.subscribe': (p) => {
      const o = read(p, 'sessionId paths grantId')
      return { sessionId: uuid(o.sessionId), grantId: uuid(o.grantId), paths: paths(o.paths, true) }
    },
    'layerfs.ack': (p) => {
      const o = read(p, 'sessionId watermark')
      return { sessionId: uuid(o.sessionId), watermark: uuid(o.watermark) }
    },
    'layerfs.compare': (p) => {
      const o = read(p, 'sessionId grantId eventId')
      const eventId = string(o.eventId)
      check(/^[0-9a-f]{64}$/.test(eventId))
      return { sessionId: uuid(o.sessionId), grantId: uuid(o.grantId), eventId }
    },
    'layerfs.file': (p) => {
      const o = read(p, 'sessionId grantId eventId path')
      const eventId = string(o.eventId)
      check(/^[0-9a-f]{64}$/.test(eventId))
      return { sessionId: uuid(o.sessionId), grantId: uuid(o.grantId), eventId, path: path(o.path) }
    },
  }
}
