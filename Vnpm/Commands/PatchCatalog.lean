import Vnpm.Patch.Catalog
import Vnpm.Commands.Install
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

def strict (cfg : Layers) :=
  cfg.flag "strict-allow-scripts" && !cfg.flag "ignore-scripts" && !cfg.flag "dangerously-allow-all-scripts"

def retire (tx : Transaction.Session) (files : List String) : IO Unit := do
  for rel in files do
    if !(← Transaction.parents tx.root rel) then continue
    match ← Transaction.kind (tx.root / rel) with
    | none => continue
    | some .file => tx.retire rel
    | _ => throw (IO.userError ("Refusing to remove non-file patch: " ++ rel))

def write (tx : Transaction.Session) (pkg : Package.Document) (rules : List Selector)
    (extra : List Transaction.Write := []) : IO Unit := do
  let next := replace pkg.content rules
  let contents := (pkg.write? next).getD pkg.raw
  tx.write (extra ++ [⟨"package.json",some pkg.raw,contents⟩])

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
  let files ← match deletions root change with
    | .error e => return commandError cfg e.code e.message
    | .ok paths => pure paths
  try
    Transaction.withSession root fun tx => do
      if !strict cfg then retire tx files
      write tx pkg change.keep
    let r ← InstallCommand.run loaded doc []
    if strict cfg && r.exitCode == 0 then Transaction.withSession root (retire · files)
    return report cfg r change.report
  catch err => return commandError cfg "EPATCHUNSAFE" err.toString

end Vnpm.PatchCommand
