const { ARTIFACT_PERMISSIONS_POLICY, SANDBOX_FRAME_PATHS, SANDBOX_VIEWER_PREFIX, sandboxFrameCsp } =
  await import(new URL('../../src/shared/artifact-policy.ts', import.meta.url).href)

for (const [mode, route] of Object.entries(SANDBOX_FRAME_PATHS)) {
  for (const path of [route, `${route}.html`]) {
    process.stdout.write(`location = ${path} {
    add_header Content-Security-Policy "${sandboxFrameCsp(mode)}" always;
    add_header Permissions-Policy "${ARTIFACT_PERMISSIONS_POLICY}" always;
    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy no-referrer always;
    add_header Cache-Control no-store always;
    try_files ${route}.html =404;
}
`)
  }
}

process.stdout.write(`location ^~ ${SANDBOX_VIEWER_PREFIX} {
    add_header Access-Control-Allow-Origin "null" always;
    add_header Cross-Origin-Resource-Policy cross-origin always;
    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy no-referrer always;
    try_files $uri =404;
}
`)

process.stdout.write(`location ~ "^/assets/media-worker-[A-Za-z0-9_-]+[.]js$" {
    add_header Service-Worker-Allowed /;
    add_header X-Content-Type-Options nosniff always;
    try_files $uri =404;
}
`)
