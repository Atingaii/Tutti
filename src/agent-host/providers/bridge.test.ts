import { describe, expect, it } from 'vitest'
import { checkHarnessProviderCompatibility as choose } from '@shared/agent-providers'
import { testProviderConnection } from './probe'
import { ProviderBridge } from './bridge'
import { decode, translateRequest, WireReply } from './wire'
import { inferProviderEndpoints } from '@shared/providers'

describe('session provider protocols', () => {
  it('uses OpenAI Responses for Claude and modern output limits for Chat-only gateways', () => {
    const endpoints = inferProviderEndpoints('https://api.openai.com/v1')
    expect(choose('claude-code', endpoints)).toEqual({ compatible: true, protocol: 'responses' })
    const message = {
      model: 'gpt-6.3-astra',
      max_tokens: 96,
      messages: [{ role: 'user', content: 'Hi' }],
    }
    const { body } = translateRequest(message, 'anthropic', 'chat')
    expect(body.max_tokens).toBeUndefined()
    expect(body.max_completion_tokens).toBe(96)
    expect(translateRequest(message, 'anthropic', 'responses').body.max_output_tokens).toBe(96)
    expect(
      translateRequest({ ...message, model: 'local' }, 'anthropic', 'chat').body.max_tokens,
    ).toBe(96)
  })

  it('checks a selected OpenAI model on the Responses endpoint and reports rejected requests', async () => {
    const requests: unknown[] = []
    const result = await testProviderConnection({
      endpoints: inferProviderEndpoints('https://api.openai.com/v1'),
      authKind: 'bearer',
      apiKey: 'fake-key',
      modelId: 'gpt-6.3-astra',
      probeMode: 'minimal_request',
      fetch: async (url, init) => {
        requests.push({ url, body: JSON.parse(String(init?.body)) })
        return new Response('Model unavailable', { status: 400 })
      },
    })
    expect(result).toMatchObject({ outcome: 'error', httpStatus: 400 })
    expect(requests).toEqual([
      {
        url: 'https://api.openai.com/v1/responses',
        body: { model: 'gpt-6.3-astra', input: 'hi', max_output_tokens: 16, store: false },
      },
    ])
  })

  it('prefers direct endpoints and only converts for supported agents', () => {
    expect(choose('claude-code', { chat: 'a', anthropic: 'b' })).toMatchObject({
      protocol: 'anthropic',
    })
    expect(choose('codex', { chat: 'a', responses: 'b' })).toMatchObject({ protocol: 'responses' })
    expect(choose('claude-code', { chat: 'a' })).toMatchObject({ protocol: 'chat' })
    expect(choose('codex', { anthropic: 'a' })).toMatchObject({ protocol: 'anthropic' })
    expect(choose('claude-code', {})).toMatchObject({ compatible: false })
  })

  it('authenticates locally and translates Claude tool turns and split Chat streams', async () => {
    const server = new ProviderBridge()
    const requests: unknown[] = []
    try {
      const route = await server.route({
        agentId: 'claude-code',
        providerId: 'test',
        from: 'anthropic',
        to: 'chat',
        url: 'https://gateway.test/v1/chat/completions',
        headers: { Authorization: 'Bearer upstream' },
        fetch: async (url, init) => {
          requests.push({
            url,
            auth: new Headers(init?.headers).get('Authorization'),
            body: JSON.parse(String(init?.body)),
          })
          const events = [
            { choices: [{ delta: { content: '你好' } }] },
            {
              choices: [
                {
                  delta: {
                    tool_calls: [
                      { index: 0, id: 'b', function: { name: 'run', arguments: '{"q":' } },
                    ],
                  },
                },
              ],
            },
            {
              choices: [
                {
                  delta: { tool_calls: [{ index: 0, function: { arguments: '1}' } }] },
                  finish_reason: 'tool_calls',
                },
              ],
            },
            { choices: [], usage: { prompt_tokens: 12, completion_tokens: 8 } },
          ]
          const bytes = new TextEncoder().encode(
            events.map((e) => 'data: ' + JSON.stringify(e) + '\r\n\r\n').join('') +
              'data: [DONE]\n\n',
          )
          return new Response(
            new ReadableStream({
              start(c) {
                for (const b of bytes) c.enqueue(Uint8Array.of(b))
                c.close()
              },
            }),
            { headers: { 'content-type': 'text/event-stream' } },
          )
        },
      })
      const body = JSON.stringify({
        model: 'm',
        stream: true,
        system: 'sys',
        messages: [
          {
            role: 'assistant',
            content: [{ type: 'tool_use', name: 'run', id: 'a', input: { q: 2 } }],
          },
          { role: 'user', content: [{ type: 'tool_result', tool_use_id: 'a', content: 'ok' }] },
        ],
        tools: [{ name: 'run', input_schema: { type: 'object' } }],
      })
      const url = route.baseUrl + '/v1/messages'
      const headers = { Authorization: 'Bearer ' + route.apiKey }
      expect((await fetch(url, { method: 'POST', body })).status).toBe(403)
      expect(
        (
          await fetch(url, {
            method: 'POST',
            body,
            headers: { ...headers, Origin: 'https://example.org' },
          })
        ).status,
      ).toBe(403)
      expect((await fetch(url + '/other', { method: 'POST', body, headers })).status).toBe(404)
      const res = await fetch(url, { method: 'POST', body, headers })
      expect(res.status).toBe(200)
      const raw = await res.text()
      expect(raw).not.toContain('upstream')
      expect(raw).toContain('你好')
      expect(raw).toContain('input_json_delta')
      expect(raw).toContain('"stop_reason":"tool_use"')
      expect(raw).toContain('"output_tokens":8')
      expect(raw).toContain('event: message_stop')
      expect(requests).toMatchObject([
        {
          url: 'https://gateway.test/v1/chat/completions',
          auth: 'Bearer upstream',
          body: {
            messages: [
              { role: 'system', content: 'sys' },
              { role: 'assistant', tool_calls: [{ id: 'a' }] },
              { role: 'tool', tool_call_id: 'a', content: 'ok' },
            ],
            tools: [{ function: { name: 'run', parameters: { type: 'object' } } }],
          },
        },
      ])
    } finally {
      server.dispose()
    }
  })
})

