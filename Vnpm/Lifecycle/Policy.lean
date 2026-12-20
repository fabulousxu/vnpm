import Vnpm.Config.Layers
import Vnpm.SemVer.Version

namespace Vnpm.Lifecycle.Policy

open Config

def parseList (entries : List String) : List String :=
  ((entries.flatMap (·.splitOn ",")).map SemVer.trim).filter (!·.isEmpty)

def entriesAt (cfg : Layers) (src : Source) : List String :=
  parseList (((cfg.atSource src).bindings.filterMap fun (name, value) => do
    guard (name == "allow-scripts")
    let .text text := value | none
    return text).reverse)

def projectConflict (cfg : Layers) : Bool :=
  !cfg.isGlobal && (![Source.cli, .env].all (fun src => (entriesAt cfg src).isEmpty))

def projectMessage :=
  "--allow-scripts is not allowed in project-scoped installs. " ++
    "Add the entries to the \"allowScripts\" field in package.json, or to .npmrc, instead."

def checkWorkspace (cfg : Layers) (filters : List String) : Bool :=
  cfg.flag "workspaces-update" && !filters.isEmpty && cfg.flag "strict-allow-scripts" &&
    !(cfg.flag "ignore-scripts") && !(cfg.flag "dangerously-allow-all-scripts")

end Vnpm.Lifecycle.Policy
