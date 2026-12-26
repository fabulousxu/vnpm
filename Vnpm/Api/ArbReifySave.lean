import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbOverrides
import Vnpm.Api.ArbLockSave
import Vnpm.Install.Save

namespace Vnpm.Api.ArbReifySave
open ArbDecision Install Package

/-- The host must finish a group before observing the next guard:
    applying an addition can change the live list of update names. -/
def requests : Tree String (List (Tree String (Option String))) :=
  .ask "all" (.leaf [.leaf (some "all")])
    (.leaf [.ask "added" (.leaf (some "added")) (.leaf none),
            .ask "named" (.leaf (some "named")) (.leaf none),
            .leaf (some "explicit")])

def encodeRequests (groups : List (Tree String (Option String))) : Json :=
  .obj [("steps",.arr (groups.map (·.encode id (fun op => (op.map Json.str).getD .null))))]

def requestPlan := requests.encode id encodeRequests

def proceed := anyOf [["requested","local","write"]]
def direct := anyOf [["notRoot","parent","atRoot","named","mutable"]]
def edit := anyOf [["present","top"]]
def mirror : Tree String Bool :=
  .ask "declared" (anyOf [["primary"],["local"],["disjoint"]]) (.leaf false)
def source : Tree String String :=
  .ask "registry" (.leaf "registry")
    (.ask "hosted" (.ask "https" (.leaf "https") (.leaf "shortcut"))
      (.ask "local" (.ask "workspace" (.leaf "version") (.leaf "file")) (.leaf "original")))
def drop := anyOf [["prod","optional"]]
def formatting := anyOf [["enabled","indent"]]
def extras := ["bundleDependencies", "patchedDependencies"]

def rules : Json := .obj [
  ("requests",requestPlan),
  ("proceed",proceed.encode id Json.bool), ("direct",direct.encode id Json.bool),
  ("edit",edit.encode id Json.bool), ("mirror",mirror.encode id Json.bool),
  ("source",source.encode id Json.str), ("drop",drop.encode id Json.bool),
  ("formatting",formatting.encode id Json.bool),
  ("groups",.arr (Update.depTypes.map Json.str)), ("extras",.arr (extras.map Json.str)),
  ("secondary",.arr [.str Dependencies.SaveType.peer.field,.str Dependencies.SaveType.optional.field]),
  ("timer",.str "reify:save"), ("indent",.str "  ")]

def exact (spec ver : String) : Bool :=
  (SemVer.Range.parse ver).any (Save.pinnedBy spec)

def checked (order : Option NameOrder.Table) (original pkg : Json) : Result :=
  match Save.checkedManifest order original pkg with
  | some result => .ok result
  | none => .error invalid

def ranked (original pkg reply : Json) : Result :=
  match NameOrder.table? (Update.dependencyNames pkg) reply with
  | some table => checked (some table) original pkg
  | none => .error invalid

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "exact",.str spec,.str ver] => .ok (.bool (exact spec ver))
  | .arr [.str "registry",.str pre,.str ver,.str raw,.str name,.str pkg,.bool range] =>
    .ok (.str (Save.registrySpec pre ver raw name pkg range))
  | .arr [.str "preferred",.str pre,.str ver] => .ok (.str (Dependencies.preferred pre ver))
  | .arr [.str "intersects",.str spec,.str old] => ArbOverrides.intersection spec old
  | .arr [.str "manifest",.obj original,.obj pkg] =>
    checked none (.obj original) (.obj pkg)
  | .arr [.str "manifest",.obj original,.obj pkg,reply] =>
    ranked (.obj original) (.obj pkg) reply
  | _ => .error invalid

end Vnpm.Api.ArbReifySave
