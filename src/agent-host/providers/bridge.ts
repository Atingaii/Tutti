import type { ApiSample } from '@shared/usage'
import { randomBytes } from 'node:crypto'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { once } from 'node:events'
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http'
import type { ConfigOption } from '@shared/thread'
import type { ProviderProtocol } from '@shared/providers'
import { readLimited } from '../registry'
import { inferenceEndpointUrl } from './probe'
import { decode, row, translateRequest, WireReply, type ClientProtocol } from './wire'

interface Route {
  agentId: string
  providerId: string
  from: ClientProtocol
  to: ProviderProtocol
  url: string
  headers: Record<string, string>
  fetch: typeof fetch
}

interface DirectRoute extends Omit<Route, 'from' | 'to'> {
  model: string
  protocol?: 'chat' | 'responses'
  effort?: ConfigOption
}
const limit = 32 * 1024 * 1024
const token = () => randomBytes(32).toString('hex')

async function* events(response: Response) {
  if (!response.body) throw new Error('Missing response')
  const reader = response.body.getReader()
  const decoder = new TextDecoder()
  let buffer = ''
  let size = 0
  try {
    for (;;) {
      const { done, value } = await reader.read()
      size += value?.byteLength ?? 0
      if (size > limit) throw new Error('Response too large')
      buffer += decoder.decode(value, { stream: !done })
      const frames = buffer.split(/\r?\n\r?\n/)
      buffer = done ? '' : frames.pop()!
      for (const frame of frames) {
        const data = frame
          .split(/\r?\n/)
          .filter((line) => line.startsWith('data:'))
          .map((line) => line.slice(5).trimStart())
          .join('\n')
        if (data === '[DONE]') return
        if (data) yield row(JSON.parse(data))
      }
      if (done) break
    }
  } finally {
    await reader.cancel().catch(() => {})
  }
}

function fail(res: ServerResponse, status: number): void {
  if (res.headersSent) {
    res.destroy()
    return
  }
  res.writeHead(status, { 'content-type': 'application/json' })
  res.end(
    JSON.stringify({
      type: 'error',
      error: { type: 'api_error', message: 'Provider request failed (HTTP ' + status + ')' },
    }),
  )
}

// Each random capability identifies one fixed upstream. No proxy URL, upstream key or
// forwarded headers ever come from a client request.
export class ProviderBridge {
  private readonly samples: ApiSample[] = []
  health() {
    return this.samples.slice()
  }
  clearHealth() {
    this.samples.length = 0
  }

  // Inspect a bounded prefix, without buffering the stream for a second consumer.
  // Never keep a prompt, URL, header value, response text or exception message.
  private observe(
    req: IncomingMessage,
    res: ServerResponse,
    route: Pick<Route, 'providerId' | 'agentId' | 'fetch'>,
    model: string,
  ) {
    const count = req.headers['x-stainless-retry-count'] ?? req.headers['x-retry-count']
    const sample: ApiSample = {
      at: Date.now(),
      providerId: route.providerId,
      agentId: route.agentId,
      model: model.slice(0, 160),
      returned: null,
      firstMs: null,
      duration: 0,
      status: 0,
      retry: typeof count === 'string' && /^\d+$/.test(count) ? Number(count) > 0 : null,
    }
    const start = performance.now()
    const elapsed = () => Math.round(performance.now() - start)
    let finished = false
    const done = (status: number) => {
      if (finished) return
      finished = true
      sample.status = status
      sample.duration = elapsed()
      this.samples.push(sample)
      if (this.samples.length > 256) this.samples.shift()
    }
    res.once('finish', () => done(res.statusCode))
    res.once('close', () => done(0))
    let buffer = ''
    let remaining = 65536
    const inspect = (line: string, stream: boolean) => {
      try {
        const x = JSON.parse(line) as {
          model?: string
          response?: { model?: string }
          message?: { model?: string }
          modelVersion?: string
          choices?: {
            delta?: { content?: string; reasoning_content?: string; tool_calls?: unknown[] }
          }[]
          delta?: unknown
          type?: string
        }
        const m = x.model ?? x.response?.model ?? x.message?.model ?? x.modelVersion
        if (typeof m === 'string' && /^[a-zA-Z0-9._/:@+-]{1,160}$/.test(m) && !/^sk-/i.test(m))
          sample.returned = m
        const delta = x.choices?.[0]?.delta
        if (
          stream &&
          sample.firstMs === null &&
          (delta?.content ||
            delta?.reasoning_content ||
            delta?.tool_calls?.length ||
            (x.type?.endsWith('.delta') && x.delta) ||
            x.type === 'content_block_delta')
        )
          sample.firstMs = elapsed()
      } catch {
        /* Ignore incomplete frames and non-JSON streams. */
      }
    }
    return async (url: string, init: RequestInit) => {
      let response: Response
      try {
        response = await route.fetch(url, init)
      } catch (err) {
        const cause = err instanceof Error ? err.cause : undefined
        done(
          err instanceof Error &&
            (err.name === 'TimeoutError' ||
              (cause instanceof Error && cause.name.includes('Timeout')))
            ? 408
            : 0,
        )
        throw err
      }
      if (!response.ok || !response.body) return response
      const stream = response.headers.get('content-type')?.includes('text/event-stream') === true
      const decoder = new TextDecoder()
      const body = response.body.pipeThrough(
        new TransformStream<Uint8Array, Uint8Array>({
          transform(bytes, controller) {
            if (remaining > 0 && (sample.firstMs === null || !sample.returned)) {
              buffer += decoder.decode(bytes.subarray(0, remaining), { stream: true })
              remaining -= bytes.length
              if (stream) {
                const lines = buffer.split('\n')
                buffer = lines.pop() ?? ''
                for (const line of lines) if (line.startsWith('data:')) inspect(line.slice(5), true)
              }
              if (remaining <= 0) buffer = ''
            }
            controller.enqueue(bytes)
          },
          flush() {
            if (!stream && buffer) inspect(buffer + decoder.decode(), false)
          },
        }),
      )
      return new Response(body, { status: response.status, headers: response.headers })
    }
  }

