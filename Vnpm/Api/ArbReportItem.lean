import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbPatches
import Vnpm.Api.ArbSpec
import Vnpm.Audit.Remedy

namespace Vnpm.Api.ArbReportItem
open ArbDecision Audit

/-- Equality here is live reference identity. A shared correction object
    must reach each dependent at most once, even when names form a cycle. -/
def propagate : Tree String Bool :=
  requireAll ["different"] (anyOf [["never"],["normal"],["object","scalar"],["object","minor"]])
    (.leaf false)

def direct := anyOf [["root"],["workspace"]]
def cached := anyOf [["simple","same"]]
def known : Tree String String :=
  .ask "member" (.leaf "yes") (.ask "version" (.leaf "test") (.leaf "no"))

def rules : Json := .obj [
  ("propagate",propagate.encode id Json.bool), ("direct",direct.encode id Json.bool),
  ("cached",cached.encode id Json.bool), ("known",known.encode id Json.str),
  ("levels",.arr (Severity.all.map fun s => .arr [.str s.text,.num s.rank])),
  ("indirect",.str "metavuln"), ("join",.str " || ")]

def parse (version : String) : Except Error (String × SemVer.Version) :=
  match SemVer.parse version true with
  | some v => .ok (version,v)
  | none => .error (ArbPatches.versionError "string" version)

def sorted (data : List (String × SemVer.Version)) :=
  (data.mergeSort (fun a b => (SemVer.cmp a.2 b.2).isLE)).map Prod.fst

/-- The first pair compares index one to zero. Preserve the original
    order of ties, including distinct build suffixes and loose spelling. -/
def order : List String → Except Error (List String)
  | a :: b :: rest => do
    let second ← parse b
    let first ← parse a
    let tail ← rest.mapM parse
    return sorted (first :: second :: tail)
  | vs => .ok vs

def summarize (versions : List String) (raw : String) : Result := do
  let sorted ← order versions
  return .arr [.arr (sorted.map Json.str),.str (Ranges.simplify sorted raw)]

def request (raw : String) : Result := do
  let spec ← (Package.Spec.parse ⟨"/","/"⟩ raw).mapError (ArbSpec.failure raw)
  match spec.source with
  | .alias sub _ => return .str sub.rawSpec
  | .registry _ => return .str raw
  | _ => return .null

def test (spec avoid : String) (versions : List String) :=
  !Remedy.permitted spec avoid versions

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "spec",.str raw] => request raw
  | .arr [.str "accepts",.str spec,.str version] =>
    .ok (.bool (Ranges.matchesVersion (SemVer.Range.parse spec) version))
  | .arr [.str "simplify",.arr items,.str raw] => do
    let some versions := items.mapM Json.string? | throw invalid
    summarize versions raw
  | .arr [.str "test",.str spec,.str avoid,.arr items] => do
    let some versions := items.mapM Json.string? | throw invalid
    return .bool (test spec avoid versions)
  | _ => .error invalid

end Vnpm.Api.ArbReportItem
