import Vnpm.Config.Layers
import Vnpm.SemVer.Version

namespace Vnpm.Lifecycle.Policy

open Config

def parseList (entries : List String) : List String :=
  ((entries.flatMap (·.splitOn ",")).map SemVer.trim).filter (!·.isEmpty)

/-- Layer bindings are newest first, while a single list value already
    preserves declaration order. Only direct string elements participate. -/
def parts (entry : String × Value) : List String :=
  if entry.1 == "allow-scripts" then
    entry.2.values.filterMap fun
      | .text text => some text
      | _ => none
  else []

def entriesAt (cfg : Layers) (src : Source) : List String :=
  parseList ((cfg.atSource src).bindings.reverse.flatMap parts)

def projectConflict (cfg : Layers) : Bool :=
  !cfg.isGlobal && (![Source.cli, .env].all (fun src => (entriesAt cfg src).isEmpty))

def projectMessage :=
  "--allow-scripts is not allowed in project-scoped installs. " ++
    "Add the entries to the \"allowScripts\" field in package.json, or to .npmrc, instead."

def checkWorkspace (cfg : Layers) (filters : List String) : Bool :=
  cfg.flag "workspaces-update" && !filters.isEmpty && cfg.flag "strict-allow-scripts" &&
    !(cfg.flag "ignore-scripts") && !(cfg.flag "dangerously-allow-all-scripts")

end Vnpm.Lifecycle.Policy
