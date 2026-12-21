import Vnpm.Api.Document

namespace Vnpm.Package

theorem lineRun_bounds (seen : Nat) (xs : List Char) :
    seen ≤ lineRun seen xs ∧ lineRun seen xs ≤ seen + xs.length := by
  induction seen, xs using lineRun.induct with
  | case1 _ _ ih | case2 _ _ ih => rw [lineRun]; simp only [List.length_cons]; omega
  | case3 => rw [lineRun] <;> first | assumption | omega

theorem indent_bound (raw : String) : (layout raw).indent.length ≤ 10 := by
  simp only [layout]
  rw [← String.length_toList, String.toList_copy_take, List.length_take]
  exact Nat.min_le_left _ _

theorem recorded_newline (raw : String) : (layout raw).newline = (rawLayout raw).newline := by
  simp only [layout]

end Vnpm.Package

namespace Vnpm.Api.Document

open Package

theorem create_iff (target : Target) (expected same unchanged : Bool) :
    guardTarget target expected same unchanged = .ok .create ↔
      target = .absent ∧ expected = false := by
  cases target with
  | absent => cases expected <;> simp [guardTarget]
  | present file single =>
    cases file <;> cases single <;> cases expected <;> cases same <;> cases unchanged <;>
      simp [guardTarget]

theorem update_iff (target : Target) (expected same unchanged : Bool) :
    guardTarget target expected same unchanged = .ok .update ↔
      target = .present true true ∧ (expected = true → same = true ∧ unchanged = true) := by
  cases target with
  | absent => cases expected <;> simp [guardTarget]
  | present file single =>
    cases file <;> cases single <;> cases expected <;> cases same <;> cases unchanged <;>
      simp [guardTarget]

theorem stale_snapshot (same unchanged : Bool) (changed : same = false ∨ unchanged = false)
    (newline encoded : String) :
    prepare (.present true true) true same unchanged newline encoded = .error stale := by
  cases same <;> cases unchanged <;> first | rfl | simp at changed

theorem unsafe_target (file single : Bool) (unsafePath : file = false ∨ single = false)
    (expected same unchanged : Bool) (newline encoded : String) :
    prepare (.present file single) expected same unchanged newline encoded = .error unsafeFile := by
  cases file <;> cases single <;> first | rfl | simp at unsafePath

theorem accepted {target : Target} {expected same unchanged : Bool} {newline encoded : String}
    {out : Json} (ok : prepare target expected same unchanged newline encoded = .ok out) :
    ∃ action, guardTarget target expected same unchanged = .ok action ∧
      out = .arr [.bool (action == .create),.str (lineEndings newline encoded)] ∧
      outputSize newline encoded ≤ limit ∧ (lineEndings newline encoded).utf8ByteSize ≤ limit := by
  cases h : guardTarget target expected same unchanged with
  | error e => simp [prepare,h,bind,Except.bind] at ok
  | ok action =>
    refine ⟨action,rfl,?_⟩
    simp [prepare,h,bind,Except.bind] at ok
    split at ok <;> try contradiction
    split at ok <;> try contradiction
    cases ok
    exact ⟨rfl,by omega,by omega⟩

theorem stale_deleted (same unchanged : Bool) (newline encoded : String) :
    write (.arr [.null,.bool true,.bool same,.bool unchanged,.str newline,.str encoded]) =
      .error stale := by rfl

theorem cli_output (raw : String) (data : Json) (out : Json)
    (ok : prepare .absent false false false (rawLayout raw).newline
      (data.render (layout raw).indent) = .ok out) :
    out = .arr [.bool true,.str ((layout raw).render data)] := by
  obtain ⟨action,guarded,result,_⟩ := accepted ok
  have : action = .create := (Except.ok.inj guarded.symm)
  rw [this] at result
  rw [Layout.render, recorded_newline]
  exact result

end Vnpm.Api.Document
