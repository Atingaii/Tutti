import { readFileSync } from 'node:fs'

declare const WebAssembly: { validate(bytes: Uint8Array): boolean }

// Keep the accelerator inside the signed Node bundle. Developer builds
// without a Rust toolchain use the same incremental TypeScript decoder.
export function videoDecoderDefine() {
  const file = process.env.TUTTI_RD_VIDEO_WASM
  const bytes = file ? readFileSync(file) : null
  if (bytes && (bytes.length > 64 * 1024 || !WebAssembly.validate(bytes))) {
    throw new Error('Invalid remote desktop decoder module')
  }
  return { __TUTTI_RD_VIDEO_WASM__: JSON.stringify(bytes?.toString('base64') ?? '') }
}