  private readonly directRoutes = new Map<string, DirectRoute>()
  private readonly routes = new Map<string, Route & { signatures: Map<string, string> }>()
  private readonly server = createServer((req, res) => {
    void this.handle(req, res).catch(() => fail(res, 502))
  })
  private listening?: Promise<void>

  // ACP clients only receive a short-lived local capability. Bind both model and destination here.
  async direct(route: DirectRoute) {
    this.listening ??= this.listen().catch((error) => {
      this.listening = undefined
      throw error
    })
    await this.listening
    const addr = this.server.address()
    if (!addr || typeof addr === 'string') throw new Error('No local provider endpoint')
    const apiKey = token()
    this.directRoutes.set(apiKey, route)
    return {
      apiKey,
      baseUrl: 'http://127.0.0.1:' + addr.port + '/v1',
      release: () => {
        this.directRoutes.delete(apiKey)
      },
    }
  }

  async route(route: Route): Promise<{ baseUrl: string; apiKey: string }> {
    this.listening ??= this.listen().catch((error) => {
      this.listening = undefined
      throw error
    })
    await this.listening
    const addr = this.server.address()
    if (!addr || typeof addr === 'string') throw new Error('No local provider endpoint')
    const baseUrl =
      'http://127.0.0.1:' +
      addr.port +
      (route.from === 'responses' ? '/v1' : route.from === 'gemini' ? '/v1beta' : '')
    let apiKey = token()
    for (const [key, existing] of this.routes) {
      if (
        existing.agentId === route.agentId &&
        existing.providerId === route.providerId &&
        existing.from === route.from
      ) {
        if (
          existing.to === route.to &&
          existing.url === route.url &&
          JSON.stringify(existing.headers) === JSON.stringify(route.headers)
        )
          apiKey = key
        else this.routes.delete(key)
      }
    }
    this.routes.set(apiKey, {
      ...route,
      signatures: this.routes.get(apiKey)?.signatures ?? new Map(),
    })
    return { apiKey, baseUrl }
  }

