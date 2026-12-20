import Vnpm.Audit.Advisory

namespace Vnpm.Audit

open SemVer

theorem Ranges.permutation (vs : List String) : (Ranges.order vs).Perm vs := by
  unfold Ranges.order
  apply List.Perm.trans (List.Perm.map _ (List.mergeSort_perm _ _))
  simp [Function.comp_def]

theorem Ranges.no_growth (vs : List String) (range : String) :
    Utf16.length (Ranges.simplify vs range) ≤ Utf16.length range := by
  simp only [Ranges.simplify,Ranges.shorter]
  split <;> omega

theorem Survey.group_coverage (xs : List Version) : (Survey.groups xs).flatten = xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    unfold Survey.groups at *
    simp only [List.foldr_cons]
    generalize xs.foldr Survey.addVersion [] = parts at *
    cases parts with
    | nil => simp [Survey.addVersion,← ih]
    | cons g gs =>
      simp only [Survey.addVersion]
      split <;> simp [← ih]

theorem Survey.agrees (m : Survey.Marks) (v : String) (f : String → Bool) (b : Bool) :
    (m.record v b).answer v f = b := by
  cases b <;> simp [Marks.answer,Marks.record]

theorem Exposure.optional (x : Exposure) (bundle : Bool) : x.applies bundle none = false := by
  rfl

theorem Exposure.invalid (x : Exposure) (bundle : Bool) (spec : String)
    (h : Ranges.parse spec = none) : x.applies bundle (some spec) = true := by
  simp [applies,h]

theorem Exposure.bundled (x : Exposure) {spec : String} {wanted : Range}
    (h : Ranges.parse spec = some wanted) :
    x.applies true (some spec) = true ↔ ∃ r, x.range = some r ∧ wanted.intersects r = true := by
  simp [applies,h,Option.any_eq_true]

theorem Advisory.escape (a : Advisory) {spec : String} {wanted : Range}
    (h : Ranges.parse spec = some wanted) :
    a.exposure.applies false (some spec) = false ↔
    ∃ v ∈ a.versions, a.test v = false ∧ (SemVer.parse v true).any wanted.test = true := by
  simp [exposure,Exposure.applies,h,Exposure.unavoidable,List.any_eq_true,Option.any]
  apply exists_congr
  intro v
  cases SemVer.parse v true <;> simp

namespace Policy

def correct (x : Exposure) (m : Decisions) :=
  ∀ (k : Key) (b : Bool), m[k]? = some b → x.applies k.1 k.2 = b

theorem preserved (x : Exposure) (m : Decisions) (ok : correct x m) (row : String × Json) :
    correct x (insert x m row) := by
  simp only [insert]
  split
  · exact ok
  · intro k b found
    rw [Std.HashMap.getElem?_insert] at found
    split at found
    · next h => simp only [beq_iff_eq] at h; subst k; exact Option.some.inj found
    · exact ok k b found

theorem compiled (x : Exposure) (rows : Json.Fields) (m : Decisions) (ok : correct x m) :
    correct x (rows.foldl (insert x) m) := by
  induction rows generalizing m with
  | nil => exact ok
  | cons row rows ih => exact ih _ (preserved x m ok row)

theorem dependency (x : Exposure) (d : Option Range) (pack : Json)
    (spec : Option String) (v : String) :
    (compile d (some x) pack).check spec v =
      let doc := (Std.HashMap.ofList (pack.get "versions").fields)[v]?.getD .null
      let k := Exposure.request x.name doc spec
      x.applies k.1 k.2 := by
  have h := compiled x (pack.get "versions").fields {} (by simp [correct])
  simp only [compile,check,Option.map,Option.getD]
  split
  · next e => exact (h _ _ e).symm
  · rfl

theorem direct (r : Range) (pack : Json) (spec : Option String) (v : String) :
    (compile (some r) none pack).check spec v = r.satisfies v := by rfl

end Policy

theorem Advisory.cached_test (a : Advisory) (v : String) (s t : Option String) :
    (a.remember v s).test v t = a.test v s :=
  Survey.agrees ..

theorem Advisory.reject_mismatch (name id : String) (pack cache : Json)
    (h : pack.text "name" ≠ name) :
    ¬ ∃ u, Advisory.accept name id pack cache = .ok u := by
  unfold accept
  split <;> simp [h]

theorem Advisory.indirect_via (a : Advisory) (h : a.dependency ≠ a.name) :
    a.via = .str a.dependency := by simp [via,indirect,h]

end Vnpm.Audit
