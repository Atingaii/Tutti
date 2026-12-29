export type SessionToolErrorCode =
  'not_found' | 'not_allowed' | 'busy' | 'limit' | 'invalid' | 'unavailable'

/** A refusal, returned as a tool error whose text says what to do next. */
export class SessionToolError extends Error {
  constructor(
    readonly code: SessionToolErrorCode,
    message: string,
    readonly details?: Record<string, unknown>,
  ) {
    super(message)
    this.name = 'SessionToolError'
  }
}

export function invalid(message: string): SessionToolError {
  return new SessionToolError('invalid', message)
}
