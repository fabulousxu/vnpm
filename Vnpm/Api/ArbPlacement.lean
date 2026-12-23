import Vnpm.Api.ArbNodeRelations
import Vnpm.Resolver.CanPlace

namespace Vnpm.Api.ArbPlacement
open ArbDecision Resolver

def clearTarget : Tree String String :=
  .ask "current" (.leaf "current")
    (requireAll ["declared","incompatible","different"] (.leaf Choice.conflict.label) (.leaf "empty"))

def initial : Tree String String :=
  .ask "error" (.ask "current" (.leaf Choice.replace.label) (.leaf Choice.ok.label))
    (requireAll ["declared","peer","nested"] (.leaf Choice.conflict.label) clearTarget)

def shadowed := anyOf [["descendant","valid","rejects"]]

def duplicate : Tree String String :=
  let done : Tree String String := .ask "explicit" (.leaf Choice.replace.label) (.leaf Choice.keep.label)
  .ask "matches" (.ask "satisfied" done (.ask "override" done (.leaf "compare"))) (.leaf "compare")

def upgrade : Tree String Bool :=
  .ask "versions" (.ask "older" (anyOf [["affected","fixed"]]) (.leaf true)) (.leaf false)
def first := anyOf [["upgrade","replaceable","peers"]]
def keep : Tree String Bool :=
  .ask "satisfied" (anyOf [["implicit"],["prefer"]]) (.leaf false)
def retry := anyOf [["prefer","lower","replaceable","peers"]]

def fallback : Tree String String :=
  let fail : Tree String String := .leaf Choice.conflict.label
  .ask "deepest"
    (alternatives [["regular","owner"]] (.leaf "peers")
      (requireAll ["top","regular"] fail (.leaf "move"))) fail

def ignored := anyOf [["edge"],["entry"]]
def relevant := anyOf [["peer","valid"]]
def move : Tree String String :=
  .ask "replacement" (.ask "satisfied" (.leaf "next") (.leaf "conflict"))
    (.ask "target" (.leaf "walk") (.leaf "next"))
def blocked := anyOf [["deepest"],["below"]]

def descend := anyOf [["peer","target","fresh"]]
def conclude : Tree String String :=
  .ask "conflict" (.leaf Choice.conflict.label) (.leaf "original")

def rules : Json := .obj [
  ("initial",initial.encode id Json.str), ("shadowed",shadowed.encode id Json.bool),
  ("duplicate",duplicate.encode id Json.str), ("upgrade",upgrade.encode id Json.bool),
  ("first",first.encode id Json.bool), ("keep",keep.encode id Json.bool),
  ("retry",retry.encode id Json.bool), ("fallback",fallback.encode id Json.str),
  ("ignored",ignored.encode id Json.bool), ("relevant",relevant.encode id Json.bool),
  ("move",move.encode id Json.str), ("blocked",blocked.encode id Json.bool),
  ("descend",descend.encode id Json.bool), ("conclude",conclude.encode id Json.str),
  ("labels",.arr ([Choice.conflict,.ok,.replace,.keep].map (Json.str ∘ Choice.label)))]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str ka,.str a,.str kb,.str b] => ArbNodeRelations.order .lt ka a kb b
  | _ => .error invalid

end Vnpm.Api.ArbPlacement
