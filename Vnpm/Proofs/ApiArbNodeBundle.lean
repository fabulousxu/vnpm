import Vnpm.Api.ArbNodeBundle
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Graph.Bundle

namespace Vnpm.Api.ArbNodeBundle
open ArbDecision

theorem selected (read : String → Bool) :
    follow read (rules.get "search") =
      .str (if read "seen" then "none" else if read "visit" then
        if read "inherited" then "ancestor" else if read "explicit" then "parent" else "incoming"
        else "none") := by
  change follow read (search.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [search,Tree.run]

theorem cycle_stops (read : String → Bool) (marked : read "seen" = true) :
    search.trace read = ["seen"] ∧ follow read (rules.get "search") = .str "none" := by
  simp [search,Tree.trace,marked,selected]

theorem parentless (read : String → Bool) (fresh : read "seen" = false)
    (none : read "visit" = false) :
    search.trace read = ["seen","visit"] ∧ follow read (rules.get "search") = .str "none" := by
  simp [search,Tree.trace,fresh,none,selected]

theorem inherited_first (read : String → Bool) (fresh : read "seen" = false)
    (parent : read "visit" = true) (h : read "inherited" = true) :
    search.trace read = ["seen","visit","inherited"] ∧
      follow read (rules.get "search") = .str "ancestor" := by
  simp [search,Tree.trace,fresh,parent,h,selected]

theorem incoming_iff (read : String → Bool) :
    follow read (rules.get "search") = .str "incoming" ↔ read "seen" = false ∧ read "visit" = true ∧
      read "inherited" = false ∧ read "explicit" = false := by
  rw [selected]
  cases s : read "seen" <;> cases v : read "visit" <;> cases i : read "inherited" <;>
    cases e : read "explicit" <;> simp

theorem incoming_parent (read : String → Bool) :
    follow read (rules.get "matches") = .bool (read "found" && read "parent") := by
  change follow read (matchParent.encode id Json.bool) = _
  simp [matchParent,ArbNodeFlags.wire_any]

theorem excludes_root (read : String → Bool) :
    follow read (rules.get "dependency") = .bool (read "found" && read "other") := by
  change follow read (dependency.encode id Json.bool) = _
  simp [dependency,ArbNodeFlags.wire_any]

theorem shared_cycle_rule (tree : Graph.Tree) (loc : String) (seen : Graph.Locations) (fuel : Nat)
    (h : seen.contains loc = true) :
    Graph.Bundle.lookup tree loc seen fuel = (none,seen) ∧
      follow (fun key => key == "seen" && seen.contains loc) (rules.get "search") = .str "none" := by
  constructor
  · cases fuel with
    | zero => rfl
    | succ n => simp [Graph.Bundle.lookup,h]
  · exact (cycle_stops _ (by simp [h])).2

theorem reject_arguments (args : List Json) : plan (.arr args) = .error invalid := by rfl

end Vnpm.Api.ArbNodeBundle
