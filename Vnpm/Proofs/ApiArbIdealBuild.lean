import Vnpm.Api.ArbIdealBuild
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealBuild
open ArbDecision Resolver.Ideal

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "seen" || read "removed") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem wire_bundled (read : String → Bool) :
    follow read (rules.get "bundled") =
      .bool (read "defined" && read "array" && read "nonempty") := by
  change follow read (bundled.encode id Json.bool) = _
  simp [bundled,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_open (read : String → Bool) :
    follow read (rules.get "open") = .bool (read "complete" && read "nonRoot" &&
      read "resolved" && read "bundled" && read "active") := by
  change follow read (openBundle.encode id Json.bool) = _
  simp [openBundle,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_registry (read : String → Bool) :
    follow read (rules.get "registry") =
      .str (if read "registry" then "registry" else "original") := by
  change follow read (registry.encode id Json.str) = _
  cases h : read "registry" <;> simp [registry,Tree.encode,follow,h]

theorem seen_skip (read : String → Bool) (done : read "seen") :
    skip.trace read = ["seen"] ∧ follow read (rules.get "skip") = .bool true := by
  simp [skip,anyOf,alternatives,requireAll,Tree.trace,done,wire_skip]

theorem incomplete_closed (read : String → Bool) (partialTree : read "complete" = false) :
    openBundle.trace read = ["complete"] ∧ follow read (rules.get "open") = .bool false := by
  simp [openBundle,anyOf,alternatives,requireAll,Tree.trace,partialTree,wire_open]

theorem nonroot_timer (loc : String) (nonempty : loc.isEmpty = false) :
    plan (.str loc) = .ok (.str ("idealTree:" ++ loc)) := by
  simp [plan,timer,nonempty]

def facts (w : Work) (loc : String) : String → Bool
  | "seen" => w.seen.contains loc
  | _ => (w.tree.node? loc).isNone

def usable (w : Work) :=
  (w.pending.filter (!w.seen.contains ·)).filterMap w.tree.node?

theorem membership (w : Work) (n : Graph.Node) :
    n ∈ usable w ↔ ∃ loc ∈ w.pending, w.tree.node? loc = some n ∧
      follow (facts w loc) (rules.get "skip") = .bool false := by
  simp only [usable,List.mem_filterMap,List.mem_filter,wire_skip]
  constructor
  · rintro ⟨loc,⟨inQueue,fresh⟩,hit⟩
    exact ⟨loc,inQueue,hit,by simp [facts,hit,show w.seen.contains loc = false by simpa using fresh]⟩
  · rintro ⟨loc,inQueue,hit,active⟩
    exact ⟨loc,⟨inQueue,by simpa [facts,hit] using active⟩,hit⟩

theorem next_live (w next : Work) (n : Graph.Node) (enabled : Bool)
    (ready : (usable w).isEmpty = false) (taken : w.next? enabled = some (n,next)) :
    ∃ loc ∈ w.pending, w.tree.node? loc = some n ∧
      follow (facts w loc) (rules.get "skip") = .bool false := by
  apply (membership w n).mp
  unfold Work.next? at taken
  unfold usable at ready
  simp only [ready,Bool.false_eq_true,↓reduceIte,Resolver.orderNodes_eq_mergeSort] at taken
  apply List.mem_mergeSort (le := Resolver.before w.tree) |>.mp
  unfold usable
  split at taken
  · rename_i head tail sorted
    simp at taken
    rw [sorted,taken.1]
    exact .head _
  · contradiction

end Vnpm.Api.ArbIdealBuild
