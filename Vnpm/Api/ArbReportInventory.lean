import Vnpm.Api.ArbDecision
import Vnpm.Audit.Bulk

namespace Vnpm.Api.ArbReportInventory
open ArbDecision Audit

def takeNode : Tree String Bool :=
  let omission := anyOf [["all"],["kept"]]
  let selection := requireAll ["filter","nonempty"] (.ask "member" omission (.leaf false)) omission
  requireAll ["version","nonroot","ordinary","unlinked"] selection (.leaf false)

def skip := anyOf [["disabled"],["offline"],["alone"]]
def affected := anyOf [["known","matches"]]
def fields := ["dev","optional","peer","peerOptional"]
def rules : Json := .obj [
  ("take",takeNode.encode id Json.bool), ("skip",skip.encode id Json.bool),
  ("affected",affected.encode id Json.bool),
  ("fields",.arr (fields.map Json.str)), ("index",.str "packageName"),
  ("empty",(Report.mk [] []).json), ("set",.str "do not call AuditReport.set() directly")]

abbrev Row := Graph.Flags × Bool

def decode : Json → Option Row
  | .arr [.bool d,.bool o,.bool p,.bool po] =>
    some ({dev := d,optional := o,peer := p},po)
  | _ => none

/-- The live API also permits a separate peerOptional property. The
    ordinary graph uses peer and optional flags, which may overlap. -/
def counts (size : Nat) (rows : List Row) : Json :=
  let prod := rows.countP fun (f,po) => !(f.dev || f.optional || f.peer || po)
  .obj [("prod",.num prod),("dev",.num (rows.countP (·.1.dev))),
    ("optional",.num (rows.countP (·.1.optional))),("peer",.num (rows.countP (·.1.peer))),
    ("peerOptional",.num (rows.countP (·.2))),("total",.num (.fromInt (Int.ofNat size - 1)))]

def versions (items : List String) := Bulk.distinct {} items

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "counts",.num size,.arr raw] => do
    let some n := size.render.toNat? | throw invalid
    let some rows := raw.mapM decode | throw invalid
    return counts n rows
  | .arr [.str "versions",.arr raw] => do
    let some values := raw.mapM Json.string? | throw invalid
    return .arr ((versions values).map Json.str)
  | _ => .error invalid

end Vnpm.Api.ArbReportInventory
