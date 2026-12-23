import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbPatches
import Vnpm.Resolver.Relations

namespace Vnpm.Api.ArbNodeRelations
open ArbDecision

/-- Stop at the first identity channel for which both sides have data.
    The last observed JS value may be falsy without being a Boolean. -/
def manifest : Tree String String :=
  requireAll ["leftName","rightName","sameName","leftVersion","rightVersion"]
    (.leaf "version") (.leaf "last")
def content : Tree String String :=
  requireAll ["leftRoot","rightRoot"] (.leaf "path") (
    requireAll ["leftHash","rightHash"] (.leaf "integrity") (
      requireAll ["leftURL","rightURL"] (.leaf "resolved") manifest))
def identity : Tree String String :=
  .ask "self" (.leaf "yes") (.ask "name" (.ask "link"
    (.ask "otherLink" (.leaf "target") (.leaf "last")) content) (.leaf "no"))

def candidate : Tree String Bool :=
  requireAll ["name","package"] (.ask "deps"
    (.ask "incoming" (anyOf [["equal"]]) (anyOf [["absent"]])) (.leaf true)) (.leaf false)
def keep := anyOf [["other","valid"]]
def permits := anyOf [["nested","sibling","peer","ignored"],["internal"],["satisfied"]]

def preferred := anyOf [["prefer"],["equal"],["ordinary","newer"],["explicit"]]
def dedupe := requireAll ["unbundled","parent","grand"] (
  .ask "unused" (.leaf true) (
    .ask "found" (.ask "same" (.leaf true) (
      .ask "replace" preferred (.leaf false))) (.leaf false))) (.leaf false)

def rules : Json := .obj [
  ("identity",identity.encode id Json.str), ("keep",keep.encode id Json.bool),
  ("candidate",candidate.encode id Json.bool), ("permits",permits.encode id Json.bool),
  ("dedupe",dedupe.encode id Json.bool)]

def version (kind text : String) : Except Error SemVer.Version := do
  if kind != "string" then throw (ArbPatches.versionError kind text)
  let some parsed := SemVer.parse text | throw (ArbPatches.versionError kind text)
  return parsed

def order (want : Ordering) (ka a kb b : String) : Result := do
  let left ← version ka a
  let right ← version kb b
  return .bool (SemVer.cmp left right == want)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "eq",.str ka,.str a,.str kb,.str b] => order .eq ka a kb b
  | .arr [.str "gt",.str ka,.str a,.str kb,.str b] => order .gt ka a kb b
  | _ => .error invalid

end Vnpm.Api.ArbNodeRelations
