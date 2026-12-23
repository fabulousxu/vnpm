import Vnpm.Api.ArbReifyRestore
import Vnpm.Proofs.ApiArbReifyLink

namespace Vnpm.Api.ArbReifyRestore
open ArbDecision ArbReifyPath Install

theorem wire_mode (read : String → Bool) :
    follow read (rules.get "mode") = .str (if read "link" then "link"
      else if read "bundled" && read "present" then "skip" else "move") := by
  change follow read (mode.encode id Json.str) = _
  rw [ArbEdge.follow_correct mode id Json.str read (by intro; rfl)]
  change Json.str (mode.run read) = _
  simp [mode,Tree.run,ArbNodeFlags.requireAll_run]

theorem wire_nested (read : String → Bool) :
    follow read (rules.get "nested") = .bool (read "declared" && read "nonempty") := by
  change follow read (nested.encode id Json.bool) = _
  simp [nested,ArbNodeFlags.wire_any]

theorem link_first (read : String → Bool) (link : read "link" = true) :
    mode.trace read = ["link"] ∧ follow read (rules.get "mode") = .str "link" := by
  simp [mode,Tree.trace,link,wire_mode]

theorem skip_iff (read : String → Bool) :
    follow read (rules.get "mode") = .str "skip" ↔
      read "link" = false ∧ read "bundled" = true ∧ read "present" = true := by
  rw [wire_mode]
  split <;> simp_all

theorem missing_child (read : String → Bool) (ordinary : read "link" = false)
    (missing : read "present" = false) :
    follow read (rules.get "mode") = .str "move" := by
  simp [wire_mode,ordinary,missing]

def retention (t : Graph.Tree) (n : Graph.Node) : String → Bool
  | "link" => n.isLink
  | "bundled" => (Graph.Bundle.bundler t n.location).isSome
  | _ => true

theorem cli_retained (t : Graph.Tree) (parent : String) (unchanged failed : Graph.Locations)
    (n : Graph.Node) (ok : Retention.keep t parent unchanged failed n = true)
    (ordinary : n.isLink = false) :
    follow (retention t n) (rules.get "mode") = .str "move" := by
  simp [Retention.keep] at ok
  simp [wire_mode,retention,ok,ordinary]

theorem child_iff (base retired suffix dest : String) :
    child base retired suffix = .ok dest ↔
      pair base retired = true ∧ ArbReifyLink.slot suffix = true ∧
      dest = retired ++ "/" ++ suffix := by
  unfold child
  split <;> simp_all
  all_goals grind

theorem same_rejected (base suffix : String) :
    child base base suffix = .error outside := by
  simp [child,pair,inside]

theorem suffix_component (base retired suffix dest part : String)
    (ok : child base retired suffix = .ok dest) (mem : part ∈ suffix.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" :=
  ArbReifyLink.slot_component suffix part ((child_iff ..).mp ok).2.1 mem

theorem unique_source (base retired a b dest : String)
    (x : child base retired a = .ok dest) (y : child base retired b = .ok dest) :
    a = b := by
  have h := ((child_iff ..).mp x).2.2.symm.trans ((child_iff ..).mp y).2.2
  simpa using h

theorem rollback (base retired suffix dest : String)
    (ok : child base retired suffix = .ok dest) :
    child retired base suffix = .ok (base ++ "/" ++ suffix) := by
  obtain ⟨h,valid,_⟩ := (child_iff ..).mp ok
  refine (child_iff ..).mpr ⟨?_,valid,rfl⟩
  simp [pair] at h ⊢
  grind

end Vnpm.Api.ArbReifyRestore
