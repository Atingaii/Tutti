// Keep provider credentials and transport options out of the message representation.
import { randomUUID } from 'node:crypto'
import type { ProviderProtocol } from '@shared/providers'
import { validateModelId } from './backup'
import { chatTokenLimitKey } from './probe'

export type ClientProtocol = 'anthropic' | 'responses' | 'gemini'
type Row = Record<string, unknown>
export function row(value: unknown): Row {
  return value && typeof value === 'object' && !Array.isArray(value) ? (value as Row) : {}
}
function list(value: unknown): Row[] {
  return Array.isArray(value) ? value.map(row) : []
}
function str(value: unknown): string {
  return typeof value === 'string' ? value : ''
}
function text(content: unknown): string {
  return typeof content === 'string'
    ? content
    : list(content)
        .map((part) => str(part.text))
        .join('\n')
}
function args(raw: string): Row {
  return row(JSON.parse(raw || '{}'))
}
type Call = { id: string; name: string; arguments: string }
type Part = { text: string } | { image: string }
type Turn =
  | { role: 'user' | 'assistant'; content: Part[]; calls: Call[] }
  | { role: 'tool'; id: string; result: string }

function messages(input: Row, from: ClientProtocol): { system: string; turns: Turn[] } {
  const turns: Turn[] = []
  const system = [text(from === 'anthropic' ? input.system : input.instructions)]
  const items = from === 'anthropic' ? input.messages : input.input
  if (typeof items === 'string') turns.push({ role: 'user', content: [{ text: items }], calls: [] })
  for (const msg of list(items)) {
    if (msg.role === 'system' || msg.role === 'developer') {
      system.push(text(msg.content))
      continue
    }
    if (msg.type === 'function_call_output' || msg.type === 'custom_tool_call_output') {
      turns.push({ role: 'tool', id: str(msg.call_id), result: text(msg.output) })
      continue
    }
    if (msg.type === 'function_call' || msg.type === 'custom_tool_call') {
      const call = {
        id: str(msg.call_id),
        name: str(msg.name),
        arguments:
          msg.type === 'custom_tool_call'
            ? JSON.stringify({ input: msg.input })
            : str(msg.arguments),
      }
      const prev = turns.at(-1)
      if (prev?.role === 'assistant') prev.calls.push(call)
      else turns.push({ role: 'assistant', content: [], calls: [call] })
      continue
    }
    const content: Part[] = []
    const calls: Call[] = []
    if (typeof msg.content === 'string') content.push({ text: msg.content })
    for (const part of list(msg.content)) {
      if (part.type === 'tool_use')
        calls.push({
          id: str(part.id),
          name: str(part.name),
          arguments: JSON.stringify(part.input ?? {}),
        })
      else if (part.type === 'tool_result')
        turns.push({ role: 'tool', id: str(part.tool_use_id), result: text(part.content) })
      else if (part.type === 'image' || part.type === 'input_image') {
        const source = row(part.source)
        const image =
          str(part.image_url) ||
          str(source.url) ||
          'data:' + str(source.media_type) + ';base64,' + str(source.data)
        content.push({ image })
      } else if (typeof part.text === 'string') content.push({ text: part.text })
    }
    if (content.length || calls.length)
      turns.push({ role: msg.role === 'assistant' ? 'assistant' : 'user', content, calls })
  }
  if (!turns.length || input.previous_response_id)
    throw new Error('A complete conversation is required')
  return { system: system.filter(Boolean).join('\n'), turns }
}

function imageSource(image: string): Row {
  const comma = image.indexOf(',')
  if (image.startsWith('data:') && comma > 0)
    return {
      type: 'base64',
      media_type: image.slice(5, comma).split(';')[0],
      data: image.slice(comma + 1),
    }
  return { type: 'url', url: image }
}

