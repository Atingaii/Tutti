// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.110/src/shared/windows-shell.ts
/** Pass a script as one argument without loading a user's interactive profile. */
export function powerShellScriptArgs(script: string): string[] {
  return ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script]
}
