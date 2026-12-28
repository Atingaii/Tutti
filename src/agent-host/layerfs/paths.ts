export function safeRelative(path: string): boolean {
  return (
    path.length > 0 &&
    path.length <= 1024 &&
    !/[\\\p{Cc}\p{Cf}\ufffd]/u.test(path) &&
    path
      .split('/')
      .every(
        (part) =>
          part.length > 0 &&
          part !== '.' &&
          part !== '..' &&
          part.toLowerCase() !== '.git' &&
          part.trim() === part,
      )
  )
}

export function privatePath(path: string): boolean {
  return /(?:^|\/)(?:\.env(?:\.(?!(?:example|sample|template)$)[^/]*)?|\.npmrc|\.netrc|\.pypirc|\.git-credentials|\.ssh|\.aws|\.gnupg|\.kube|\.docker|\.config|\.secrets?|\.?credentials(?:\.[^/]*)?|secrets?|\.direnv|\.vault|\.keychain|id_(?:rsa|ecdsa|dsa|ed25519)|[^/]*\.(?:key|p12|pfx|pem))(?:$|\/)/i.test(
    path,
  )
}

const excluded =
  /(?:^|\/)(?:\.git|\.cache|\.tmp|\.turbo|\.DS_Store|\.pytest_cache|\.gradle|\.pnpm-store|\.vite|\.idea|\.vscode|logs|temp|\.next|\.venv|\.yarn|node_modules|target|build|dist|out|__pycache__|coverage|vendor|tmp)(?:\/|$)|(?:\.tmp|\.swp|~|\.log)$/i
export function shareable(path: string) {
  return safeRelative(path) && !privatePath(path) && !excluded.test(path) && !/[?*[\]{}]/.test(path)
}