function encodeTurns(turns: Turn[], to: ProviderProtocol): Row[] {
  const result: Row[] = []
  for (const msg of turns) {
    if (msg.role === 'tool') {
      if (to === 'chat') result.push({ role: 'tool', tool_call_id: msg.id, content: msg.result })
      else if (to === 'responses')
        result.push({ type: 'function_call_output', call_id: msg.id, output: msg.result })
      else
        result.push({
          role: 'user',
          content: [{ type: 'tool_result', tool_use_id: msg.id, content: msg.result }],
        })
      continue
    }
    const { role, content, calls } = msg
    if (to === 'anthropic') {
      const parts: Row[] = content.map((part) =>
        'text' in part
          ? { type: 'text', text: part.text }
          : { type: 'image', source: imageSource(part.image) },
      )
      for (const call of calls)
        parts.push({ type: 'tool_use', id: call.id, name: call.name, input: args(call.arguments) })
      result.push({ role, content: parts })
    } else if (to === 'responses') {
      if (content.length)
        result.push({
          role,
          content: content.map((part) =>
            'text' in part
              ? { type: role === 'assistant' ? 'output_text' : 'input_text', text: part.text }
              : { type: 'input_image', image_url: part.image },
          ),
        })
      for (const call of calls)
        result.push({
          type: 'function_call',
          call_id: call.id,
          name: call.name,
          arguments: call.arguments,
        })
    } else {
      const parts = content.map((part) =>
        'text' in part
          ? { type: 'text', text: part.text }
          : { type: 'image_url', image_url: { url: part.image } },
      )
      result.push({
        role,
        content:
          parts.length === 1 && parts[0]?.type === 'text'
            ? parts[0].text
            : parts.length
              ? parts
              : null,
        ...(calls.length
          ? {
              tool_calls: calls.map((call) => ({
                type: 'function',
                id: call.id,
                function: { name: call.name, arguments: call.arguments },
              })),
            }
          : {}),
      })
    }
  }
  return result
}

function geminiInput(input: Row): Row {
  const pending = new Map<string, string[]>()
  const messages = list(input.contents).map(({ role, parts }) => {
    const content: Row[] = []
    for (const part of list(parts)) {
      if (part.thought) continue
      if (part.functionCall) {
        const call = row(part.functionCall)
        const name = str(call.name)
        const id = str(call.id) || randomUUID()
        const queue = pending.get(name) ?? []
        queue.push(id)
        pending.set(name, queue)
        content.push({ type: 'tool_use', name, id, input: call.args })
      } else if (part.functionResponse) {
        const result = row(part.functionResponse)
        const queue = pending.get(str(result.name)) ?? []
        const index = result.id ? queue.indexOf(str(result.id)) : 0
        const id = index >= 0 ? queue.splice(index, 1)[0] : str(result.id)
        if (!id) throw new Error('Missing tool call')
        content.push({
          type: 'tool_result',
          tool_use_id: id,
          content: JSON.stringify(result.response),
        })
      } else if (part.inlineData) {
        const data = row(part.inlineData)
        content.push({
          type: 'image',
          source: { type: 'base64', media_type: data.mimeType, data: data.data },
        })
      } else if (typeof part.text === 'string') content.push({ type: 'text', text: part.text })
    }
    return { role: role === 'model' ? 'assistant' : 'user', content }
  })
  const config = row(input.generationConfig)
  const choice = row(row(input.toolConfig).functionCallingConfig)
  const tools = list(input.tools)
    .flatMap((t) => list(t.functionDeclarations))
    .map((t) => ({
      name: t.name,
      description: t.description,
      input_schema: t.parametersJsonSchema ?? t.parameters ?? { type: 'object', properties: {} },
    }))
  return {
    model: input.model,
    stream: input.stream,
    messages,
    system: text(row(input.systemInstruction).parts),
    tools,
    tool_choice: str(choice.mode).toLowerCase(),
    max_tokens: config.maxOutputTokens,
    temperature: config.temperature,
    top_p: config.topP,
    stop_sequences: config.stopSequences,
  }
}

function geminiTurns(turns: Turn[], signatures?: Map<string, string>): Row[] {
  const names = new Map<string, string>()
  const contents: { role: string; parts: Row[] }[] = []
  for (const turn of turns) {
    if (turn.role === 'tool') {
      const name = names.get(turn.id)
      if (!name) throw new Error('Missing tool name')
      const part = { functionResponse: { name, response: { output: turn.result } } }
      const previous = contents.at(-1)
      if (previous?.role === 'user') previous.parts.push(part)
      else contents.push({ role: 'user', parts: [part] })
      continue
    }
    const parts: Row[] = turn.content.map((part) => {
      if ('text' in part) return part
      const src = imageSource(part.image)
      if (src.type !== 'base64') throw new Error('Inline media required')
      return { inlineData: { mimeType: src.media_type, data: src.data } }
    })
    for (const call of turn.calls) {
      names.set(call.id, call.name)
      parts.push({
        functionCall: { name: call.name, args: args(call.arguments) },
        thoughtSignature: signatures?.get(call.id),
      })
    }
    contents.push({ role: turn.role === 'assistant' ? 'model' : 'user', parts })
  }
  return contents
}

