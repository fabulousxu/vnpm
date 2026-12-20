import Vnpm.Patch.Apply
import Vnpm.Resolver.Patches

namespace Vnpm.Patch

open Resolver.Patches

theorem recorded (table : Graph.Map Resolver.Patches.Patch) (ignored : List String) (loc : String) :
    (dropRecords table ignored)[loc]? = if loc ∈ ignored then none else table[loc]? := by
  induction ignored generalizing table with
  | nil => simp [dropRecords]
  | cons head tail ih =>
    change (dropRecords (table.erase head) tail)[loc]? = _
    rw [ih, Std.HashMap.getElem?_erase]
    simp only [List.mem_cons, beq_iff_eq]
    grind

theorem no_drift (source : Array String) (b : Block) (lo : Nat) (hit : Hit source b lo) :
    lo ≤ hit.pos ∧ hit.pos + b.old.size ≤ source.size ∧
    source.extract hit.pos (hit.pos + b.old.size) = b.old := by
  have fit := hit.matched
  simp [fits] at fit
  exact ⟨fit.1.1.1, fit.1.1.2, fit.2⟩

theorem cursor_bounds (source : Array String) (b : Block) (s : State) (start : Nat)
    (hit : Hit source b s.lo) :
    s.lo ≤ (commit source b s start hit).lo ∧ (commit source b s start hit).lo ≤ source.size := by
  obtain ⟨lower,upper,_⟩ := no_drift _ _ _ hit
  simp only [commit]
  omega

theorem unchanged_gap (source : Array String) (b : Block) (s : State) (start : Nat)
    (hit : Hit source b s.lo) :
    s.out.toList ++ (source.extract s.lo hit.pos).toList <+:
      (commit source b s start hit).out.toList := by
  simp [commit]

theorem safe_target (t : Target) (part : String) (mem : part ∈ t.path.parts) :
    part ≠ ".." ∧ part ≠ "." ∧ part ≠ "" ∧ ¬part.contains '/' := by
  have safe := t.path.valid
  simp only [Archive.safePath, Bool.and_eq_true] at safe
  have valid := List.all_eq_true.mp safe.2 part mem
  simp [Archive.safePart] at valid ⊢
  grind

theorem creation_exclusive (f : File) (t : Target) (source : String)
    (create : t.kind = .create) :
    update f t (some source) = .error ("patch adds a file that already exists: " ++ t.label) := by
  simp [update,create]
  rfl

theorem delete_verified (f : File) (t : Target) (prior : Option String)
    (remove : t.kind = .delete) (ok : update f t prior = .ok none) :
    ∃ old new, prior = some old ∧ apply old f = some new := by
  cases prior with
  | none => simp [update,remove] at ok; contradiction
  | some old =>
    cases result : apply old f with
    | none => simp [update,remove,result] at ok
    | some new => exact ⟨old,new,rfl,result⟩

end Vnpm.Patch