describe('inference endpoints', () => {
  it('accepts base URLs and complete inference URLs without appending paths twice', () => {
    expect(inferProviderEndpoints('https://gateway.test/v1/chat/completions')).toEqual({
      chat: 'https://gateway.test/v1',
    })
    expect(inferProviderEndpoints('https://gateway.test/v1/responses/')).toEqual({
      responses: 'https://gateway.test/v1',
    })
    expect(inferProviderEndpoints('https://gateway.test/team/v1/messages')).toEqual({
      anthropic: 'https://gateway.test/team',
    })
    expect(inferProviderEndpoints('https://api.anthropic.com/v1')).toEqual({
      anthropic: 'https://api.anthropic.com',
    })
    expect(inferProviderEndpoints('http://localhost:11434')).toEqual({
      chat: 'http://localhost:11434/v1',
    })
    expect(inferProviderEndpoints('https://gateway.test/v1')).toEqual({
      chat: 'https://gateway.test/v1',
    })
    expect(inferProviderEndpoints('https://api.openai.com/v1')).toEqual({
      chat: 'https://api.openai.com/v1',
      responses: 'https://api.openai.com/v1',
    })
  })

  it('converts Codex calls and outputs to Messages, then streams back Responses', () => {
    const input = translateRequest(
      {
        model: 'test',
        instructions: 'sys',
        stream: true,
        input: [
          { type: 'message', role: 'user', content: [{ type: 'input_text', text: 'Hello' }] },
          { type: 'function_call', name: 'echo', call_id: 'a', arguments: '{"s":1}' },
          { type: 'function_call_output', call_id: 'a', output: 'ok' },
        ],
        tools: [{ type: 'function', name: 'echo', parameters: { type: 'object' } }],
      },
      'responses',
      'anthropic',
    )
    expect(input.body).toMatchObject({
      system: 'sys',
      messages: [
        { role: 'user', content: [{ text: 'Hello' }] },
        { role: 'assistant', content: [{ type: 'tool_use', id: 'a', input: { s: 1 } }] },
        { role: 'user', content: [{ type: 'tool_result', tool_use_id: 'a', content: 'ok' }] },
      ],
      tools: [{ name: 'echo', input_schema: { type: 'object' } }],
    })
    const frames: string[] = []
    const reply = new WireReply('responses', input, 'fixture', (f) => frames.push(f))
    for (const item of [
      {
        type: 'message_start',
        message: { usage: { input_tokens: 10, cache_read_input_tokens: 3 } },
      },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'hello' } },
      {
        type: 'content_block_start',
        index: 1,
        content_block: { type: 'tool_use', id: 'c', name: 'echo' },
      },
      {
        type: 'content_block_delta',
        index: 1,
        delta: { type: 'input_json_delta', partial_json: '{"s":2}' },
      },
      { type: 'message_delta', delta: { stop_reason: 'tool_use' }, usage: { output_tokens: 5 } },
      { type: 'message_stop' },
    ])
      for (const p of decode(item, 'anthropic', true)) reply.add(p)
    expect(frames.join('')).toContain('response.output_text.delta')
    expect(reply.finish()).toMatchObject({
      status: 'completed',
      usage: { input_tokens: 13, output_tokens: 5, total_tokens: 18 },
      output: [
        { type: 'message' },
        { type: 'function_call', arguments: '{"s":2}', call_id: 'c', name: 'echo' },
      ],
    })
    expect(frames.at(-1)).toContain('response.completed')
  })
  it('maps Responses tools to Claude and refuses truncated streams', () => {
    const input = translateRequest(
      { model: 'test', messages: [{ role: 'user', content: 'hello' }] },
      'anthropic',
      'responses',
    )
    expect(input.body).toMatchObject({
      input: [{ role: 'user', content: [{ type: 'input_text', text: 'hello' }] }],
      store: false,
    })
    const reply = new WireReply('anthropic', input, 'fixture', () => {})
    for (const item of [
      {
        type: 'response.output_item.added',
        output_index: 0,
        item: { type: 'function_call', call_id: 'abc', name: 'sum', arguments: '' },
      },
      { type: 'response.function_call_arguments.delta', output_index: 0, delta: '{"x":1}' },
    ])
      for (const p of decode(item, 'responses', true)) reply.add(p)
    expect(() => reply.finish()).toThrow()
    for (const p of decode(
      { type: 'response.completed', response: { usage: { input_tokens: 4, output_tokens: 2 } } },
      'responses',
      true,
    ))
      reply.add(p)
    expect(reply.finish()).toMatchObject({
      type: 'message',
      stop_reason: 'tool_use',
      content: [{ type: 'tool_use', name: 'sum', input: { x: 1 } }],
    })
  })
})