export function translateRequest(
  input: Row,
  from: ClientProtocol,
  to: ProviderProtocol,
  signatures?: Map<string, string>,
) {
  if (from === 'gemini') {
    input = geminiInput(input)
    from = 'anthropic'
  }
  const { system, turns } = messages(input, from)
  const messagesOut = to === 'gemini' ? geminiTurns(turns, signatures) : encodeTurns(turns, to)
  const model = validateModelId(str(input.model))
  const stream = input.stream === true
  const body: Row = to === 'gemini' ? {} : { model, stream }
  const max = input.max_tokens ?? input.max_output_tokens
  if (to === 'gemini') {
    body.contents = messagesOut
    if (system) body.systemInstruction = { parts: [{ text: system }] }
    body.generationConfig = {
      maxOutputTokens: max,
      temperature: input.temperature,
      topP: input.top_p,
      stopSequences: input.stop_sequences,
    }
  } else if (to === 'responses') {
    body.input = messagesOut
    body.store = false
    if (system) body.instructions = system
    if (max) body.max_output_tokens = max
  } else {
    if (to === 'anthropic') {
      if (system) body.system = system
      body.max_tokens = max ?? 8192
    } else {
      if (system) messagesOut.unshift({ role: 'system', content: system })
      if (max) body[chatTokenLimitKey(model)] = max
      if (stream) body.stream_options = { include_usage: true }
    }
    body.messages = messagesOut
  }
  for (const key of ['temperature', 'top_p'])
    if (to !== 'gemini' && typeof input[key] === 'number') body[key] = input[key]
  if (to === 'chat' && input.stop_sequences) body.stop = input.stop_sequences
  const custom = new Set<string>()
  const tools: Row[] = []
  for (const tool of list(input.tools)) {
    const name = str(tool.name)
    if (!name || !(tool.input_schema || tool.type === 'function' || tool.type === 'custom'))
      continue
    if (tool.type === 'custom') custom.add(name)
    const parameters =
      tool.input_schema ??
      tool.parameters ??
      (custom.has(name)
        ? { type: 'object', properties: { input: { type: 'string' } }, required: ['input'] }
        : { type: 'object', properties: {} })
    const fn = { name, description: str(tool.description), parameters }
    if (to === 'gemini') {
      tools.push({ name, description: fn.description, parametersJsonSchema: parameters })
      continue
    }
    tools.push(
      to === 'anthropic'
        ? { name, description: fn.description, input_schema: parameters }
        : to === 'chat'
          ? { type: 'function', function: fn }
          : { type: 'function', ...fn, strict: false },
    )
  }
  if (tools.length) {
    body.tools = tools
    const choice = row(input.tool_choice)
    const mode = str(choice.type) || str(input.tool_choice)
    if (to === 'gemini') {
      body.tools = [{ functionDeclarations: tools }]
      const selected = choice.name ? [choice.name] : undefined
      body.toolConfig = {
        functionCallingConfig: {
          mode:
            selected || mode === 'any' || mode === 'required'
              ? 'ANY'
              : mode === 'none'
                ? 'NONE'
                : 'AUTO',
          allowedFunctionNames: selected,
        },
      }
    } else if (choice.name)
      body.tool_choice =
        to === 'chat'
          ? { type: 'function', function: { name: choice.name } }
          : { type: to === 'anthropic' ? 'tool' : 'function', name: choice.name }
    else if (mode === 'auto' || mode === 'none' || mode === 'any' || mode === 'required') {
      const value =
        mode === 'any' || mode === 'required' ? (to === 'anthropic' ? 'any' : 'required') : mode
      body.tool_choice = to === 'anthropic' ? { type: value } : value
    }
    if (to !== 'anthropic' && to !== 'gemini' && choice.disable_parallel_tool_use === true)
      body.parallel_tool_calls = false
  }
  return { body, model, stream, custom }
}

