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

/-- The adapter executes this list against the live package. In the
    explicit case the choice, lookup and subsequent production check
    read saveType separately, with the assignment between the last two. -/
structure Assignment where
  field : Option Dependencies.SaveType
  condition : String
  erase : Bool := false
  remember : Bool := false

def Assignment.encode (a : Assignment) : Json :=
  .obj [("field", (a.field.map (Json.str ∘ Dependencies.SaveType.field)).getD .null),
        ("condition", .str a.condition), ("erase", .bool a.erase), ("remember", .bool a.remember)]

def typed : List Assignment := [
  {field := none, condition := "always"},
  {field := some .optional, condition := "drop", erase := true}]

def inferred : List Assignment := [
  {field := some .prod, condition := "present"},
  {field := some .dev, condition := "present", remember := true},
  {field := some .peer, condition := "mirror"},
  {field := some .optional, condition := "mirror"}]

def instructions (items : List Assignment) : Json :=
  .obj [("steps", .arr (items.map Assignment.encode))]

def assignment : Tree String (List Assignment) := .ask "typed" (.leaf typed) (.leaf inferred)

def readFields :=
  [Dependencies.SaveType.prod.field, Dependencies.SaveType.dev.field,
   Dependencies.SaveType.optional.field, Dependencies.SaveType.peer.field] ++ extras

def rules : Json := .obj [
  ("requests",requestPlan),
  ("proceed",proceed.encode id Json.bool), ("direct",direct.encode id Json.bool),
  ("edit",edit.encode id Json.bool), ("mirror",mirror.encode id Json.bool),
  ("source",source.encode id Json.str), ("drop",drop.encode id Json.bool),
  ("formatting",formatting.encode id Json.bool),
  ("groups",.arr (Update.depTypes.map Json.str)), ("extras",.arr (extras.map Json.str)),
  ("assignment", assignment.encode id instructions),
  ("always", .bool true), ("present", (anyOf [["declared"]]).encode id Json.bool),
  ("readFields", .arr (readFields.map Json.str)),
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
