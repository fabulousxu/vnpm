import Vnpm.Lifecycle.Approval
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI.Approval

open Config Lifecycle.Review Lifecycle.Approval

inductive Mode where
  | list | approve | deny | prune
  deriving DecidableEq, Repr

structure Request where
  mode : Mode
  args : List String := []
  all : Bool := false
  deriving Repr

def parse (cfg : Layers) (doc : CommandDoc) (args : List String) : Except Result Request := do
  let fail := fun why => usageError cfg doc "" why
  let (mode,rest) ← match doc.path,args with
    | "approve-scripts",_ => pure (Mode.approve,args)
    | "deny-scripts",_ => pure (Mode.deny,args)
    | _,"approve" :: rest => pure (Mode.approve,rest)
    | _,"deny" :: rest => pure (Mode.deny,rest)
    | _,"prune" :: rest => pure (Mode.prune,rest)
    | _,"ls" :: rest | _,"list" :: rest => pure (Mode.list,rest)
    | _,sub :: _ => throw (fail (if sub.isEmpty then "" else "`" ++ sub ++ "` is not a recognized subcommand."))
    | _,[] => throw (fail "")
  if cfg.isGlobal then
    throw (commandError cfg "EGLOBAL" ("`npm " ++ doc.path ++ "` does not work for global installs"))
  let all := cfg.flag "all"
  let pending := doc.path != "install-scripts" && cfg.flag "allow-scripts-pending"
  if mode == .prune || mode == .list || pending then
    if !rest.isEmpty || all then
      let what := if mode == .prune then "`npm install-scripts prune`"
        else if mode == .list then "`npm install-scripts ls`" else "`--allow-scripts-pending`"
      throw (fail (what ++ " cannot be combined with positional arguments or `--all`."))
    if mode == .deny then
      throw (fail ("`npm deny-scripts --allow-scripts-pending` is not supported; " ++
        "run `npm install-scripts ls` to list unreviewed packages."))
    return {mode := if mode == .prune then .prune else .list}
  if rest.isEmpty && !all then throw (fail "")
  return ⟨mode,rest,all⟩

def summary (items : List Summary) : Json :=
  let change := fun (c : Change) => Json.obj [("key",.str c.key),("change",.str c.kind)]
  .obj [("allowScripts",.arr (items.map fun s =>
    .obj [("name",.str s.name),("changes",.arr (s.changes.map change))]))]

def pendingGroups (entries : List Entry) : List Summary := Id.run do
  let mut order := []
  let mut groups : Graph.Map (List Change) := {}
  for e in entries do
    let (name,v) := e.display
    let name := if name.isEmpty then "<unknown>" else name
    if !groups.contains name then order := name :: order
    groups := groups.insert name (⟨label name v,"pending"⟩ :: groups[name]?.getD [])
  return order.reverse.map fun name => ⟨name,(groups[name]?.getD []).reverse⟩

def listing (cfg : Layers) (entries : List Entry) : Result := Id.run do
  if cfg.flag "json" then return .output ((summary (pendingGroups entries)).render "  ")
  if entries.isEmpty then return .output "No packages with unreviewed install scripts."
  let count := entries.length
  let header := toString count ++ (if count == 1 then " package has" else " packages have") ++
    " install scripts blocked because they are not covered by allowScripts:"
  let rows := entries.map fun e =>
    let (name,v) := e.display
    "  " ++ label name v ++ " (" ++ describe e.scripts ++ ")"
  let footer := "Run `npm install-scripts approve <pkg>` to allow, or `npm install-scripts deny <pkg>` to deny."
  return .output (String.intercalate "\n" (header :: rows ++ ["",footer]))

def changes (cfg : Layers) (items : List Summary) (grant : Bool) : Result := Id.run do
  if cfg.flag "json" then return .output ((summary items).render "  ")
  let verb := if grant then "Approved" else "Denied"
  let lines := items.flatMap fun item =>
    if item.changes.isEmpty then [] else
      (verb ++ " " ++ item.name ++ ":") :: item.changes.map (fun c => "  " ++ c.kind ++ " " ++ c.key)
  if lines.isEmpty then
    return .output ("Nothing to " ++ (if grant then "approve" else "deny") ++ "; allowScripts unchanged.")
  return .output (String.intercalate "\n" lines)

def pruned (cfg : Layers) (removed : List Removal) : Result := Id.run do
  let dry := cfg.flag "dry-run"
  if cfg.flag "json" then
    let rows := removed.map fun r =>
      let why := if r.why == .absent then "not-installed" else "no-scripts"
      Json.obj [("key",.str r.key),("value",r.value),("reason",.str why)]
    let data := Json.obj [("allowScripts",.obj [("removed",.arr rows),("dryRun",.bool dry)])]
    return .output (data.render "  ")
  if removed.isEmpty then return .output "No unused allowScripts entries."
  let noun := if removed.length == 1 then "entry" else "entries"
  let lead := (if dry then "Would remove " else "Removed ") ++ toString removed.length ++
    " unused allowScripts " ++ noun ++ ":"
  let rows := removed.map fun r => "  " ++ r.key ++
    (if r.why == .absent then " (package not installed)" else " (no install scripts)")
  return .output (String.intercalate "\n" (lead :: rows))

end Vnpm.CLI.Approval
