import Vnpm.Api.Stream

namespace Vnpm.Api.Stream

open Request

theorem deeper (reply : Reply) (matchesFirst : Bool) (depth : Nat) (h : 3 ≤ depth) :
    action reply matchesFirst depth = action reply matchesFirst 3 := by
  have a : depth ≠ 0 := by omega
  have b : depth ≠ 1 := by omega
  have c : ¬ depth < 2 := by omega
  have d : depth > 2 := by omega
  cases reply <;> simp [action,a,b,c,d]

theorem column (reply : Reply) (matchesFirst : Bool) (depth : Nat) :
    (row reply matchesFirst)[min depth 3]? = some (action reply matchesFirst depth).text := by
  have h : min depth 3 < 4 := by omega
  simp [row,h]
  by_cases small : depth ≤ 3
  · rw [Nat.min_eq_left small]
  · have big : 3 ≤ depth := by omega
    rw [Nat.min_eq_right big, deeper reply matchesFirst depth big]

theorem published (reply : Reply) (matchesFirst : Bool) (depth : Nat) :
    ((row reply matchesFirst).map Json.str)[min depth 3]? =
      some (.str (action reply matchesFirst depth).text) := by
  simp [column]

theorem pairs_iff (side : Bool) (n : Nat) :
    action .pairs side n = .pair ↔ n = 1 := by simp [action]

theorem items_iff (side : Bool) (n : Nat) :
    action .items side n = .item ↔ n = 1 := by simp [action]

theorem emit_iff (reply : Reply) (matchesFirst : Bool) (n : Nat) :
    (action reply matchesFirst n).delivers = true ↔
      ((reply = .pairs ∨ reply = .items) ∧ n = 1) ∨
      ((∃ detail, reply = .search detail) ∧ matchesFirst = true ∧ n = 2) := by
  have h (k : Nat) : ¬ k + 3 < 2 := by omega
  match n with
  | 0 | 1 | 2 | k + 3 =>
    cases reply <;> cases matchesFirst <;> simp +contextual [action,Action.delivers,h] <;>
      (rename_i detail; cases detail <;> rfl)

theorem metadata_iff (detail side : Bool) (n : Nat) :
    action (.search detail) side n = .metadata ↔ n ≠ 0 ∧ side = false := by
  have h (k : Nat) : ¬ k + 3 < 2 := by omega
  match n with
  | 0 | 1 | 2 | k + 3 => cases side <;> cases detail <;> simp [action,h]

theorem root (reply : Reply) (side : Bool) : action reply side 0 = .skip := by
  cases reply <;> simp [action]

theorem decode (reply : Reply) :
    streaming reply.text = some reply ↔ reply ≠ .json ∧ reply ≠ .ignore := by
  cases reply <;> try decide
  rename_i detailed
  cases detailed <;> decide

end Vnpm.Api.Stream
