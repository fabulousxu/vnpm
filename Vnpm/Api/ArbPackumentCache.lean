import Vnpm.Api.ArbDecision
import Vnpm.Api.TreeOptions

namespace Vnpm.Api.ArbPackumentCache
open ArbDecision

def budget (heap : Nat) := heap / 4
def ceiling (heap : Nat) := budget heap / 2
def small := 10000
def large := 1000000

inductive Band where
  | bypass | double | estimate
  deriving Repr, DecidableEq

def Band.key : Band → String
  | .bypass => "bypass"
  | .double => "double"
  | .estimate => "estimate"

def Band.weight : Band → Nat → Nat
  | .bypass, cap => cap + 1
  | .double, n => n * 2
  | .estimate, n => n * 3 / 2

/-- The live size field can be an accessor with different values on
    consecutive reads. The band decision precedes the final size read. -/
def band : Tree String Band :=
  .ask "known" (.ask "small" (.leaf .double)
    (.ask "medium" (.leaf .estimate) (.leaf .bypass))) (.leaf .bypass)

def rules (heap : Nat) : Json := .obj [
  ("maxSize",.num (budget heap)), ("maxEntrySize",.num (ceiling heap)),
  ("message",.str (TreeOptions.memory heap)), ("key",.str "_contentLength"),
  ("small",.num small), ("large",.num large), ("band",band.encode id (Json.str ∘ Band.key)),
  ("hit",.str "cache-hit"), ("miss",.str "cache-miss")]

def weight (tag : String) (n : Nat) : Result := do
  let some b := [Band.bypass,.double,.estimate].find? (fun b => b.key == tag) | throw invalid
  let value := b.weight n
  if value > 9007199254740991 then throw invalid
  return .num value

def plan : Json → Result
  | .num ⟨.ofNat heap,0⟩ =>
    if heap ≤ 9007199254740991 then .ok (rules heap) else .error invalid
  | .arr [.str tag,.num ⟨.ofNat n,0⟩] => weight tag n
  | _ => .error invalid

end Vnpm.Api.ArbPackumentCache
