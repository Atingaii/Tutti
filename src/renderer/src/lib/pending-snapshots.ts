// Each read replaces the previous read of its scope. A push during the read only
// supersedes the affected entries, including removals of previously unknown ids.
export class PendingSnapshots<Scope, Id = string> {
  private readonly reads = new Map<Scope, Set<Id>>()

  begin(scope: Scope): ReadonlySet<Id> {
    const changed = new Set<Id>()
    this.reads.set(scope, changed)
    return changed
  }

  changed(scope: Scope, id: Id): void {
    this.reads.get(scope)?.add(id)
  }

  finish(scope: Scope, read: ReadonlySet<Id>): boolean {
    return this.reads.get(scope) === read && this.reads.delete(scope)
  }

  close(scope: Scope): void {
    this.reads.delete(scope)
  }
}
