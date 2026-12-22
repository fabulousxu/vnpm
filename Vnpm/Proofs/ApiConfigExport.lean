import Vnpm.Api.ConfigExport

namespace Vnpm.Api.ConfigExport

open Config

def bits (d e c h : Bool) := d.toNat + 2 * e.toNat + 4 * c.toNat + 8 * h.toNat

theorem finite (d e c h : Bool) : bits d e c h < 16 := by
  cases d <;> cases e <;> cases c <;> cases h <;> decide

theorem lookup (d e c h : Bool) :
    ((List.range 16).map (Json.bool ∘ choice))[bits d e c h]? = some (.bool (write d e c h)) := by
  have computed : choice (bits d e c h) = write d e c h := by
    cases d <;> cases e <;> cases c <;> cases h <;> decide
  simp [List.getElem?_range (finite d e c h),computed]

theorem restore_default (same cli env : Bool) :
    write true same cli env = true ↔ same = false := by simp [write]

theorem keep_env (same cli env : Bool) :
    write false same cli env = false ↔ env = true ∧ cli = false := by
  simp [write,and_comm]

theorem cli_override (same env : Bool) : write false same true env = true := by simp [write]

theorem suppressed (k : String) :
    key k = .null ↔ k.startsWith "/" ∨ k.startsWith "@" ∨ k.startsWith "_" := by
  simp [key,Export.publicKey]
  grind

theorem cli_eligible (k : String) (accepted : Export.eligible k = true) :
    key k = .str (Export.envName k) := by
  simp [Export.eligible] at accepted
  simp [key,accepted.1.1]

theorem alignment (keys : List String) (i : Nat) :
    ∃ names table, plan (.arr (keys.map Json.str)) = .ok (.arr [.arr names,table]) ∧
      names[i]? = keys[i]?.map key := by
  have strings : (keys.map Json.str).mapM Json.string? = some keys := by
    induction keys with
    | nil => rfl
    | cons k ks ih => simp [List.mapM_cons,Json.string?,ih]
  exact ⟨keys.map key, .arr ((List.range 16).map (Json.bool ∘ choice)), by simp [plan,strings]; rfl,
    by simp⟩

end Vnpm.Api.ConfigExport