describe('Gemini session boundaries', () => {
  it('accepts only authenticated generation requests and translates streamed tool calls', async () => {
    const server = new ProviderBridge()
    const requests: unknown[] = []
    try {
      const route = await server.route({
        agentId: 'gemini',
        providerId: 'test',
        from: 'gemini',
        to: 'chat',
        url: 'https://gateway.test/v1/chat/completions',
        headers: { Authorization: 'Bearer upstream' },
        fetch: async (url, init) => {
          requests.push([
            String(url),
            new Headers(init?.headers).get('authorization'),
            JSON.parse(String(init?.body)),
          ])
          return Response.json({
            choices: [
              {
                message: {
                  content: 'hello',
                  tool_calls: [{ id: 'c', function: { name: 'run', arguments: '{"a":1}' } }],
                },
                finish_reason: 'tool_calls',
              },
            ],
            usage: { prompt_tokens: 9, completion_tokens: 2 },
          })
        },
      })
      const body = JSON.stringify({
        model: 'wrong',
        contents: [{ role: 'user', parts: [{ text: 'hi' }] }],
        tools: [{ functionDeclarations: [{ name: 'run', parameters: { type: 'object' } }] }],
      })
      const request = (path: string, key: string) =>
        fetch(route.baseUrl + path, { method: 'POST', headers: { 'x-goog-api-key': key }, body })
      const path = '/models/actual:streamGenerateContent?alt=sse'
      expect((await request(path, 'wrong')).status).toBe(403)
      expect((await request('/models/actual:delete', route.apiKey)).status).toBe(404)
      const response = await request(path, route.apiKey)
      expect(response.status).toBe(200)
      const frames = (await response.text())
        .trim()
        .split('\n\n')
        .map((frame) => JSON.parse(frame.slice(6)))
      expect(frames).toMatchObject([
        { candidates: [{ content: { parts: [{ text: 'hello' }] } }] },
        {
          candidates: [
            {
              finishReason: 'STOP',
              content: { parts: [{ functionCall: { name: 'run', args: { a: 1 } } }] },
            },
          ],
          usageMetadata: { totalTokenCount: 11 },
        },
      ])
      expect(requests).toMatchObject([
        [
          'https://gateway.test/v1/chat/completions',
          'Bearer upstream',
          {
            model: 'actual',
            stream: true,
            messages: [{ role: 'user', content: 'hi' }],
            tools: [{ function: { name: 'run' } }],
          },
        ],
      ])
    } finally {
      server.dispose()
    }
  })
  it('keeps native tool signatures within a provider route and counts cached tokens', async () => {
    const bridge = new ProviderBridge()
    const sent: unknown[] = []
    try {
      const route = await bridge.route({
        agentId: 'claude-code',
        providerId: 'google',
        from: 'anthropic',
        to: 'gemini',
        url: 'https://gateway.test/v1beta',
        headers: {},
        fetch: async (url, init) => {
          sent.push([String(url), JSON.parse(String(init?.body))])
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { thought: true, text: 'hidden' },
                    { thoughtSignature: 'opaque', functionCall: { name: 'run', args: { a: 1 } } },
                  ],
                },
                finishReason: 'STOP',
              },
            ],
            usageMetadata: {
              promptTokenCount: 10,
              cachedContentTokenCount: 6,
              candidatesTokenCount: 4,
            },
          })
        },
      })
      const post = async (messages: unknown[]) =>
        (
          await fetch(route.baseUrl + '/v1/messages', {
            method: 'POST',
            headers: { Authorization: 'Bearer ' + route.apiKey },
            body: JSON.stringify({ model: 'gemini-test', messages }),
          })
        ).json()
      const user = { role: 'user', content: 'hi' }
      const reply = (await post([user])) as { content: [{ id: string }] }
      expect(reply).toMatchObject({
        content: [{ type: 'tool_use', name: 'run', input: { a: 1 } }],
        usage: { input_tokens: 4, cache_read_input_tokens: 6, output_tokens: 4 },
      })
      expect(JSON.stringify(reply)).not.toMatch(/hidden|opaque/)
      await post([
        user,
        { role: 'assistant', content: reply.content },
        {
          role: 'user',
          content: [{ type: 'tool_result', tool_use_id: reply.content[0].id, content: 'ok' }],
        },
      ])
      expect(sent[1]).toMatchObject([
        'https://gateway.test/v1beta/models/gemini-test:generateContent',
        {
          contents: [
            { role: 'user' },
            {
              role: 'model',
              parts: [{ thoughtSignature: 'opaque', functionCall: { name: 'run' } }],
            },
            {
              role: 'user',
              parts: [{ functionResponse: { name: 'run', response: { output: 'ok' } } }],
            },
          ],
        },
      ])
    } finally {
      bridge.dispose()
    }
  })
})

