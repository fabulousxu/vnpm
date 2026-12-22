import Vnpm.Api.ArbMatch
import Vnpm.Proofs.Extensions

namespace Vnpm.Api.ArbMatch
open Package.Extensions

theorem row_index (j : Json) (index : Nat) (r : Rule) (ok : row (j,index) = .ok r) :
    r.ext = .str (toString index) := by
  unfold row at ok
  split at ok <;> simp at ok <;> subst r <;> rfl

theorem probe_hit (t : Table) (n v : String) :
    resolve t n v true = .bool true ↔ t.hits n v ≠ [] := by
  simp [resolve,Table.wouldMatch,Table.hits]

theorem choose_iff (t : Table) (n v : String) (r : Rule) :
    choose t n v = .ok (some r) ↔ t.hits n v = [r] := by
  rw [← selected_iff]
  unfold choose
  cases t.select n v <;> simp [Except.mapError]

theorem found (t : Table) (n v : String) (r : Rule) (ok : choose t n v = .ok (some r)) :
    r ∈ t.rules ∧ r.name = n ∧ r.accepts n v = true := by
  have mem : r ∈ t.hits n v := by simp [(choose_iff _ _ _ _).mp ok]
  obtain ⟨member,yes⟩ := List.mem_filter.mp mem
  exact ⟨member, rule_identity _ _ _ yes, yes⟩

theorem returned_index (t : Table) (n v : String) (r : Rule) (only : t.hits n v = [r]) :
    resolve t n v false = .arr [.bool true,r.ext] := by
  simp [resolve,(choose_iff _ _ _ _).mpr only,ArbSelectors.report]

theorem no_match (t : Table) (n v : String) (noneFound : t.hits n v = []) :
    resolve t n v false = .arr [.bool true,.null] := by
  simp [resolve,choose,Table.select,noneFound,ArbSelectors.report,pure,Except.pure,Except.mapError]

theorem failure_iff (t : Table) (n v : String) :
    (∃ issue, choose t n v = .error issue) ↔ 2 ≤ (t.hits n v).length := by
  unfold choose Table.select
  cases h : t.hits n v with
  | nil => simp [pure,Except.pure,Except.mapError]
  | cons x xs =>
    cases xs <;> simp [pure,Except.pure,Except.mapError,throw,throwThe,MonadExceptOf.throw]

theorem failure_details (t : Table) (n v : String) (e : Issue)
    (failed : choose t n v = .error e) :
    e.cause.code = "EEXTENSIONCONFLICT" ∧
    e.details = [("name",.str n),("version",.str v),
      ("selectors",.arr ((t.hits n v).map fun r => .str r.key))] := by
  have count := (failure_iff t n v).mp ⟨e, failed⟩
  unfold choose Table.select at failed
  cases h : t.hits n v with
  | nil => simp [h] at count
  | cons x xs =>
    cases xs with
    | nil => simp [h] at count
    | cons y tail =>
      simp [h,Except.mapError,throw,throwThe,MonadExceptOf.throw] at failed
      subst e
      simp [conflict,h]

end Vnpm.Api.ArbMatch
