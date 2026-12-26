import Vnpm.Patch.Catalog
import Vnpm.Commands.PatchRollback
import Vnpm.Package.Format

namespace Vnpm.PatchCommand

open CLI Config Vnpm.Runtime Patch.Catalog Resolver.Patches

def actual (loaded : Loaded) : IO (Except Result Graph.Tree) := do
  let opts := {graphOptions loaded with root := loaded.paths.localPrefix}
  let lock : Lockfile.Options := {requested := (loaded.config.string "lockfile-version").toNat?}
  return (← loadActual opts lock).mapError (graphError loaded.config "patch" opts.root)

def list (loaded : Loaded) : IO Result := do
  let some pkg ← normalizedAt loaded.paths.localPrefix | return {}
  let rules := selectors pkg
  if rules.isEmpty then return {}
  match ← actual loaded with
  | .error e => return e
  | .ok tree => return {stdout := listing rules tree.all}

def parse (loaded : Loaded) (arg : String) : Except Result Package.Spec.Result :=
  (Package.Spec.parse ⟨loaded.ctx.cwd, loaded.ctx.home⟩ arg).mapError fun e =>
    commandError loaded.config e.code e.message

def retire (tx : Transaction.Session) (files : List String) : IO Unit := do
  for rel in files do
    if !(← Transaction.parents tx.root rel) then continue
    match ← Transaction.kind (tx.root / rel) with
    | none => continue
    | some .file => tx.retire rel
    | _ => throw (IO.userError ("Refusing to remove non-file patch: " ++ rel))

def manifest (pkg : Package.Document) (rules : List Selector) : Transaction.Write :=
  let next := replace pkg.content rules
  ⟨"package.json",some pkg.raw,(pkg.write? next).getD pkg.raw⟩

def reify (loaded : Loaded) (doc : CommandDoc) (policy : Lifecycle.Implicit.Snapshot) : IO Reification := do
  match ← Reify.prepare loaded doc [] with
  | .error e => return {result := e}
  | .ok ctx => observeReify loaded.config fun failed =>
    Reify.execute {ctx with access := policy.access, observer.rollbackFailed := failed}

/-- npm snapshots the manifest and any replaced patch, then restores
    them only for a strict script refusal. Preserve other command failures,
    including errors after a successful install, as originally reported. -/
def writeAndReify (cfg : Layers) (root : System.FilePath) (policy : Lifecycle.Implicit.Snapshot)
    (writes : List Transaction.Write) (removed : List String) (install : IO Reification)
    (restore : Transaction.Write → IO Unit) : IO Result := do
  -- Close the metadata session before handing control to scripts. A
  -- post-install signal must never strand a backup in the project.
  Transaction.withSession root fun tx => do
    retire tx (policy.early removed)
    tx.write writes
  let installed ← install
  let result ← recoverChange cfg root policy writes installed restore
  let after := policy.after removed (result.exitCode == 0)
  if !after.isEmpty then Transaction.withSession root (retire · after)
  return result

def applyChange (loaded : Loaded) (doc : CommandDoc) (policy : Lifecycle.Implicit.Snapshot)
    (pkg : Package.Document) (rules : List Selector) (removed : List String)
    (extra : List Transaction.Write := []) : IO Result :=
  let root : System.FilePath := loaded.paths.localPrefix
  writeAndReify loaded.config root policy (extra ++ [manifest pkg rules]) removed (reify loaded doc policy)
    fun write => Transaction.withSession root (·.restoreFiles [write])

def report (cfg : Layers) (r : Result) (line : String) : Result :=
  if r.exitCode != 0 then r
  else if cfg.flag "json" then {r with stdout := line ++ "\n" ++ r.stdout}
  else {r with stdout := r.stdout ++ line ++ "\n"}

def rm (loaded : Loaded) (doc : CommandDoc) (arg : String) : IO Result := do
  let root := loaded.paths.localPrefix
  let cfg := loaded.config
  let spec ← match parse loaded arg with
    | .error e => return e
    | .ok spec => pure spec
  let pkg ← match ← readDocument cfg root with
    | .error e => return e
    | .ok d => pure d
  let change := remove (selectors pkg.content) spec
  if change.removed.isEmpty then
    return commandError cfg "EPATCHNOTFOUND" s!"No registered patch found for \"{arg}\"."
  let policy ← match ← Reify.implicitPolicy loaded with
    | .error e => return e
    | .ok policy => pure policy
  let files ← match deletions root change with
    | .error e => return commandError cfg e.code e.message
    | .ok paths => pure paths
  try
    let r ← applyChange loaded doc policy pkg change.keep files
    return report cfg r change.report
  catch err => return commandError cfg "EPATCHUNSAFE" err.toString

end Vnpm.PatchCommand