  private async listen(): Promise<void> {
    this.server.listen(0, '127.0.0.1')
    await once(this.server, 'listening')
    this.server.unref()
  }
  revoke(providerId?: string, agentId?: string): void {
    for (const [key, route] of this.directRoutes) {
      if (
        (!providerId || route.providerId === providerId) &&
        (!agentId || route.agentId === agentId)
      )
        this.directRoutes.delete(key)
    }
    for (const [key, route] of this.routes) {
      if (
        (!providerId || route.providerId === providerId) &&
        (!agentId || route.agentId === agentId)
      )
        this.routes.delete(key)
    }
  }
  dispose(): void {
    this.routes.clear()
    this.directRoutes.clear()
    this.server.close()
    this.server.closeAllConnections()
  }
  private async handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const auth = req.headers.authorization
    const google = req.headers['x-goog-api-key']
    const route = auth?.startsWith('Bearer ')
      ? this.routes.get(auth.slice(7))
      : typeof google === 'string'
        ? this.routes.get(google)
        : null
    const addr = this.server.address()
    const direct = auth?.startsWith('Bearer ') ? this.directRoutes.get(auth.slice(7)) : undefined
    if (
      direct &&
      google === undefined &&
      req.headers.origin === undefined &&
      addr &&
      typeof addr !== 'string' &&
      req.headers.host === '127.0.0.1:' + addr.port
    ) {
      const responses = direct.protocol === 'responses'
      if (
        req.method !== 'POST' ||
        req.url !== (responses ? '/v1/responses' : '/v1/chat/completions')
      )
        return fail(res, 404)
      const abort = new AbortController()
      res.once('close', () => abort.abort())
      const signal = AbortSignal.any([abort.signal, AbortSignal.timeout(15 * 60 * 1000)])
      const chunks: Buffer[] = []
      let size = 0
      for await (const chunk of req as AsyncIterable<Buffer>) {
        size += chunk.length
        if (size > limit) return fail(res, 413)
        chunks.push(chunk)
      }
      let input
      try {
        input = row(JSON.parse(Buffer.concat(chunks).toString('utf8')))
      } catch {
        return fail(res, 400)
      }
      if (
        responses
          ? !Array.isArray(input.input) && typeof input.input !== 'string'
          : !Array.isArray(input.messages)
      )
        return fail(res, 400)
      if (this.directRoutes.get(auth!.slice(7)) !== direct) return fail(res, 403)
      input.model = direct.model
      const level = direct.effort?.value
      if (
        typeof level === 'string' &&
        direct.effort?.choices?.some((choice) => choice.value === level)
      ) {
        if (responses) {
          const existing =
            input.reasoning &&
            typeof input.reasoning === 'object' &&
            !Array.isArray(input.reasoning)
              ? input.reasoning
              : {}
          input.reasoning = { ...existing, effort: level }
        } else input.reasoning_effort = level
      }
      const response = await this.observe(
        req,
        res,
        direct,
        direct.model,
      )(direct.url, {
        method: 'POST',
        redirect: 'error',
        headers: { ...direct.headers, 'content-type': 'application/json' },
        body: JSON.stringify(input),
        signal,
      })
      if (!response.ok || !response.body) {
        await response.body?.cancel()
        return fail(res, response.status >= 400 ? response.status : 502)
      }
      res.setHeader(
        'content-type',
        response.headers.get('content-type')?.includes('text/event-stream')
          ? 'text/event-stream'
          : 'application/json',
      )
      res.setHeader('cache-control', 'no-store')
      await pipeline(Readable.fromWeb(response.body), res, { signal })
      return
    }
    if (
      !route ||
      (google !== undefined && (route.from !== 'gemini' || auth !== undefined)) ||
      req.headers.origin !== undefined ||
      !addr ||
      typeof addr === 'string' ||
      req.headers.host !== '127.0.0.1:' + addr.port
    )
      return fail(res, 403)
    const path = route.from === 'anthropic' ? '/v1/messages' : '/v1/responses'
    const received = req.url?.split('?')[0] ?? ''
    const generation =
      route.from === 'gemini'
        ? /^\/v1beta\/models\/([^:?#]+):(streamGenerateContent|generateContent)$/.exec(received)
        : null
    if (req.method !== 'POST' || (route.from === 'gemini' ? !generation : received !== path))
      return fail(res, 404)
    const abort = new AbortController()
    res.once('close', () => abort.abort())
    const signal = AbortSignal.any([abort.signal, AbortSignal.timeout(15 * 60 * 1000)])
    const chunks: Buffer[] = []
    let size = 0
    for await (const chunk of req as AsyncIterable<Buffer>) {
      size += chunk.length
      if (size > limit) return fail(res, 413)
      chunks.push(chunk)
    }
    let request
    try {
      const input = row(JSON.parse(Buffer.concat(chunks).toString('utf8')))
      if (generation) {
        input.model = decodeURIComponent(generation[1]!)
        input.stream = generation[2] === 'streamGenerateContent'
      }
      request = translateRequest(input, route.from, route.to, route.signatures)
    } catch {
      return fail(res, 400)
    }
    const url =
      route.to === 'gemini'
        ? inferenceEndpointUrl(route.url, route.to, request.model).replace(
            /:generateContent$/,
            request.stream ? ':streamGenerateContent?alt=sse' : ':generateContent',
          )
        : route.url
    const upstream = await this.observe(
      req,
      res,
      route,
      request.model,
    )(url, {
      method: 'POST',
      headers: { ...route.headers, 'content-type': 'application/json' },
      redirect: 'error',
      body: JSON.stringify(request.body),
      signal,
    })
    if (!upstream.ok) {
      await upstream.body?.cancel()
      return fail(res, upstream.status >= 400 ? upstream.status : 502)
    }
    res.setHeader('content-type', request.stream ? 'text/event-stream' : 'application/json')
    res.setHeader('cache-control', 'no-store')
    const reply = new WireReply(route.from, request, token().slice(0, 24), (frame) =>
      res.write(frame),
    )
    if (upstream.headers.get('content-type')?.includes('text/event-stream')) {
      for await (const event of events(upstream)) {
        for (const part of decode(event, route.to, true, route.signatures)) reply.add(part)
        if (res.writableNeedDrain) await once(res, 'drain', { signal })
      }
    } else {
      const payload = await readLimited(upstream, limit)
      if (!payload) return fail(res, 502)
      for (const part of decode(row(JSON.parse(payload)), route.to, false, route.signatures))
        reply.add(part)
    }
    const result = reply.finish()
    res.end(request.stream ? undefined : JSON.stringify(result))
  }
}
