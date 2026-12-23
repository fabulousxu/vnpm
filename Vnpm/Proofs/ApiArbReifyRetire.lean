import Vnpm.Api.ArbReifyRetire
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Lifecycle.Implicit

namespace Vnpm.Api.ArbReifyRetire
open ArbDecision Install

theorem wire_retire (read : String → Bool) :
    follow read (rules.get "retire") =
      .bool (read "change" || read "remove") := by
  change follow read (retire.encode id Json.bool) = _
  simp [retire,ArbNodeFlags.wire_any]

theorem wire_report (read : String → Bool) :
    follow read (rules.get "report") =
      .bool (read "strict") := by
  change follow read (report.encode id Json.bool) = _
  simp [report,ArbNodeFlags.wire_any]

theorem change_short (read : String → Bool) (changed : read "change") :
    retire.trace read = ["change"] ∧ follow read (rules.get "retire") = .bool true := by
  simp [wire_retire,retire,anyOf,alternatives,requireAll,Tree.trace,changed]

def byLabel (label : String) (k : String) :=
  if k == "change" then label == Action.change.label else label == Action.remove.label

theorem labels : rules.get "actions" = .arr [.str Action.change.label,.str Action.remove.label] := rfl

theorem cli_shallow (c : Diff.Change) :
    (Runtime.Retirement.shallow c).isSome = true ↔
      c.parent.isEmpty = true ∧
      follow (byLabel c.edit.action.label) (rules.get "retire") = .bool true := by
  rw [wire_retire]
  cases c with
  | mk edit parent =>
    cases edit <;> cases h : parent.isEmpty <;>
      simp [Runtime.Retirement.shallow,h,Diff.Edit.action,byLabel,Action.label]

theorem strict_snapshot (s : Lifecycle.Implicit.Snapshot) (code : String) :
    s.restore code = true ↔ s.review.isSome = true ∧
      follow (fun _ => code == rules.text "strict") (rules.get "report") = .bool true := by
  rw [wire_report]
  have h : rules.text "strict" = "ESTRICTALLOWSCRIPTS" := rfl
  simp [Lifecycle.Implicit.Snapshot.restore,h]

theorem wire_outcome (read : String → Bool) :
    follow read (rules.get "outcome") = .str (if read "failures" then "aggregate" else "original") := by
  change follow read (outcome.encode id Json.str) = _
  cases h : read "failures" <;> simp [outcome,Tree.encode,follow,h]

theorem original_iff (failures : List String) :
    follow (fun _ => !failures.isEmpty) (rules.get "outcome") = .str "original" ↔ failures = [] := by
  cases failures <;> simp [wire_outcome]

def row (pair : String × String) := Json.arr [.str pair.1,.str pair.2]

theorem read_all (pairs : List (String × String)) :
    (pairs.map row).mapM line = some (pairs.map fun p => details p.1 p.2) := by
  induction pairs with
  | nil => rfl
  | cons p ps ih =>
    simp [row,line] at ih ⊢
    rw [ih]
    rfl

theorem all_failures (first : String × String) (rest : List (String × String)) :
    plan (.arr ((first :: rest).map row)) =
      .ok (.str (message ((first :: rest).map fun p => details p.1 p.2))) := by
  have h := read_all (first :: rest)
  rw [List.map_cons] at h ⊢
  simp only [plan,h]
  rfl

theorem reject_empty : plan (.arr []) = .error invalid := rfl

end Vnpm.Api.ArbReifyRetire
