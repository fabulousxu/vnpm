import Vnpm.Api.ExecCache

namespace Vnpm.Api.ExecCache

open Exec

theorem non_root {k : Key} (h : valid k) : k.root ≠ "/" ∧ k.packages ≠ [] := by
  simp [valid] at h
  grind

theorem ordered_preserved {k : Key} (h : valid k) : k.packages.Perm k.ordered := by
  have eq : k.packages.mergeSort = k.ordered.mergeSort := by
    simp [valid] at h
    exact h.2
  have sorted : k.packages.mergeSort.Perm k.ordered := by
    rw [eq]
    apply List.mergeSort_perm
  exact (List.mergeSort_perm k.packages _).symm.trans sorted

theorem no_line_breaks {k : Key} (h : valid k) {v : String} (mem : v ∈ k.ordered) :
    v.contains '\n' = false ∧ v.contains '\x00' = false := by
  have inside := (ordered_preserved h).mem_iff.mpr mem
  simp [valid,clean] at h
  simpa using (h.1.2 v inside).symm

/-- Agreement on exactly the requested fields preserves both rejections
    and additions. No other field, including the other source, is needed. -/
theorem source_fields_suffice (s : Package.Spec.Result) (a b : Json)
    (read : ∀ k ∈ sourceFields s, a.get k = b.get k) :
    add ⟨s,a⟩ = add ⟨s,b⟩ := by
  cases reg : s.registry with
  | false =>
    have src := read "_from" (by simp [sourceFields,reg])
    simp [add,validSource,intended,Need.source,reg,Json.text,src]
  | true =>
    have src := read "_id" (by simp [sourceFields,reg])
    have name := read "name" (by simp [sourceFields,reg])
    have v := read "version" (by simp [sourceFields,reg])
    simp [add,validSource,intended,Need.source,reg,Json.text,src,name,v]

theorem source_fields_wire (input : Json) (s : Package.Spec.Result)
    (ok : ExecMatch.parse input = .ok s) :
    addition (.arr [input]) = .ok (.arr ((sourceFields s).map .str)) := by
  simp [addition,ok]
  rfl

theorem source_fields_used (input : Json) (s : Package.Spec.Result)
    (ok : ExecMatch.parse input = .ok s) (fields : Json.Fields) :
    addition (.arr [input,.obj fields]) = add ⟨s,.obj fields⟩ := by
  simp [addition,ok]
  rfl

theorem source_exact {n : Need} (ok : validSource n) :
    n.source ≠ "" ∧ n.source = intended n.spec n.pkg := by
  simp only [validSource,Bool.and_eq_true,beq_iff_eq] at ok
  exact ⟨by simpa using ok.1.1.2,ok.1.2⟩

theorem source_registry {n : Need} (reg : n.spec.registry) (ok : validSource n) :
    n.spec.registryTarget?.bind (·.1.name) = (n.pkg.get "name").string? ∧
      (SemVer.valid (n.pkg.text "version")).isSome := by
  simp only [validSource,reg,Bool.not_true,Bool.false_or,Bool.and_eq_true,beq_iff_eq] at ok
  exact ok.2

theorem source_direct {n : Need} (direct : n.spec.registry = false) (ok : validSource n) :
    n.pkg.text "_from" = Pack.origin n.spec := by
  simpa [intended,Need.source,direct] using (source_exact ok).2

theorem refused (x : String) (xs : List String) (tty ci : Bool) :
    decision (x :: xs) (some false) tty ci = .error {message := cancellation (x :: xs)} := by
  simp [decision,consent]

theorem approve (xs : List String) (tty ci : Bool) :
    decision xs (some true) tty ci = .ok .null := by
  cases xs <;> simp [decision,consent]

theorem idle (yes : Option Bool) (tty ci : Bool) :
    decision [] yes tty ci = .ok .null := by simp [decision,consent]

theorem ask_iff (x : String) (xs : List String) (tty ci : Bool) :
    decision (x :: xs) none tty ci = .ok (.arr [.bool true,.str (Exec.prompt (x :: xs))]) ↔
      tty ∧ ci = false := by
  cases tty <;> cases ci <;> simp [decision,consent]

theorem warn_iff (x : String) (xs : List String) (tty ci : Bool) :
    decision (x :: xs) none tty ci = .ok (.arr [.bool false,.str (notice (x :: xs))]) ↔
      tty = false ∨ ci := by
  cases tty <;> cases ci <;> simp [decision,consent]

theorem accepted_only (value : String) :
    reply (.str value) = .ok .null ↔ (SemVer.trim value).toLower.startsWith "y" := by
  simp [reply,accepted]

end Vnpm.Api.ExecCache
