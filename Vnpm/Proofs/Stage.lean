import Vnpm.Registry.Stage

namespace Vnpm.Registry.Stage

open Uuid

theorem uuid_shape {s : String} (good : valid s = true) :
    (s.splitOn "-").map String.length = [8,4,4,4,12] ∧
    ∀ c ∈ s.toList, c = '-' ∨ hex c = true := by
  simpa [valid] using good

theorem uuid_path {s : String} (good : valid s = true) :
    '/' ∉ s.toList ∧ '?' ∉ s.toList ∧ '#' ∉ s.toList ∧ '%' ∉ s.toList := by
  have h := (uuid_shape good).2
  refine ⟨fun mem => ?_,fun mem => ?_,fun mem => ?_,fun mem => ?_⟩
  all_goals
    have bad := h _ mem
    rcases bad with bad | bad
    · contradiction
    · change false = true at bad
      contradiction

theorem preview (s : String) (a : Decision) : a.request s true = none := by
  simp [Decision.request]

theorem invalid {s : String} (bad : valid s = false) (a : Decision) (dry : Bool) :
    a.request s dry = none := by simp [Decision.request,bad]

theorem target {id path' : String} {a : Decision} {dry : Bool} {change : Submit.Change}
    (ok : a.request id dry = some (path',change)) :
    dry = false ∧ valid id = true ∧ change.data = none ∧
    ((a = .approve ∧ path' = path id ++ "/approve" ∧ change.method = .post) ∨
     (a = .reject ∧ path' = path id ∧ change.method = .delete)) := by
  unfold Decision.request at ok
  split at ok
  · contradiction
  cases a <;> cases ok <;> simp_all

theorem page_number (page : Nat) :
    listPath page none = "/-/stage?page=" ++ toString page ++ "&perPage=100" := by
  simp [listPath]

theorem ordered (prior page : Array Json) (total : Option Nat) :
    (append prior page total).1.toList = prior.toList ++ page.toList := by
  simp [append]

theorem short_page (prior page : Array Json) (total : Option Nat) (short : page.size < 100) :
    (append prior page total).2 = true := by simp [append,finished,short]

theorem full_count (prior page : Array Json) (total : Nat) (enough : total ≤ prior.size + page.size) :
    (append prior page (some total)).2 = true := by simp [append,finished,enough]

theorem progress {prior page : Array Json} {total : Option Nat}
    (more : (append prior page total).2 = false) :
    prior.size + 100 ≤ (append prior page total).1.size ∧
    ∀ n, total = some n → (append prior page total).1.size < n := by
  cases total <;> simp_all [append,finished] <;> omega

end Vnpm.Registry.Stage
