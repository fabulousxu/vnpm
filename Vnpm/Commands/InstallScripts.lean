import Vnpm.CLI.Approval
import Vnpm.Runtime.Review
import Vnpm.Runtime.Write
import Vnpm.Runtime.Script

namespace Vnpm.InstallScripts

open CLI Config Vnpm.Runtime Lifecycle.ScriptIdentity Lifecycle.Approval

def actual (loaded : Loaded) (name : String) : IO (Except Result Graph.Tree) := do
  let opts := {graphOptions loaded with root := loaded.paths.localPrefix}
  let lock : Lockfile.Options := {requested := (loaded.config.string "lockfile-version").toNat?}
  return (← loadActual opts lock (inventory := true)).mapError (graphError loaded.config name opts.root)

def existing (pkg : Package.Document) : Json.Fields :=
  match pkg.content.get "allowScripts" with
  | .obj fields => fields
  | .arr entries => Package.Update.entries (.arr entries)
  | _ => []

def save (cfg : Layers) (pkg : Package.Document) (next : Option Json) : IO (Option Result) := do
  let data := pkg.content.assign "allowScripts" next
  if let some text := pkg.write? data then
    try updateFile pkg.path pkg.raw text
    catch err => return some (commandError cfg "" err.toString)
  return none

def prune (loaded : Loaded) : IO Result := do
  let cfg := loaded.config
  let pkg ← match ← readDocument cfg loaded.paths.localPrefix with
    | .error e => return e
    | .ok pkg => pure pkg
  let fields := existing pkg
  if fields.isEmpty then return Approval.pruned cfg []
  let tree ← match ← actual loaded "install-scripts" with
    | .error e => return e
    | .ok t => pure t
  let entries ← Review.collect tree {} true
  let ctx := Package.Spec.Context.mk loaded.ctx.cwd loaded.ctx.home
  let (keep,removed) := Lifecycle.Review.prune ctx entries fields
  if !removed.isEmpty && !cfg.flag "dry-run" then
    let next := if keep.isEmpty then none else some (Json.obj keep)
    if let some e ← save cfg pkg next then return e
  return Approval.pruned cfg removed

def write (loaded : Loaded) (doc : CommandDoc) (grant : Bool)
    (nodes : List (Graph.Node × Subject)) (args : List String) : IO Result := do
  let cfg := loaded.config
  let (groups,warnings) := group nodes
  let warn := Install.Command.warning cfg doc.path
  Script.diagnostic (String.join (warnings.map warn))
  if groups.isEmpty && !args.isEmpty then
    return commandError cfg "ENOMATCH" ("No installed packages match: " ++ String.intercalate ", " args)
  let pkg ← match ← readDocument cfg loaded.paths.localPrefix with
    | .error e => return e
    | .ok pkg => pure pkg
  let pin := cfg.get "allow-scripts-pin" != some (.flag false)
  let out := update groups (existing pkg) grant pin
  Script.diagnostic (String.join (out.warnings.map warn))
  -- Only the prune subcommand interprets dry-run.
  if !groups.isEmpty then
    if let some e ← save cfg pkg (some (.obj out.entries)) then return e
  return Approval.changes cfg out.summaries grant

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let req ← match Approval.parse cfg doc args with
    | .error err => return err
    | .ok req => pure req
  if req.mode == .prune then return ← prune loaded
  let policy ← match ← Review.configure loaded with
    | .error e => return e
    | .ok p => pure p
  Script.diagnostic (Review.warnings cfg policy)
  let tree ← match ← actual loaded doc.path with
    | .error e => return e
    | .ok tree => pure tree
  let options := {Review.options cfg policy with includeIgnored := true}
  let unreviewed ← Review.collect tree options
  if req.mode == .list || (req.all && unreviewed.isEmpty) then return Approval.listing cfg unreviewed
  let grant := req.mode == .approve
  if req.all then
    return ← write loaded doc grant (unreviewed.map fun e => (e.node,e.identity)) []
  let idx := linkIndex tree
  let found := Lifecycle.Approval.select tree idx req.args
  if !found.missing.isEmpty then
    return commandError cfg "ENOMATCH" ("No installed packages match: " ++ String.intercalate ", " found.missing)
  write loaded doc grant (found.nodes.map fun n => (n,subject tree idx n)) req.args

end Vnpm.InstallScripts
