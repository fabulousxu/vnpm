import Vnpm.Lifecycle.ScriptIdentity
import Vnpm.Lifecycle.Policy

namespace Vnpm.Lifecycle.AllowScripts

open Package Config ScriptIdentity

def rejection (ctx : Spec.Context) (key : String) : Option String := Id.run do
  let label := "\"" ++ redact key ++ "\""
  let .ok spec := Spec.parse ctx key | return some ("ignoring unparseable entry " ++ label)
  let msg := "ignoring " ++ label ++ " — "
  match spec.source with
  | .registry (.tag _) =>
    return some (msg ++ "dist-tag specs (@latest, @next, ...) are not allowed; " ++
      "use exact versions joined by \"||\", or the bare package name, instead")
  | .registry (.range _) =>
    let raw := SemVer.trim spec.request.rawSpec
    if !bare raw && !exact raw then
      return some (msg ++ "semver ranges (^, ~, >=, <) are not allowed; " ++
        "use exact versions joined by \"||\" instead")
    return none
  | _ => return none

structure Validated where
  entries : Json.Fields := []
  warnings : List String := []
  deriving BEq, Repr

def validate (ctx : Spec.Context) (label : String) (fields : Json.Fields) : Validated :=
  fields.foldr (fun (key,value) state =>
    match rejection ctx key with
    | some msg => {state with warnings := (label ++ ": " ++ msg) :: state.warnings}
    | none => {state with entries := (key,value) :: state.entries}) {}

def fromConfig (cfg : Layers) (sources : List Config.Source) : Json.Fields := Id.run do
  for src in sources do
    let names := Policy.entriesAt cfg src
    if !names.isEmpty then
      return (Json.object (names.map (·,Json.bool true))).fields
  return []

structure Resolution extends Validated where
  source : Option String := none
  deriving BEq, Repr

def select (cli manifest rc : Validated) : Resolution :=
  let warnings := cli.warnings ++ manifest.warnings ++ rc.warnings
  let overridden := fun reason => if rc.entries.isEmpty then warnings else
    warnings ++ [".npmrc allow-scripts setting is being ignored because " ++ reason]
  if !cli.entries.isEmpty then
    {entries := cli.entries, source := some "cli"
     warnings := overridden "--allow-scripts was passed on the command line"}
  else if !manifest.entries.isEmpty then
    {entries := manifest.entries, source := some "package.json"
     warnings := overridden "package.json declares its own allowScripts field"}
  else
    {entries := rc.entries, source := if rc.entries.isEmpty then none else some ".npmrc", warnings}

/-- Resolve whole policies, never merge inherited grants into a project policy. -/
def resolve (ctx : Spec.Context) (cfg : Layers) (pkg : Json) (skipProject := false) :
    Except String Resolution := do
  if !skipProject && Policy.projectConflict cfg then throw Policy.projectMessage
  let data := pkg.get "allowScripts"
  let fields := if cfg.isGlobal || skipProject then [] else match data with
    | .obj xs => xs
    | .arr _ => Update.entries data
    | _ => []
  let cli := fromConfig cfg [.cli,.env]
  let rc := fromConfig cfg [.project,.user,.global,.builtin]
  return select (validate ctx "CLI flag" cli) (validate ctx "package.json" fields)
    (validate ctx ".npmrc" rc)

def hit (s : Subject) (deny : Bool) (entry : String × Json) : Bool :=
  match entry.2 with
  | .bool enabled => enabled == !deny && matchesKey s entry.1 deny
  | _ => false

/-- An explicit denial wins even when a broader grant precedes it.
    None means unreviewed. It is distinct from an explicit denial. -/
def verdict (s : Subject) (entries : Json.Fields) : Option Bool :=
  if s.bundled then none
  else if entries.any (hit s true) then some false
  else if entries.any (hit s false) then some true
  else none

end Vnpm.Lifecycle.AllowScripts
