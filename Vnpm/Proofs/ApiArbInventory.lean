import Vnpm.Api.ArbInventory

namespace Vnpm.Api.ArbInventory

open Graph.Inventory

theorem first_own (k : Field) :
    ((addReads k).map Read.toJson).head? = some (.arr [.str "own"]) := by
  cases k <;> rfl

theorem fallback_last (k : Field) :
    (addReads k).getLast? = some .fallback := by
  cases k <;> rfl

theorem legacy_iff (k : Field) : Read.legacy ∈ addReads k ↔ k = .license := by
  cases k <;> decide

theorem projection_iff (k : Field) : (member k).isSome = true ↔ k = .license ∨ k = .funding := by
  cases k <;> decide

theorem singular_source (pkg : Json) (name : String) (rest : List LicenseSource)
    (h : Package.Update.truthy (pkg.get name) = true) :
    readLicense pkg (.singular name :: rest) = pkg.get? name := by
  simp [readLicense,h]

theorem plural_stops (pkg : Json) (name : String) (rest : List LicenseSource)
    (h : pkg.get name = .arr []) :
    readLicense pkg (.plural name :: rest) = none := by
  simp [readLicense,h]

theorem plural_fallback (pkg : Json) (name : String) (rest : List LicenseSource)
    (h : ∀ xs, pkg.get name ≠ .arr xs) :
    readLicense pkg (.plural name :: rest) = readLicense pkg rest := by
  rw [readLicense]
  split
  · rename_i xs hx
    exact (h xs hx).elim
  · rfl

theorem keys_unique : (fields.map Field.label).Nodup := by decide

theorem action_table (occupied same : Bool) :
    (row occupied)[same.toNat]? = some (action occupied same).toJson := by
  cases occupied <;> cases same <;> rfl

theorem replaces_iff (occupied same : Bool) :
    action occupied same = .replace ↔ occupied = true ∧ same = false := by
  cases occupied <;> cases same <;> decide

theorem keeps_iff (occupied same : Bool) :
    action occupied same = .keep ↔ occupied = true ∧ same = true := by
  cases occupied <;> cases same <;> decide

end Vnpm.Api.ArbInventory
