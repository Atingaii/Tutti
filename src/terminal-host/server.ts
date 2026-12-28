import { withOperation } from '@shared/log/process-log'
import { logRequest } from '@shared/log/requests'
import type { PortChannel } from '@shared/port-channel'
import type { FromPort, PortError, ToPort } from '@shared/port-rpc'
import type { PortDevice } from '@shared/remote/device'
import type { TerminalEvent, TerminalMethod } from '@shared/terminal-host'
import { TerminalError } from './terminals'
import { ValidationError, validators } from './validate'

type Port = PortChannel<FromPort<TerminalEvent>>

export type Handlers = {
  [M in TerminalMethod]: (port: string, params: ReturnType<(typeof validators)[M]>) => unknown
}

/**
 * 终端宿主的端口服务端：统一处理本机窗口与已配对设备的请求校验、分发与事件广播。
 */
export class PortServer {
  private readonly ports = new Map<string, Port>()
  /** 记录已配对设备的端口映射 */
  private readonly devices = new Map<string, PortDevice>()
  private nextPort = 1

  constructor(
    private readonly handlers: Handlers,
    private readonly onClose: (port: string) => void,
    private readonly warn: (message: string) => void,
    private readonly managed?: (id?: string, path?: string, sessionId?: string | null) => boolean,
  ) {}

  /** Serves a window's port, or a paired device's when `device` names it. */
  attach(port: Port, windowId: number, device: PortDevice | null = null): void {
    const id = `${windowId}:${this.nextPort++}`
    this.ports.set(id, port)
    if (device) this.devices.set(id, device)
    port.onMessage((data) => void this.receive(id, port, data))
    port.onClose(() => this.closed(id))
  }

  isDevice(portId: string): boolean {
    return this.devices.has(portId)
  }

  private legacy(device?: PortDevice) {
    return device && (!device.layerfsV1 || device.workspaceHostId)
  }

  send(portId: string, event: TerminalEvent): void {
    this.post(this.ports.get(portId), { type: 'event', event })
  }

  broadcast(event: TerminalEvent): void {
    for (const [id, port] of this.ports) {
      if (
        this.legacy(this.devices.get(id)) &&
        this.managed?.(
          'info' in event ? event.info.id : event.id,
          'info' in event ? event.info.projectPath : undefined,
        )
      )
        continue
      this.post(port, { type: 'event', event })
    }
  }

  closeAll(): void {
    for (const port of this.ports.values()) port.close()
    this.ports.clear()
    this.devices.clear()
  }

  private async receive(portId: string, port: Port, data: unknown): Promise<void> {
    const message = data as ToPort
    if (typeof message !== 'object' || message === null) {
      this.warn('Ignored a malformed message')
      return
    }
    const isNotify = message.type === 'notify'
    if (!isNotify && (message.type !== 'request' || !Number.isSafeInteger(message.id))) {
      this.warn('Ignored a malformed message')
      return
    }
    const device = this.devices.get(portId)
    const method = message.method as TerminalMethod
    if (typeof method !== 'string' || !Object.hasOwn(validators, method)) {
      if (!isNotify) {
        this.reply(port, message.id, {
          code: 'unknown_method',
          message: `Unknown method "${String(method)}"`,
        })
      }
      return
    }
    try {
      const params = validators[method](message.params)
      const legacy = this.legacy(device)
      if (
        legacy &&
        this.managed?.(
          'id' in params ? params.id : undefined,
          'projectPath' in params ? params.projectPath : undefined,
          'sessionId' in params && typeof params.sessionId === 'string'
            ? params.sessionId
            : undefined,
        )
      )
        throw new TerminalError('restricted', 'Unsupported workspace')
      logRequest(method, params, device?.id ?? null)
      const handler = this.handlers[method] as (port: string, params: unknown) => unknown
      if (isNotify) {
        await handler(portId, params)
        return
      }
      const result = await withOperation(`${portId}.${message.id}`, () => handler(portId, params))
      this.post(port, {
        type: 'response',
        id: message.id,
        result:
          legacy && Array.isArray(result)
            ? result.filter((info) => !this.managed?.(info.id, info.projectPath))
            : (result ?? null),
      })
    } catch (error) {
      if (isNotify) {
        // One-way calls (such as input to an already-exited terminal) drop failures quietly.
        return
      }
      this.reply(port, message.id, toPortError(error))
    }
  }

  private closed(id: string): void {
    if (!this.ports.delete(id)) return
    this.devices.delete(id)
    this.onClose(id)
  }

  private reply(port: Port, id: number, error: PortError): void {
    this.post(port, { type: 'error', id, error })
  }

  private post(port: Port | undefined, message: FromPort<TerminalEvent>): void {
    port?.send(message)
  }
}

function toPortError(error: unknown): PortError {
  if (error instanceof ValidationError) return { code: 'invalid_params', message: error.message }
  if (error instanceof TerminalError) return { code: error.code, message: error.message }
  return { code: 'internal', message: error instanceof Error ? error.message : String(error) }
}