it('tries alternate model listings after a 403 only on the configured origin', async () => {
  const requested: string[] = []
  const result = await testProviderConnection({
    endpoints: {
      chat: 'https://gateway.test/v1',
      responses: 'https://other.test/v1',
      anthropic: 'https://gateway.test/claude',
    },
    authKind: 'bearer',
    apiKey: 'fake',
    fetch: async (url) => {
      requested.push(String(url))
      return requested.length === 1
        ? new Response(null, { status: 403 })
        : Response.json({ data: [{ id: 'example' }] })
    },
  })
  expect(requested).toEqual([
    'https://gateway.test/v1/models',
    'https://gateway.test/claude/v1/models',
  ])
  expect(result.models[0]?.id).toBe('example')
})

it('isolates concurrent custom ACP requests by model and lease without forwarding credentials from the caller', async () => {
  const bridge = new ProviderBridge()
  try {
    const received: { model: string; secret: string | null }[] = []
    const start = (model: string) =>
      bridge.direct({
        agentId: 'qwen',
        providerId: 'same',
        model,
        url: 'https://example.test/v1/chat/completions',
        headers: { authorization: 'Bearer private' },
        fetch: async (_, init) => {
          received.push({
            model: JSON.parse(String(init?.body)).model,
            secret: new Headers(init?.headers).get('authorization'),
          })
          return Response.json({ ok: true })
        },
      })
    const a = await start('first'),
      b = await start('second')
    const run = (token: string) =>
      fetch(a.baseUrl + '/chat/completions', {
        method: 'POST',
        headers: { authorization: 'Bearer ' + token },
        body: JSON.stringify({ model: 'ignore', messages: [] }),
      })
    expect(a.apiKey).not.toEqual('private')
    expect((await run(a.apiKey)).status).toBe(200)
    a.release()
    expect((await run(a.apiKey)).status).toBe(403)
    expect((await run(b.apiKey)).status).toBe(200)
    b.release()
    expect(received).toEqual([
      { model: 'first', secret: 'Bearer private' },
      { model: 'second', secret: 'Bearer private' },
    ])
  } finally {
    bridge.dispose()
  }
})

