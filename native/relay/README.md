# Linux relay control worker

The workspace remote host uses this process for its managed, unpinned WSS
control channels. A single worker maintains independent sockets and a bounded
TLS session cache. It checks idle connections with a WebSocket ping after 18
seconds. A missing pong after another 9 seconds closes only that connection.
The existing relay state machine still owns challenge signing, application
heartbeats, leases, authorization and retry decisions.

The worker receives control messages on anonymous pipes. It accepts only the
host control path on a TLS origin, disables redirects and emits no request
logs. Never supply a relay token on its command line. Connections with pinned
certificates, custom Node trust, a custom certificate directory or a configured
proxy use the original transport. The service enables proxy discovery by default.
Discovery alone leaves the worker enabled.

Control sockets carry text by default. For the primary workspace connection,
the host can request `workspaceBridge: true` in the pipe's `open` command.
The worker confirms support in its `open` event. Older workers and the
fallback transport keep the text protocol. The host still negotiates the
bridge with the service and authorizes device connections.

The bridge carries opaque encrypted frames of 5 to 65,541 bytes on the
same WSS connection. Text messages retain the 65,536-byte limit.

On the local pipe, a `binary` command ends with a newline followed by
exactly `size` raw bytes. The worker returns incoming frames as base64
in the `frame` field of a `binary` event. The host sends one frame at a
time per socket. The worker replies with `written` after the WebSocket
write succeeds.

A failed worker can fall back before opening a socket. After opening it
reports disconnection and leaves reconnection to the host. It does not resend
a sign-in or a device request. Set `TUTTI_WORKSPACE_NATIVE_RELAY=0` on the
daemon before a restart to disable this worker.

Run `go mod verify`, `go test ./...` and `go vet ./...` here with Go 1.26 or
newer. From the repository root, `sh native/relay/build.sh out/daemon` produces
static ARM64 and AMD64 executables and the coder/websocket license. The signed
workspace packaging step also includes Go's license.

## Local route for a co-located workspace

Only on the Linux machine serving the workspace origin, check that its HTTPS virtual host
is reachable on IPv4 loopback with the normal public certificate and proxy routes.

```sh
curl --resolve tutti.example.com:443:127.0.0.1 -fsS https://tutti.example.com/workspace/relay/v1/ping
```

Set `TUTTI_WORKSPACE_LOCAL_ORIGIN=https://tutti.example.com` in the user service environment
before restarting that workspace. Use the exact public origin with no trailing slash.
The roster and the matching relay connect through loopback. TLS still checks the public name
and all existing authorization checks apply. Other origins and pinned relays keep their own routes.
On a failed local connection the host can use the public origin. An HTTP refusal still applies.
Leave this variable unset on every other computer. Remove it and restart to restore public routing.