export type Piece =
  | { text: string }
  | { index: number; id?: string; name?: string; arguments?: string }
  | { usage: Row }
  | { stop: string }

function* outputItem(item: Row, index: number): Generator<Piece> {
  if (item.type === 'function_call')
    yield { index, id: str(item.call_id), name: str(item.name), arguments: str(item.arguments) }
  else if (item.type === 'tool_use')
    yield { index, id: str(item.id), name: str(item.name), arguments: JSON.stringify(item.input) }
  else if (item.type === 'text') yield { text: str(item.text) }
  else if (item.type === 'message') yield { text: text(item.content) }
}

export function* decode(
  event: Row,
  protocol: ProviderProtocol,
  streaming: boolean,
  signatures?: Map<string, string>,
): Generator<Piece> {
  if (event.error || event.type === 'error' || event.type === 'response.failed')
    throw new Error('Upstream error')
  if (protocol === 'gemini') {
    const candidate = list(event.candidates)[0]
    const usage = row(event.usageMetadata)
    if (event.usageMetadata)
      yield {
        usage: {
          input_tokens: usage.promptTokenCount,
          output_tokens:
            Number(usage.candidatesTokenCount ?? 0) + Number(usage.thoughtsTokenCount ?? 0),
          input_tokens_details: { cached_tokens: usage.cachedContentTokenCount },
        },
      }
    for (const part of list(row(candidate?.content).parts)) {
      if (part.thought) continue
      if (part.text) yield { text: str(part.text) }
      if (part.functionCall) {
        const call = row(part.functionCall)
        const id = 'call_' + randomUUID()
        const signature = str(part.thoughtSignature)
        // The next tool result must carry the opaque signature back to this route only.
        if (signature && signatures && signature.length <= 65536) {
          if (signatures.size >= 128) signatures.delete(signatures.keys().next().value!)
          signatures.set(id, signature)
        }
        yield { index: -1, id, name: str(call.name), arguments: JSON.stringify(call.args ?? {}) }
      }
    }
    if (candidate?.finishReason)
      yield { stop: candidate.finishReason === 'MAX_TOKENS' ? 'length' : 'stop' }
    return
  }
  if (event.usage) yield { usage: row(event.usage) }
  if (protocol === 'chat') {
    const choice = list(event.choices)[0]
    if (!choice) return
    const msg = row(choice.delta ?? choice.message)
    if (msg.content) yield { text: text(msg.content) }
    for (const [i, call] of list(msg.tool_calls).entries()) {
      const fn = row(call.function)
      yield {
        index: Number(call.index ?? i),
        id: str(call.id),
        name: str(fn.name),
        arguments: str(fn.arguments),
      }
    }
    if (choice.finish_reason || !streaming) yield { stop: str(choice.finish_reason) }
  } else if (protocol === 'anthropic') {
    if (!streaming) {
      for (const [i, item] of list(event.content).entries()) yield* outputItem(item, i)
      if (event.type === 'message' || event.content) yield { stop: str(event.stop_reason) }
    } else if (event.type === 'message_start') yield { usage: row(row(event.message).usage) }
    else if (event.type === 'content_block_start') {
      const block = row(event.content_block)
      if (block.type === 'tool_use')
        yield { index: Number(event.index), id: str(block.id), name: str(block.name) }
      else if (block.type === 'text') yield { text: str(block.text) }
    } else if (event.type === 'content_block_delta') {
      const delta = row(event.delta)
      if (delta.type === 'text_delta') yield { text: str(delta.text) }
      else if (delta.type === 'input_json_delta')
        yield { index: Number(event.index), arguments: str(delta.partial_json) }
    } else if (event.type === 'message_delta' && row(event.delta).stop_reason)
      yield { stop: str(row(event.delta).stop_reason) }
    else if (event.type === 'message_stop') yield { stop: 'end_turn' }
  } else if (!streaming) {
    for (const [i, item] of list(event.output).entries()) yield* outputItem(item, i)
    if (event.output) yield { stop: str(event.status) }
  } else if (event.type === 'response.output_text.delta') yield { text: str(event.delta) }
  else if (event.type === 'response.output_item.added' && row(event.item).type === 'function_call')
    yield* outputItem(row(event.item), Number(event.output_index))
  else if (event.type === 'response.function_call_arguments.delta')
    yield { index: Number(event.output_index), arguments: str(event.delta) }
  else if (event.type === 'response.completed' || event.type === 'response.incomplete') {
    const response = row(event.response)
    yield { usage: row(response.usage) }
    yield { stop: event.type === 'response.incomplete' ? 'incomplete' : 'completed' }
  }
}

