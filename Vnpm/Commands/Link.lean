import Vnpm.Install.Link
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.LinkCommand

open CLI Config Vnpm.Runtime Install.Link

def register (loaded : Loaded) (doc : CommandDoc) (add : List String) (bare : Bool) : IO Result := do
  let globalLoaded := {loaded with config := config loaded.config true}
  let ctx ← match ← Reify.prepare globalLoaded doc [] with
    | .error e => return e
    | .ok ctx => pure ctx
  let change := {ctx.change with add, workspaces := [], includeRoot := false}
  Reify.execute {ctx with change, settings.prune := bare}

def lookupName (cfg : Layers) (arg : Package.Spec.Result) : IO (Except Result String) := do
  let mut name := arg.request.name
  if let .path file := arg.source then
    if !file.archive then
      match ← readDocument cfg file.fetch with
      | .error e => return .error e
      | .ok doc => name := (doc.content.get "name").string?
  let some value := name |
    return .error (commandError cfg "ERR_INVALID_ARG_TYPE"
      "The \"paths[2]\" argument must be of type string. Received undefined")
  return .ok value

def forward (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let modules := loaded.paths.modules true
  let root := Path.parent modules
  let .ok dir ← (IO.FS.realPath root).toBaseIO |
    let prior ← (IO.FS.realPath (Path.parent root)).toBaseIO
    let reported := (prior.toOption.map fun f => (f / "lib").toString).getD root
    let e := ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{reported}'"⟩
    return graphError cfg doc.path reported e
  let children ← Actual.childNames dir.toString
  let specCtx := Package.Spec.Context.mk loaded.ctx.cwd loaded.ctx.home
  let specs ← match args.mapM (Package.Spec.parse specCtx) with
    | .error e => return commandError cfg e.code e.message
    | .ok specs => pure specs
  let need := missing children specs
  let mut notices := ""
  if !need.isEmpty then
    let r ← register loaded doc (need.map (·.request.raw)) false
    if r.exitCode != 0 then return r
    notices := r.stderr
  let mut add := #[]
  let mut authorized := Install.GlobalLayout.directories specCtx args
  for spec in specs do
    let name ← match ← lookupName cfg spec with
      | .error e => return Reify.attach e notices
      | .ok name => pure name
    let some file := slot modules name |
      if name.isEmpty then
        if let .error e ← readDocument cfg modules then return Reify.attach e notices
      return Reify.attach (commandError cfg "EINVALIDPACKAGENAME" ("Unsafe link name: " ++ name)) notices
    -- The incoming package is a directory. npm resolves a link chain
    -- before writing file: and calculating the local link text.
    let real := (← (IO.FS.realPath file).toBaseIO).toOption.map (·.toString)
    authorized := file :: authorized
    add := add.push ("file:" ++ real.getD file)
  let ctx ← match ← Reify.prepare loaded doc [] with
    | .error e => return Reify.attach e notices
    | .ok ctx => pure ctx
  let job := {ctx with change.add := add.toList, settings := localSettings cfg ctx.settings, linkRoots := authorized}
  return Reify.attach (← Reify.execute job) notices

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if cfg.isGlobal then
    return commandError cfg "ELINKGLOBAL" "link should never be --global.\nPlease re-run this command with --local"
  let loaded := {loaded with config := config cfg false}
  let filtered := requested loaded.ctx.cwd loaded.paths.localPrefix args
  let packages ← match ← targets loaded false true with
    | .error e => return e
    | .ok ts => pure ts
  if filtered.isEmpty then
    return ← register loaded doc (packages.map (fun p => "file:" ++ p.path)) true
  forward loaded doc filtered

end Vnpm.LinkCommand
