import Vnpm.Archive.PackPlan
import Vnpm.Proofs.Contents

namespace Vnpm.Archive.PackPlan

theorem members_exact (args extra : List String) :
    select true args = .members extra ↔
      (args = [] ∨ "." ∈ args) ∧ args.filter (· != ".") = extra := by
  simp [select]
  split <;> simp_all

theorem explicit_specs {args : List String} (nonempty : args ≠ []) (direct : "." ∉ args) :
    select true args = .direct args true := by
  simp [select,nonempty,direct]

theorem validated (pkg : Json) :
    validate pkg = .ok () ↔ Package.Update.truthy (pkg.get "_id") = true := by
  simp [validate]

theorem offender_iff (t : Graph.Tree) (name : String) :
    name ∈ offenders t ↔ ∃ n ∈ t.all, n.isRoot = false ∧ n.overridden = true ∧
        Graph.Bundle.bundler t n.location = some "" ∧ n.name = name := by
  unfold offenders
  rw [(List.mergeSort_perm ..).mem_iff]
  simp [conflict,and_assoc]

theorem ignored (pkg : Json) (event : String) : hook true pkg event = none := by
  simp [hook,guard]

theorem hook_iff (pkg : Json) (event : String) (cmd : Json) (ignore : Bool) :
    hook ignore pkg event = some cmd ↔ ignore = false ∧
      (pkg.get "scripts").get? event = some cmd ∧ Package.Update.truthy cmd = true := by
  cases ignore
  · cases h : (pkg.get "scripts").get? event with
    | none => simp [hook,guard,h]
    | some value =>
      by_cases hv : Package.Update.truthy value
      · simp [hook,guard,h,hv]
        rintro rfl
        exact hv
      · simp [hook,guard,h,hv,Alternative.failure,Option.bind]
        rintro rfl
        exact Bool.eq_false_iff.mpr hv
  · simp [ignored]

theorem dry_iff (dry : Bool) (pkg : Json) : output dry pkg = .ok none ↔ dry = true := by
  cases dry
  · simp only [output, Bool.false_eq_true, ↓reduceIte]
    cases Contents.destination (Inspect.asString (pkg.get "name")) (Inspect.asString (pkg.get "version"))
      <;> simp [Functor.map,Except.map]
  · simp [output]

theorem output_safe {dry : Bool} {pkg : Json} {p : Path} (h : output dry pkg = .ok (some p)) :
    dry = false ∧ p.parts.length = 1 ∧ p.parts.all safePart = true := by
  cases dry
  · simp only [output, Bool.false_eq_true, ↓reduceIte] at h
    cases d : Contents.destination (Inspect.asString (pkg.get "name")) (Inspect.asString (pkg.get "version"))
      <;> simp [d,Functor.map,Except.map] at h
    subst p
    obtain ⟨hp,valid⟩ := Contents.destination_single d
    simp [hp,valid]
  · simp [output] at h

end Vnpm.Archive.PackPlan
