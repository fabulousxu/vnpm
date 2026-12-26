import Vnpm.Audit.Bulk
import Vnpm.CLI.AuditReport
import Vnpm.Install.Output
import Vnpm.Install.Command

namespace Vnpm.Install.QuickAudit

open Audit Graph Config CLI

def explicit (cfg : Layers) (key : String) := (cfg.find key).any (·.1 != .defaults)

def project (cfg : Layers) (hasPackage : Bool) :=
  cfg.string "location" == "project" || (!explicit cfg "location" && !cfg.flag "global" && hasPackage)

def allowed (cfg : Layers) (cmd : String) (hasPackage oneOff : Bool) :=
  cmd == "audit" ||
    (cfg.flag "audit" && (oneOff || cmd == "patch" ||
      (!["init","version"].contains cmd && (explicit cfg "audit" || (!cfg.isGlobal && project cfg hasPackage)))))

def enabled (cfg : Layers) (cmd : String) (hasPackage dry oneOff : Bool) :=
  !dry && allowed cfg cmd hasPackage oneOff

def warning (cfg : Layers) :=
  if cfg.isGlobal && cfg.flag "audit" && explicit cfg "audit" then
    Command.warning cfg "config" "includes both --global and --audit, which is currently unsupported."
  else ""

def selected (t : Tree) (names : List String) :=
  names.filterMap fun name => do
    let (_,path) ← t.opts.workspaces.find? (·.1 == name)
    let location := Config.Path.relative t.opts.root path
    guard (t.nodes.contains location)
    return location

/-- Quick audit uses the logical ideal inventory, scoped to named members.
    The explicit audit command separately handles --workspaces=false. -/
def scope (tree : Tree) (names : List String) (cfg : Layers) : Except Graph.Error Bulk.Scope := do
  let members := selected tree names
  let allowed ← if members.isEmpty then pure ({} : Locations)
    else Selection.workspaces tree members (cfg.flag "include-workspace-root")
  let links := Std.HashSet.ofList (tree.all.filterMap (·.link))
  let omitted := (Config.Dependencies.resolve cfg).omitTypes.map Value.render
  return {tree, links, allowed, omitted}

def exit (fix : Bool) (report : Option Report) (level : String) : UInt32 :=
  if fix then (report.map (·.exitCode level)).getD 0 else 0

def inventory (tree : Tree) (report : Report) : Report :=
  {report with flags := tree.order.map tree.flagsAt}

def countSize (s : Output.Summary) (size : Nat) (report : Option Report) :=
  {s with audited := if report.isSome then size else 0}

def count (s : Output.Summary) (tree : Tree) (report : Option Report) :=
  countSize s tree.order.length report

/-- Select the full or summary representation without constructing the unused one. -/
def jsonWith {α : Type} (full metadata : α → Json) (s : Output.Summary) (fix : Bool)
    (report : Option α) (pending : List Json) :=
  let doc := match report with
    | none => s.json
    | some r => s.json.set "audit" (if fix then full r else metadata r)
  if pending.isEmpty then doc else doc.set "unreviewedScripts" (.arr pending)

def json (s : Output.Summary) (fix : Bool) (report : Option Report) (pending : List Json) :=
  jsonWith Report.json Report.metadata s fix report pending

def detail (cfg : Layers) (fix : Bool) (report : Option Report) : Except String String := do
  let some r := report | return ""
  let text ← AuditReport.render cfg.stdoutColor r (if fix then "detail" else "install")
  return if text.isEmpty then "" else "\n" ++ text ++ "\n"

def output (cfg : Layers) (fix : Bool) (report : Option Report) (pending : List Json)
    (plan : Diff.Plan) (s : Output.Summary) (ms : Nat) (dry : Bool) : Except Result Result := do
  let exitCode := exit fix report (cfg.string "audit-level")
  if cfg.string "loglevel" == "silent" then return {exitCode}
  if cfg.flag "json" then return {exitCode, stdout := (json s fix report pending).render "  " ++ "\n"}
  let base := Output.display cfg plan s ms dry
  match detail cfg fix report with
  | .ok text => return {exitCode,stdout := base ++ text}
  | .error err => throw {commandError cfg "" err with stdout := base}

end Vnpm.Install.QuickAudit
