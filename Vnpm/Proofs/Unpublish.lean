import Vnpm.Registry.Unpublish
import Vnpm.Proofs.Object
import Vnpm.Proofs.SemVer

namespace Vnpm.Registry.Unpublish

open Package

attribute [local simp] Bind.bind Except.bind Pure.pure Except.pure Functor.map Except.map

theorem preview {name : String} {v : Option String} {force : Bool} {pkg : Json} {action : Action}
    (ok : plan name v force true pkg = .ok action) : action = .skip := by
  cases h : check name v force (keys pkg) <;> simp [plan,h] at ok
  exact ok.symm

theorem entire_requires_force {name : String} {v : Option String} {force dry : Bool} {pkg : Json}
    (ok : plan name v force dry pkg = .ok .removeAll) :
    force = true ∧ dry = false ∧ (v = none ∨ ∃ s, v = some s ∧ keys pkg = [s]) := by
  cases dry
  · cases v with
    | none => cases force <;> simp_all [plan,check]
    | some s =>
      by_cases last : keys pkg = [s]
      · cases force <;> simp_all [plan,check]
      · cases h : check name (some s) force (keys pkg) <;> simp [plan,h,last] at ok
        split at ok <;> simp at ok
  · cases preview ok

theorem empty_blocked (name v : String) (force dry : Bool) {pkg : Json}
    (empty : keys pkg = []) :
    plan name (some v) force dry pkg = .error (noVersions name v) := by
  simp [plan,check,empty]

theorem last_blocked (name v : String) (dry : Bool) {pkg : Json}
    (only : keys pkg = [v]) : plan name (some v) false dry pkg = .error lastError := by
  simp [plan,check,only]

theorem revising {name version : String} {v : Option String} {force dry : Bool} {pkg : Json}
    (ok : plan name v force dry pkg = .ok (.revise version)) :
    dry = false ∧ v = some version ∧ keys pkg ≠ [version] ∧
      Update.truthy ((pkg.get "versions").get version) := by
  cases dry
  · cases h : check name v force (keys pkg) <;> simp [plan,h] at ok
    cases v <;> simp at ok
    split at ok
    · simp at ok
    split at ok
    · simp at ok
    simp_all
  · cases preview ok

theorem pruned {v : String} {tags : Json} {key : String} {value : Json} :
    (key,value) ∈ (prune v tags).fields ↔
      (key,value) ∈ tags.fields ∧ value.string? ≠ some v := by
  simp [prune,Json.fields]

theorem removed (pkg tags : Json) (v : String) :
    ((replace pkg v tags).get "versions").get? v = none ∧
    (replace pkg v tags).get? "_revisions" = none ∧
    (replace pkg v tags).get? "_attachments" = none ∧
    (replace pkg v tags).get? "dist-tags" = some tags := by
  simp [replace,Json.get,Json.get_erase,Json.get_set,
    Json.get_erase_other (by decide : "versions" ≠ "_attachments"),
    Json.get_erase_other (by decide : "versions" ≠ "_revisions"),
    Json.get_erase_other (by decide : "_revisions" ≠ "_attachments"),
    Json.get_erase_other (by decide : "dist-tags" ≠ "_attachments"),
    Json.get_erase_other (by decide : "dist-tags" ≠ "_revisions"),
    Json.get_set_other (by decide : "versions" ≠ "dist-tags")]

theorem preserved {other v : String} (ne : other ≠ v) (pkg tags : Json) :
    ((replace pkg v tags).get "versions").get? other = (pkg.get "versions").get? other := by
  simp [replace,Json.get,Json.get_set,Json.get_erase_other ne,
    Json.get_erase_other (by decide : "versions" ≠ "_attachments"),
    Json.get_erase_other (by decide : "versions" ≠ "_revisions"),
    Json.get_set_other (by decide : "versions" ≠ "dist-tags")]

theorem rewritten {pkg result : Json} {version : String}
    (ok : rewrite pkg version = .ok result) :
    ((result.get "versions").get? version = none ∧ result.get? "_revisions" = none ∧
      result.get? "_attachments" = none) ∧ ∀ other, other ≠ version →
        (result.get "versions").get? other = (pkg.get "versions").get? other := by
  have shape : ∃ tags, result = replace pkg version tags := by
    simp only [rewrite] at ok
    split at ok <;> try contradiction
    split at ok <;> try contradiction
    split at ok
    · cases h : latest ((keys pkg).filter (· != version)) <;> simp [h] at ok
      exact ⟨_,ok.symm⟩
    · cases ok
      exact ⟨_,rfl⟩
  obtain ⟨tags,rfl⟩ := shape
  have h := removed pkg tags version
  exact ⟨⟨h.1,h.2.1,h.2.2.1⟩,fun _ ne => preserved ne pkg tags⟩

theorem winner (a : Entry) (rest : List Entry) :
    rest.foldl choose a ∈ a :: rest := by
  induction rest generalizing a with
  | nil => simp
  | cons b bs ih =>
    have mem := ih (choose a b)
    rcases List.mem_cons.mp mem with h | h
    · rw [List.foldl_cons,h]
      unfold choose
      split <;> simp
    · exact List.mem_cons_of_mem _ (List.mem_cons_of_mem _ h)

theorem maximum (a : Entry) (rest : List Entry)
    (regular : ∀ x ∈ a :: rest, x.2.regular = true) :
    ∀ x ∈ a :: rest, (SemVer.cmp x.2 (rest.foldl choose a).2).isLE := by
  induction rest generalizing a with
  | nil => simp [SemVer.cmp_self]
  | cons b bs ih =>
    have sub : ∀ x ∈ choose a b :: bs, x ∈ a :: b :: bs := by
      unfold choose
      intro x
      split <;> simp <;> grind
    have tail := ih (choose a b) (fun x h => regular x (sub x h))
    have final := regular _ (sub _ (winner (choose a b) bs))
    have dominates := tail (choose a b) (by simp)
    have mid := regular (choose a b) (sub _ (by simp))
    intro x h
    rw [List.foldl_cons]
    rcases List.mem_cons.mp h with rfl | h
    · apply SemVer.cmp_regular_trans (regular _ (by simp)) mid final _ dominates
      simp only [choose]
      split
      · assumption
      · simp [SemVer.cmp_self]
    rcases List.mem_cons.mp h with rfl | h
    · apply SemVer.cmp_regular_trans (regular _ (by simp)) mid final _ dominates
      simp only [choose]
      split
      · simp [SemVer.cmp_self]
      · rw [SemVer.cmp_swap]
        rename_i neg
        revert neg
        generalize SemVer.cmp _ _ = c
        cases c <;> simp
    · exact tail x (List.mem_cons_of_mem _ h)

theorem revision_safe {pkg : Json} {name rev : String} (ok : revision name pkg = .ok rev) :
    rev = pkg.text "_rev" ∧ safeRevision rev = true := by
  simp only [revision] at ok
  split at ok
  · contradiction
  split at ok <;> simp_all

theorem same_tarball {base name version path : String} {pkg : Json}
    (ok : tarball base name version pkg = .ok path) : path ∈ conventional name version := by
  simp only [tarball] at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  cases ok
  rename_i eq
  exact List.mem_of_find?_eq_some eq

theorem confirmed {name v rev : String} {pkg : Json} (ok : confirmation name v pkg = .ok rev) :
    revision name pkg = .ok rev ∧ (pkg.get "versions").get? v = none := by
  cases eq : revision name pkg <;> simp [confirmation,eq] at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  simp_all [Json.get?,Json.fields]
  grind

end Vnpm.Registry.Unpublish
