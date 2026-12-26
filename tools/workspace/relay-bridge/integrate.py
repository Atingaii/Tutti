"""Integrate Tutti's opt-in channels in a disposable standalone relay source tree."""

import hashlib
from pathlib import Path
import shutil
import sys

source = Path(__file__).resolve().parent
target = Path(sys.argv[1]).resolve() / "relay"
p = target / "relay.go"
if hashlib.sha256(p.read_bytes()).hexdigest() != "52d1983420f790237f2f1489a5fb84a08afdcb6b95bb332a4938ff3dbefad29a":
    sys.exit("Expected the pinned dual-origin 0.1.8 relay. Review the new source before integrating.")
text = p.read_text()


def once(before, after):
    global text
    if text.count(before) != 1:
        raise ValueError(before)
    text = text.replace(before, after)


once("type socket struct {", """type socket struct {
    workspaceOut chan frame
    bridge *hostBridge
    flow *deviceBridge""")
# Close admission before announcing permanent shutdown. A temporary Drain remains reversible.
once("r.active.Add(1)", """if r.stopped {
        r.mu.Unlock()
        closeBounded(conn, CloseGoingAway)
        return
    }
    r.active.Add(1)""")
once("func (r *Relay) Shutdown(ctx context.Context) {", """func (r *Relay) Shutdown(ctx context.Context) {
    r.mu.Lock()
    r.stopped = true
    r.mu.Unlock()""")
once("for r.Sockets() > 0 {", "for r.Stats().Devices > 0 {")
# Initialize the queue before launching the writer. Only hosts can negotiate it.
once('s.kind, s.state, s.origin, s.nonce =', '''s.workspaceOut=make(chan frame,bridgeCapacity)
        s.kind, s.state, s.origin, s.nonce =''')
once("s.trySend(websocket.MessageText, msgReady)", "s.welcome(data)")
once("r.hostMessage(s, typ, data)", """if typ==websocket.MessageBinary && s.state==ready && s.bridge!=nil {
            r.fromController(s,data)
            r.mu.Unlock()
            return
        }
        if len(data)>MaxMessage { r.end(s,CloseTooBig,CloseTooBig);r.mu.Unlock();return }
        r.hostMessage(s, typ, data)""")
# Keep the relay's original renewal validation, grant expiry and revocation logic.
# On a shared connection the controller reader must stay available for device data.
start = text.index("id, current, since := s.room.id, s.grant, r.revoked")
end = text.index('case ok && s.state == ready && message.Type == "profile":', start)
renewal = text[start:end]
body = renewal.replace("id, current, since := s.room.id, s.grant, r.revoked",
                       "id, current := s.room.id, s.grant").replace("message.Credential", "credential")
once(renewal, """
        if s.bridge != nil {
            r.enqueueRenewal(s, message.Credential)
        } else {
            r.renewController(s, message.Credential, r.revoked)
        }
    """)
text += """
// The caller holds r.mu. Admission can wait on the account service.
func (r *Relay) renewController(s *socket, credential string, since uint64) {
    """ + body + """
}
"""
once("token := NewToken()", """if r.attachBridge(s,host,own,connect.Features,data) {return}
    token := NewToken()""")
once("pair := s.pair", """if s.flow!=nil {
            if len(data)==0 {
                r.end(s,CloseMalformed,CloseNormal)
                r.mu.Unlock()
                return
            }
            r.mu.Unlock()
            s.offerBridge(data)
            return
        }
        pair := s.pair""")
once("delete(rm.hosts, s)", """delete(rm.hosts, s)
        if s.bridge!=nil {
            for _,d:= range s.bridge.streams { r.end(d,CloseOffline,CloseNormal) }
        }""")
once("delete(rm.devices, s)", "s.endBridge()\n        delete(rm.devices, s)")
once("defer close(s.written)\n\tfor {\n\t\tselect {", """defer close(s.written)
    for {
        if s.workspaceOut!=nil {
            select {
            case f:= <-s.out:
                if !s.writeFrame(f) {return}
                continue
            default:
            }
        }
        select {
        case f:= <-s.workspaceOut:
            if !s.writeBridge(f) { return }""")
once("\treturn true\n}\n\n// keepalive pings", """    if s.kind==kindDevice && f.typ==websocket.MessageBinary {
        s.deliveredBridge()
    }
    return true
}

// keepalive pings""")
p.write_text("// Tutti workspace extension to KettuAI/relay 0.1.8, 2026-12-26. See TUTTI.md.\n"+text)
for name in ["workspace.go", "workspace_test.go"]:
    shutil.copyfile(source / name, target / name)
