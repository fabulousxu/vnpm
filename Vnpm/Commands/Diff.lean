import Vnpm.Runtime.Diff

namespace Vnpm.DiffCommand

open Config CLI Vnpm.Runtime HttpClient DiffSource

def resolve (cl : Client) (plan : Diff.Plan) : Run (String × String) := do
  match plan with
  | .direct src dst => return (src, dst)
  | .wanted src req range =>
    let packet ← checked (← cl.preferOnline.packument req false)
    note packet.notice
    let opts := Registry.ReleasePolicy.direct cl.cfg (← DiskCache.clock) cl.platform.node
    match Registry.Pick.pick packet.data range opts with
    | .error e => throw (commandError cl.cfg e.code e.message)
    | .ok pkg => return (src, req.name.getD "undefined" ++ "@" ++ pkg.text "version")

def one (loaded : Loaded) (cl : Client) (doc : CommandDoc) (dir : String)
    (specs paths : List String) (session : Script.Session) (entries : Json.Fields) : Run String := do
  let cfg := cl.cfg
  let ctx : Package.Spec.Context := ⟨loaded.ctx.cwd, loaded.ctx.home⟩
  let top := if cfg.isGlobal then Path.parent (loaded.paths.modules true) else dir
  let root := (← readDocument cfg dir).toOption.map (·.content)
  -- lib/commands/diff.js treats a failed inventory lookup as no installation.
  let tree ← if specs.isEmpty then pure none else do
    let opts := {graphOptions loaded with root := top}
    pure (← loadActual opts).toOption
  let project : Diff.Project := ⟨ctx, dir, cfg.string "tag", root, tree⟩
  let plan ← match Diff.plan project specs with
    | .ok plan => pure plan
    | .error e =>
      if e.code == "EUSAGE" then throw (usageError cfg doc "" e.message)
      throw (commandError cfg e.code e.message)
  let (src, dst) ← resolve cl plan
  let sourceCtx := {ctx with base := top}
  let left ← DiffSource.manifest cl (← DiffSource.parse cfg sourceCtx src)
  let right ← DiffSource.manifest cl (← DiffSource.parse cfg sourceCtx dst)
  let base := ⟨loaded.paths.localPrefix,ctx.home⟩
  let direct := Lifecycle.Prepare.explicitDirs ctx dir specs
  let scripts : DiffSource.Scripts := ⟨loaded,session,Lifecycle.Prepare.policy cfg base entries direct⟩
  let (a,b) ← DiffSource.pair cl sourceCtx top scripts left right
  let version := fun m : Manifest => m.pkg.text "version" "undefined"
  match Diff.compareFiles (Diff.options cfg) (version left) (version right) a b paths with
  | .error reason => throw (commandError cfg "EDIFF" reason)
  | .ok patch => return patch ++ "\n"

def run (loaded : Loaded) (doc : CommandDoc) (paths : List String) : IO Result := do
  let cfg := loaded.config
  let specs := ((cfg.values "diff").map Value.render).filter (!·.isEmpty)
  let members ← match ← targets loaded with
    | .error e => return e
    | .ok values => pure values
  if specs.length > 2 then return usageError cfg doc "" Diff.tooMany.message
  let cl ← match ← HttpClient.client loaded "diff" with
    | .ok c => pure c
    | .error err => return commandError cfg err.code err.message
  let session ← Script.session "diff"
  -- diff is not a project install. Do not let install-only command line
  -- grants lift an explicit refusal in the project manifest.
  let localCfg := [Source.cli,.env].foldl (fun config src =>
    let layer := config.atSource src
    config.set src {layer with bindings := layer.bindings.filter (·.1 != "allow-scripts")}) cfg
  let entries ← match ← Review.configure {loaded with config := localCfg} with
    | .ok grants => pure grants.entries
    | .error err => return err
  let mut stdout := ""
  let mut stderr := ""
  for target in members do
    let dir := if cfg.isGlobal then loaded.paths.base true else target.path
    let (result, notices) ← (one loaded cl doc dir specs paths session entries).run.run ""
    stderr := stderr ++ notices
    match result with
    | .ok patch => stdout := stdout ++ patch
    | .error e => return {e with stderr := stderr ++ e.stderr, stdout := stdout ++ e.stdout}
  return {stdout, stderr}

end Vnpm.DiffCommand
