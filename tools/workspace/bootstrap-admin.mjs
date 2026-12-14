// Run locally as the owner of the account database, after its first migration.
import { DatabaseSync } from 'node:sqlite'
import { readFileSync, statSync } from 'node:fs'

const file = process.env.TUTTI_WORKSPACE_STORE
if (!file || !statSync(file).isFile() || statSync(file).mode & 0o077)
  throw new Error('Expected an existing private account store')
const email = readFileSync(0, 'utf8').trim().toLowerCase()
if (!email) throw new Error('Provide the verified account address on stdin')
const db = new DatabaseSync(file)
try {
  db.exec('PRAGMA busy_timeout=1000;BEGIN IMMEDIATE')
  const member = db
    .prepare(
      `SELECT m.account_id AS id,m.role FROM accounts a JOIN recovery_mailboxes r
 ON a.id=r.account_id AND a.email=r.email JOIN workspace_members m ON a.id=m.account_id
 WHERE a.email=? AND m.disabled=0`,
    )
    .get(email)
  if (!member) throw new Error('No active verified member matched')
  if (member.role !== 'admin') {
    if (db.prepare("SELECT 1 FROM workspace_members WHERE role='admin' AND disabled=0").get())
      throw new Error('Use the admin panel to grant further roles')
    db.prepare("UPDATE workspace_members SET role='admin' WHERE account_id=?").run(member.id)
    db.prepare(
      "INSERT INTO workspace_audit(at,actor,action,target) VALUES (?,'bootstrap','bootstrap',?)",
    ).run(Date.now(), member.id)
  }
  db.exec('COMMIT')
  console.log('Verified administrator role')
} finally {
  db.close()
}
