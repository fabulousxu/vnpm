import Vnpm.Api.ConfigStore
import Vnpm.Proofs.Config

namespace Vnpm.Api.ConfigStore

open Config

theorem lawfulSource : LawfulBEq Source :=
  { eq_of_beq := by intro a b; cases a <;> cases b <;> decide
    rfl := by intro a; cases a <;> decide }

attribute [local instance] lawfulSource

/-- The JS caller packs the own-property tests with the lowest priority
    at bit zero. JS values themselves do not pass through this projection. -/
def slots (has : Source → Bool) : List Source → Nat
  | [] => 0
  | s :: ss => 2 * slots has ss + (has s).toNat

theorem slots_bound (has : Source → Bool) (ss : List Source) :
    slots has ss < 2 ^ ss.length := by
  induction ss with
  | nil => simp [slots]
  | cons s ss ih =>
    rw [slots,List.length_cons,Nat.pow_succ]
    cases has s <;> simp [Bool.toNat] <;> omega

theorem slots_bit (has : Source → Bool) (ss : List Source) (s : Source) (hit : s ∈ ss) :
    (slots has ss).testBit (ss.idxOf s) = has s := by
  induction ss with
  | nil => contradiction
  | cons x xs ih =>
    rw [slots,List.idxOf_cons]
    split
    next eq =>
      have : x = s := by exact beq_iff_eq.mp eq
      subst x
      rw [Nat.testBit_zero]
      cases has s <;> simp [Bool.toNat,Nat.add_mod]
    next ne =>
      rw [Nat.testBit_succ]
      have div : (2 * slots has xs + (has x).toNat) / 2 = slots has xs := by
        cases has x <;> simp [Bool.toNat] <;> omega
      rw [div]
      apply ih
      exact (List.mem_cons.mp hit).resolve_left fun e => ne (beq_iff_eq.mpr e.symm)

theorem present (s : Source) : s ∈ levels := by cases s <;> decide

theorem lookup (has : Source → Bool) :
    owner (slots has levels) = priority.find? has := by
  unfold owner
  have eq : (fun s => (slots has levels).testBit (levels.idxOf s)) = has :=
    funext fun s => slots_bit _ _ _ (present s)
  rw [eq]

theorem table_correct (has : Source → Bool) :
    owners[slots has levels]? =
      some (((priority.find? has).map (Json.str ∘ Source.label)).getD .null) := by
  simp [owners,List.getElem?_range (slots_bound has levels),lookup]

theorem agrees (cfg : Layers) (key : String) :
    owner (slots (fun s => (cfg.read s key).isSome) levels) = (cfg.find key).map Prod.fst := by
  rw [lookup]
  unfold Layers.find
  generalize priority = order
  induction order with
  | nil => rfl
  | cons s ss ih =>
    cases h : cfg.read s key <;> simp [Layers.selectFrom,h,ih]

theorem winner (mask : Nat) (s : Source) (found : owner mask = some s) :
    mask.testBit (levels.idxOf s) = true ∧
    ∃ higher lower, priority = higher ++ s :: lower ∧
      ∀ p ∈ higher, mask.testBit (levels.idxOf p) = false := by
  simpa [owner,List.find?_eq_some_iff_append] using found

theorem file_exact (s : Source) :
    (file s).isSome = true ↔ ∃ l : Edit.Location, l.source = s := by
  constructor
  · intro h
    cases h' : file s with
    | none => simp [h'] at h
    | some l => exact ⟨l,by cases s <;> simp [file] at h' <;> subst l <;> rfl⟩
  · rintro ⟨l,rfl⟩
    cases l <;> rfl

theorem file_mode (l : Edit.Location) :
    mode l.source = (if l = .user then Json.num 0o600 else .num 0o666) := by
  cases l <;> rfl

theorem validate_levels (s : Source) :
    validate s = true ↔ s ≠ .defaults ∧ s ≠ .builtin ∧ s ≠ .cli := by
  cases s <;> decide

theorem load_once (s : Source) : loadOrder.count s = 1 := by cases s <;> decide

end Vnpm.Api.ConfigStore