it.each(['chat', 'responses'] as const)(
  'sets %s effort on only the chosen model lease',
  async (protocol) => {
    const bridge = new ProviderBridge()
    const bodies: Record<string, unknown>[] = []
    const route = {
      agentId: 'deepseek',
      providerId: 'custom',
      model: 'gpt-6.1-sol',
      protocol,
      url: 'https://gateway.test/v1/' + (protocol === 'chat' ? 'chat/completions' : 'responses'),
      headers: {},
      fetch: async (_: unknown, init?: RequestInit) => {
        bodies.push(JSON.parse(String(init?.body)))
        return Response.json({})
      },
    }
    const effort = {
      id: 'tutti_provider_effort',
      name: 'Reasoning',
      category: 'thought_level' as const,
      type: 'select' as const,
      value: 'high',
      choices: [
        { value: 'high', name: 'High' },
        { value: 'low', name: 'Low' },
      ],
    }
    try {
      const a = await bridge.direct({ ...route, effort })
      const b = await bridge.direct(route)
      const send = async (key: string) => {
        const input =
          protocol === 'chat' ? { messages: [] } : { input: [], reasoning: { summary: 'auto' } }
        const res = await fetch(
          a.baseUrl + (protocol === 'chat' ? '/chat/completions' : '/responses'),
          {
            method: 'POST',
            headers: { authorization: 'Bearer ' + key },
            body: JSON.stringify(input),
          },
        )
        expect(res.status).toBe(200)
        await res.json()
      }
      await send(a.apiKey)
      effort.value = 'low'
      await send(b.apiKey)
      await send(a.apiKey)
      expect(
        bodies.map((b) =>
          protocol === 'chat' ? b.reasoning_effort : (b.reasoning as { effort?: string }).effort,
        ),
      ).toEqual(['high', undefined, 'low'])
      if (protocol === 'responses') expect(bodies[0]?.reasoning).toMatchObject({ summary: 'auto' })
    } finally {
      bridge.dispose()
    }
  },
)

it('retains only bounded health metadata from authenticated inference streams', async () => {
  const bridge = new ProviderBridge()
  try {
    const lease = await bridge.direct({
      agentId: 'qwen',
      providerId: 'test',
      model: 'choice',
      url: 'https://example.test',
      headers: { authorization: 'Bearer private' },
      fetch: async () =>
        new Response(
          'data: {"model":"answer","choices":[{"delta":{"content":"not for diagnostics"}}]}\n\ndata: [DONE]\n\n',
          { headers: { 'content-type': 'text/event-stream' } },
        ),
    })
    const response = await fetch(lease.baseUrl + '/chat/completions', {
      method: 'POST',
      headers: { authorization: 'Bearer ' + lease.apiKey, 'x-stainless-retry-count': '1' },
      body: JSON.stringify({ messages: [] }),
    })
    await response.text()
    const samples = bridge.health()
    expect(samples).toMatchObject([
      {
        model: 'choice',
        returned: 'answer',
        retry: true,
        status: 200,
        firstMs: expect.any(Number),
      },
    ])
    expect(JSON.stringify(samples)).not.toMatch(/private|not for diagnostics|Bearer/)
  } finally {
    bridge.dispose()
  }
})
