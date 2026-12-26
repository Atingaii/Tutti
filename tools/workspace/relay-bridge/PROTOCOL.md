# Tutti managed application connections

The Linux workspace connects out to its configured HTTPS origin. The primary relay
keeps the authenticated control socket for that computer. A browser connects to
the same service. The relay checks both grants before joining them. The browser
and computer then authenticate each other and establish their encrypted channel
as usual. The relay forwards complete encrypted messages. Session identifiers,
prompts, approvals and results remain inside that channel.

## Negotiation

The host offers `"tuttiBridge":"v1"` in its signed-in control exchange only when
the native worker supports binary messages on the primary WSS connection. The
relay confirms the offer on `ready`. A normal application client can request
reuse by including the same field on `connect`. The relay answers with the usual
`joined` message. Older hosts, clients and services use a separate outbound
accept socket. Regional routes and dedicated bulk transfers also retain their
existing encrypted transport. Admission and identity checks apply on every path.

## Control socket frames

Control messages including renewals, profile updates and heartbeats remain text.
Each binary frame starts with an opcode byte and a nonzero 32-bit big-endian
device connection number. The relay assigns increasing numbers within one signed-in
connection and never reuses them. A number names one client, which can have many
chat sessions. The frame contains no network address, port or external target.

| Opcode | Direction     | Meaning                                                        |
| ------ | ------------- | -------------------------------------------------------------- |
| 1      | Relay to host | Open an admitted client                                        |
| 2      | Either        | Deliver one complete encrypted device message after the header |
| 3      | Either        | Close this client, without an acknowledgment                   |
| 4      | Either        | Restore eight messages of credit                               |

Only opcode 2 has a body. Each direction starts with 32 messages of credit per
client. The host returns credit on consumption and the relay after successful
client writes. Each host serves up to 32 shared clients, subject to the relay's
existing lower limits. Full shared capacity can use ordinary admission on a
separate connection. The host rotates its writer among ready clients and bounds
queued payloads to 8 MiB per client and 32 MiB per controller. A stalled client
has its own bounded queue. The relay checks token updates in order while the
existing grant remains subject to its original expiration and revocation.

A lost controller ends its shared connections. Clients reconnect and use the
existing application-level resume and request receipts. The relay never resends
a previous controller's traffic. A replaced host must authenticate again.
Membership changes and revoked credentials still close affected connections.

## Operation

Publish the complete source archive alongside the deployed service. The
standalone relay retains its upstream AGPL-3.0 license. No account data or
deployment credentials are needed to build the source or run its tests.

Upgrade the primary relay first, then the workspace and Web client. Expect a
brief reconnect during replacement. Set `TUTTI_RELAY_BRIDGE=0` on the primary
and restart it to decline all offers. An individual computer can opt out with
`TUTTI_WORKSPACE_BRIDGE=0` in its workspace service environment. Both switches
keep the managed relay policy in effect. Neither enables direct connections or
port forwarding. Restoring the prior relay binary also works with new clients.
