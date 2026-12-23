import Vnpm.Api.ArbTreeCheck
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbTreeCheck
open ArbDecision

theorem first_failure (fs : List Failure) (read : String → Bool) :
    (first fs).run read = fs.find? (read ∘ Failure.name) := by
  induction fs with
  | nil => rfl
  | cons f fs ih =>
    cases h : read f.name <;> simp [first,Tree.run,ih,h,Function.comp]

theorem success_iff (fs : List Failure) (read : String → Bool) :
    (first fs).run read = none ↔ ∀ f ∈ fs, read f.name = false := by
  simp [first_failure,Function.comp]

theorem first_prefix (fs : List Failure) (read : String → Bool) :
    ((first fs).trace read).IsPrefix (fs.map Failure.name) := by
  induction fs with
  | nil => simp [first,Tree.trace]
  | cons f fs ih =>
    cases h : read f.name
    · obtain ⟨tail,eq⟩ := ih
      exact ⟨tail,by simp [first,Tree.trace,h,eq]⟩
    · exact ⟨fs.map Failure.name,by simp [first,Tree.trace,h]⟩

theorem last_failed (fs : List Failure) (read : String → Bool) (f : Failure)
    (found : (first fs).run read = some f) :
    ((first fs).trace read).getLast? = some f.name ∧ read f.name = true := by
  induction fs with
  | nil => contradiction
  | cons x xs ih =>
    cases h : read x.name
    · simp [first,Tree.run,h] at found
      obtain ⟨last,yes⟩ := ih found
      cases next : (first xs).trace read <;> simp_all [first,Tree.trace]
    · simp [first,Tree.run,h] at found
      subst x
      simp [first,Tree.trace,h]

theorem wire_order (read : String → Bool) :
    follow read (rules.get "test") = verdict (checks.find? (read ∘ Failure.name)) := by
  rw [← first_failure]
  exact ArbEdge.follow_correct (first checks) id verdict read (by intro v; cases v <;> rfl)

theorem unique_tests : (checks.map Failure.name).Nodup := by decide

theorem report_complete (f : Failure) :
    ((rules.get "reports").get f.name).get "message" = .str f.message ∧
    ((rules.get "reports").get f.name).get "fields" = strings f.details := by
  cases f <;> exact ⟨rfl,rfl⟩

theorem common_fields (f : Failure) :
    "node" ∈ f.details ∧ "root" ∈ f.details ∧ "tree" ∈ f.details ∧
    ("via" ∈ f.details ↔ f ≠ .unreachable) ∧ f.details.Nodup := by
  cases f <;> decide

theorem expand_iff (read : String → Bool) :
    follow read (rules.get "enter") = .bool true ↔
      read "present" = true ∧ read "seen" = false ∧ read "pending" = false := by
  change follow read (enter.encode id Json.bool) = _ ↔ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases a : read "present" <;> cases b : read "seen" <;> cases c : read "pending" <;>
    simp [Tree.run,enter,a,b,c]

theorem unreachable_iff (read : String → Bool) :
    follow read (rules.get "dangling") = .bool true ↔ read "seen" = false ∧ read "root" = false := by
  change follow read (dangling.encode id Json.bool) = _ ↔ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases a : read "seen" <;> cases b : read "root" <;> simp [Tree.run,dangling,a,b]

end Vnpm.Api.ArbTreeCheck