// Text is forwarded immediately. Tool argument fragments can be interleaved across calls,
// while Messages requires each block to close before the next one starts.
export class WireReply {
  private readonly calls = new Map<number, Call>()
  private readonly usage: Row = {}
  private content = ''
  private stop = ''
  private seq = 0
  private readonly created = Math.floor(Date.now() / 1000)
  constructor(
    private readonly from: ClientProtocol,
    private readonly request: ReturnType<typeof translateRequest>,
    private readonly id: string,
    private readonly write: (frame: string) => void,
  ) {}

  private send(type: string, fields: Row): void {
    if (!this.request.stream) return
    const event = {
      type,
      ...(this.from === 'responses' ? { sequence_number: this.seq++ } : {}),
      ...fields,
    }
    this.write('event: ' + type + '\ndata: ' + JSON.stringify(event) + '\n\n')
  }

  private envelope(output: Row[], complete: boolean): Row {
    const { model } = this.request
    const cached = Number(
      row(this.usage.prompt_tokens_details ?? this.usage.input_tokens_details).cached_tokens ??
        this.usage.cache_read_input_tokens ??
        0,
    )
    const input = Number(this.usage.prompt_tokens ?? this.usage.input_tokens ?? 0)
    const out = Number(this.usage.completion_tokens ?? this.usage.output_tokens ?? 0)
    const limited = ['length', 'max_tokens', 'incomplete'].includes(this.stop)
    if (this.from === 'anthropic') {
      return {
        id: 'msg_' + this.id,
        type: 'message',
        role: 'assistant',
        model,
        content: output,
        stop_reason: complete
          ? limited
            ? 'max_tokens'
            : this.calls.size
              ? 'tool_use'
              : 'end_turn'
          : null,
        stop_sequence: null,
        usage: {
          input_tokens: Math.max(0, input - cached),
          output_tokens: out,
          cache_read_input_tokens: cached,
        },
      }
    }
    const total =
      input +
      cached * (this.usage.cache_read_input_tokens ? 1 : 0) +
      Number(this.usage.cache_creation_input_tokens ?? 0)
    return {
      id: 'resp_' + this.id,
      object: 'response',
      created_at: this.created,
      model,
      output,
      status: !complete ? 'in_progress' : limited ? 'incomplete' : 'completed',
      error: null,
      incomplete_details: limited ? { reason: 'max_output_tokens' } : null,
      usage: complete
        ? {
            input_tokens: total,
            input_tokens_details: { cached_tokens: cached },
            output_tokens: out,
            total_tokens: total + out,
          }
        : null,
    }
  }

  private start(): void {
    const initial = this.envelope([], false)
    if (this.from === 'anthropic') this.send('message_start', { message: initial })
    else this.send('response.created', { response: initial })
  }

  add(piece: Piece): void {
    if ('usage' in piece) {
      for (const [key, value] of Object.entries(piece.usage))
        if (key !== '__proto__') this.usage[key] = value
    } else if ('stop' in piece) {
      if (!this.stop) this.stop = piece.stop || 'stop'
    } else if ('index' in piece) {
      const index = piece.index === -1 ? this.calls.size : piece.index
      const call = this.calls.get(index) ?? { id: '', name: '', arguments: '' }
      call.id ||= piece.id || ''
      call.name += piece.name || ''
      call.arguments += piece.arguments || ''
      this.calls.set(index, call)
    } else if (piece.text) {
      if (this.from === 'gemini') {
        this.content += piece.text
        this.geminiFrame([{ text: piece.text }], false)
        return
      }
      const msgId = 'msg_' + this.id
      if (!this.content) {
        this.start()
        if (this.from === 'anthropic')
          this.send('content_block_start', { index: 0, content_block: { type: 'text', text: '' } })
        else {
          this.send('response.output_item.added', {
            output_index: 0,
            item: {
              id: msgId,
              type: 'message',
              role: 'assistant',
              status: 'in_progress',
              content: [],
            },
          })
          this.send('response.content_part.added', {
            item_id: msgId,
            output_index: 0,
            content_index: 0,
            part: { type: 'output_text', text: '', annotations: [] },
          })
        }
      }
      this.content += piece.text
      if (this.from === 'anthropic')
        this.send('content_block_delta', {
          index: 0,
          delta: { type: 'text_delta', text: piece.text },
        })
      else
        this.send('response.output_text.delta', {
          output_index: 0,
          item_id: msgId,
          content_index: 0,
          delta: piece.text,
        })
    }
  }

