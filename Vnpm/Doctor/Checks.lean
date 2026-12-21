import Vnpm.CLI.Diagnostics
import Vnpm.SemVer.RangeParse
import Vnpm.Package.Update

namespace Vnpm.Doctor

inductive Check
  | ping | npm | node | registry | git | bin
  | cachePermission | localModules | globalModules | localBin | globalBin | verify
  deriving Repr, BEq, DecidableEq, Inhabited

def checks : List Check := [
  .ping, .npm, .node, .registry, .git, .bin, .cachePermission, .localModules,
  .globalModules, .localBin, .globalBin, .verify]

def Check.title : Check → String
  | .ping => "Connecting to the registry"
  | .npm => "Checking npm version"
  | .node => "Checking node version"
  | .registry => "Checking configured npm registry"
  | .git => "Checking for git executable in PATH"
  | .bin => "Checking for global bin folder in PATH"
  | .cachePermission => "Checking permissions on cached files (this may take awhile)"
  | .localModules => "Checking permissions on local node_modules (this may take awhile)"
  | .globalModules => "Checking permissions on global node_modules (this may take awhile)"
  | .localBin => "Checking permissions on local bin folder"
  | .globalBin => "Checking permissions on global bin folder"
  | .verify => "Verifying cache contents (this may take awhile)"

def Check.groups : Check → List String
  | .ping => ["connection", "ping", "registry"]
  | .npm | .node => ["versions"]
  | .registry => ["registry"]
  | .git | .bin => ["environment"]
  | .cachePermission => ["permissions", "cache"]
  | .localModules | .globalModules | .localBin | .globalBin => ["permissions"]
  | .verify => ["cache"]

def Check.posix : Check → Bool
  | .cachePermission | .localModules | .globalModules | .localBin | .globalBin | .verify => true
  | _ => false

def actions (args : List String) (windows : Bool) : List Check :=
  checks.filter fun c => !(windows && c.posix) && (args.isEmpty || args.any (c.groups.contains ·))

abbrev Outcome := Except String String

structure Report where
  check : Check
  outcome : Outcome
  log : String := ""

def Report.render (r : Report) (color : Bool) : String :=
  let paint := fun code => CLI.paint color code "39"
  let text := match r.outcome with
    | .ok detail => paint "32" "Ok" ++ if detail.isEmpty then "" else "\n" ++ detail
    | .error reason => paint "31" "Not ok" ++ "\n" ++ paint "36" reason
  r.check.title ++ "\n" ++ text ++ "\n\n"

def summary (cfg : Config.Layers) (reports : List Report) : CLI.Result :=
  let silent := cfg.string "loglevel" == "silent"
  let err := if reports.all (·.outcome.isOk) then ({} : CLI.Result) else
    CLI.commandError cfg "" (if silent then
      "Some problems found. Check logs or disable silent mode for recommendations."
      else "Some problems found. See above for recommendations.")
  let output := if silent then "" else String.join (reports.map (·.render (cfg.string "color" == "always")))
  {err with stdout := output ++ err.stdout, stderr := String.join (reports.map (·.log)) ++ err.stderr}

def newer (a b : String) : Bool :=
  match SemVer.parse a, SemVer.parse b with
  | some x, some y => SemVer.cmp x y == .gt
  | _, _ => false

def highest (versions : List String) : String :=
  versions.foldl (fun best v => if newer v best then v else best) "0.0.0"

def recommend (current : String) (data : List Json) : String :=
  let series := SemVer.Range.parse ("^" ++ current)
  let lts := highest ((data.filter (fun r => Package.Update.truthy (r.get "lts"))).map (·.text "version"))
  let same := highest ((data.map (·.text "version")).filter fun v => series.any (·.satisfies v))
  if newer same lts then same else lts

def nodeVersion (current : String) (data : Json) : Outcome := do
  let .arr releases := data | throw "TypeError: data is not iterable"
  let selected := recommend current releases
  if newer selected current then throw s!"Use node {selected} (current: {current})"
  return s!"current: {current}, recommended: {selected}"

def npmVersion (current latest : String) : Outcome :=
  if newer latest current then .error s!"Use npm v{latest}"
  else .ok s!"current: v{current}, latest: v{latest}"

def registry (url : String) : Outcome :=
  let defaultUrl := "https://registry.npmjs.org/"
  if url == defaultUrl then .ok ("using default registry (" ++ defaultUrl ++ ")")
  else .error ("Try `npm config set registry=" ++ defaultUrl ++ "`")

def nodeKeys : List String := ["cache", "offline", "prefer-offline", "prefer-online", "cafile",
  "fetch-timeout", "fetch-retries", "fetch-retry-factor", "fetch-retry-mintimeout", "fetch-retry-maxtimeout"]

/-- The Node.js release index is independent of the registry, even when the
    caller has configured credentials under nodejs.org. -/
def nodeConfig (cfg : Config.Layers) : Config.Layers :=
  {atSource := fun source => {bindings := (cfg.atSource source).bindings.filter (nodeKeys.contains ·.1)}}

end Vnpm.Doctor