  private geminiFrame(parts: Row[], complete: boolean): Row {
    const usage = row(this.envelope([], true).usage)
    const frame = {
      candidates: [
        {
          index: 0,
          content: { role: 'model', parts },
          finishReason: complete
            ? this.stop === 'length' || this.stop === 'incomplete' || this.stop === 'max_tokens'
              ? 'MAX_TOKENS'
              : 'STOP'
            : undefined,
        },
      ],
      usageMetadata: complete
        ? {
            promptTokenCount: usage.input_tokens,
            cachedContentTokenCount: row(usage.input_tokens_details).cached_tokens,
            candidatesTokenCount: usage.output_tokens,
            totalTokenCount: usage.total_tokens,
          }
        : undefined,
    }
    if (this.request.stream) this.write('data: ' + JSON.stringify(frame) + '\n\n')
    return frame
  }

  finish(): Row {
    if (!this.stop || (!this.content && !this.calls.size)) throw new Error('Incomplete reply')
    const output: Row[] = []
    if (this.from === 'gemini') {
      if (!this.request.stream && this.content) output.push({ text: this.content })
      for (const call of this.calls.values()) {
        if (!call.name) throw new Error('Invalid tool call')
        output.push({ functionCall: { id: call.id, name: call.name, args: args(call.arguments) } })
      }
      return this.geminiFrame(output, true)
    }
    if (!this.content) this.start()
    else if (this.from === 'anthropic') {
      output.push({ type: 'text', text: this.content })
      this.send('content_block_stop', { index: 0 })
    } else {
      const id = 'msg_' + this.id
      const part = { type: 'output_text', text: this.content, annotations: [] }
      const item = { id, type: 'message', role: 'assistant', status: 'completed', content: [part] }
      const position = { item_id: id, output_index: 0, content_index: 0 }
      this.send('response.output_text.done', { ...position, text: this.content })
      this.send('response.content_part.done', { ...position, part })
      this.send('response.output_item.done', { output_index: 0, item })
      output.push(item)
    }
    for (const call of this.calls.values()) {
      const index = output.length
      if (!call.id || !call.name) throw new Error('Invalid tool call')
      const raw = call.arguments || '{}'
      if (this.from === 'anthropic') {
        const block = { type: 'tool_use', id: call.id, name: call.name, input: {} }
        output.push({ ...block, input: args(raw) })
        this.send('content_block_start', { index, content_block: block })
        this.send('content_block_delta', {
          index,
          delta: { type: 'input_json_delta', partial_json: raw },
        })
        this.send('content_block_stop', { index })
      } else {
        const custom = this.request.custom.has(call.name)
        const type = custom ? 'custom_tool_call' : 'function_call'
        const field = custom ? 'input' : 'arguments'
        const value = custom ? str(args(raw).input) : raw
        const id = 'fc_' + this.id + '_' + index
        const base = { id, type, call_id: call.id, name: call.name }
        const item = { ...base, status: 'completed', [field]: value }
        const position = { output_index: index, item_id: id }
        const event = custom
          ? 'response.custom_tool_call_input'
          : 'response.function_call_arguments'
        this.send('response.output_item.added', {
          output_index: index,
          item: { ...base, status: 'in_progress', [field]: '' },
        })
        this.send(event + '.delta', { ...position, delta: value })
        this.send(event + '.done', { ...position, [field]: value })
        this.send('response.output_item.done', { output_index: index, item })
        output.push(item)
      }
    }
    const reply = this.envelope(output, true)
    if (this.from === 'anthropic') {
      this.send('message_delta', {
        delta: { stop_reason: reply.stop_reason, stop_sequence: null },
        usage: reply.usage,
      })
      this.send('message_stop', {})
    } else
      this.send(reply.status === 'incomplete' ? 'response.incomplete' : 'response.completed', {
        response: reply,
      })
    return reply
  }
}
