import Vnpm.Package.Query
import Vnpm.Proofs.Json
import Std.Data.String.ToNat

namespace Vnpm.Package.Query

theorem read_entire (data : Json) (unwrap : Bool) :
    ∃ fields, readOne data "" unwrap = .ok (some fields) ∧
      (asJson fields).get? "" = some data := by
  exact ⟨[("", some data)], rfl, Json.object_last [] "" data⟩

theorem nonempty_query (data : Json) (key : String) (unwrap : Bool) (h : key ≠ "") :
    readOne data key unwrap = readPath? key unwrap data "" (parse key) := by
  simp [readOne, h]

theorem assignObject_lookup (fields : Json.Fields) (key : String) (value : Option Json) :
    (assignObject fields key value).lookup key = value := by
  cases value with
  | some v => exact Json.lookup_put key v fields
  | none =>
    apply List.lookup_eq_none_iff.mpr
    intro p hp
    exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp hp).2))

theorem slots_extend {α : Type} (hole : α) (items : List α) (key : String) (i : Nat) (v : α)
    (index : Json.index? key = some i) (after : items.length ≤ i)
    (within : i - items.length ≤ 1000000) :
    assignSlots hole items key (some v) =
      .ok (items ++ List.replicate (i - items.length) hole ++ [v]) := by
  simp [assignSlots, index, Nat.not_lt.mpr after, Nat.not_lt.mpr within]
  rfl

/-- The allocation bound precedes construction of the sparse tail. -/
theorem slots_limit {α : Type} (hole : α) (items : List α) (key : String) (i : Nat) (v : α)
    (index : Json.index? key = some i) (large : 1000000 < i - items.length) :
    assignSlots hole items key (some v) =
      .error ⟨"ERANGE", "Sparse array exceeds vnpm's allocation limit"⟩ := by
  have after : ¬ i < items.length := by omega
  simp [assignSlots, index, after, large]
  rfl

theorem present_iff (xs : List (Option Draft)) (i : Nat) (v : Draft) :
    (toString i, v) ∈ Draft.present xs ↔ xs[i]? = some (some v) := by
  rw [Draft.present, List.mem_filterMap]
  constructor
  · rintro ⟨⟨x,j⟩,h,e⟩
    cases x with
    | none => contradiction
    | some w =>
      change some (toString j, w) = some (toString i, v) at e
      have h' := Prod.mk.inj (Option.some.inj e)
      have ij : j = i := Nat.repr_inj.mp h'.1
      obtain rfl := ij
      rw [← h'.2]
      exact List.mem_zipIdx_iff_getElem?.mp h
  · intro h
    exact ⟨(some v,i),List.mem_zipIdx_iff_getElem?.mpr h,rfl⟩

theorem absent_during_spread (xs : List (Option Draft)) (i : Nat) (h : xs[i]? = some none)
    (v : Draft) : (toString i, v) ∉ Draft.present xs := by
  intro mem
  have found := (present_iff ..).mp mem
  rw [h] at found
  cases found

theorem null_during_spread (xs : List (Option Draft)) (i : Nat)
    (h : xs[i]? = some (some (.packed .null))) :
    (toString i, Draft.packed .null) ∈ Draft.present xs :=
  (present_iff ..).mpr h

theorem sparse_slot (xs : List (Option Draft)) (key : String) (i : Nat) (v old : Draft)
    (index : Json.index? key = some i) (after : xs.length ≤ i)
    (within : i - xs.length ≤ 1000000) :
    Slot.assign ⟨.arr xs, key, old⟩ (some v) =
      .ok (.arr (xs ++ List.replicate (i - xs.length) none ++ [some v])) := by
  simp only [Slot.assign, Option.map_some, slots_extend _ _ _ _ _ index after within]
  rfl

theorem sparse_spread (xs : List (Option Draft)) (i j : Nat) (v w : Draft)
    (first : xs.length ≤ j) (before : j < i) :
    (toString j, w) ∉ Draft.present (xs ++ List.replicate (i - xs.length) none ++ [some v]) ∧
    (toString i, v) ∈ Draft.present (xs ++ List.replicate (i - xs.length) none ++ [some v]) := by
  have len : (xs ++ List.replicate (i - xs.length) (none : Option Draft)).length = i := by
    rw [List.length_append, List.length_replicate]
    omega
  constructor
  · apply absent_during_spread
    rw [List.getElem?_append_left (by omega), List.getElem?_append_right first,
      List.getElem?_replicate, ite_eq_left (by omega)]
  · rw [present_iff, List.getElem?_append_right (by omega), len, Nat.sub_self]
    rfl

theorem array_append (items : List Json) (value : Json)
    (small : Json.index? (toString items.length) = some items.length) :
    assignArray items (toString items.length) (some value) = .ok (items ++ [value]) := by
  simp only [assignArray, assignSlots, small]
  simp
  rfl

theorem read_array_item (items : List Json) (label raw key : String) (i : Nat) (value : Json)
    (index : Json.index? key = some i) (decimal : key.toInt?.isSome)
    (found : items[i]? = some value) :
    readPath raw false (.arr items) label [.key key] = .ok [(raw, some value)] := by
  have hx : key.toInt?.isNone = false := by simpa using decimal
  cases value <;> simp [readPath, readPath?, Except.map, hx, property?, index, found]

theorem writePath_safe {data result : Draft} {raw : String} {value : Option Json} {force : Bool}
    {path : List Step} (h : writePath raw value force data path = .ok result) :
    ∀ step ∈ path, blocked step = none := by
  induction path generalizing data result with
  | nil => simp
  | cons step rest ih =>
    rw [writePath] at h
    split at h
    · contradiction
    · rename_i safe
      intro x mem
      rcases List.mem_cons.mp mem with rfl | other
      · exact safe
      · split at h
        · contradiction
        · cases rest with
          | nil => contradiction
          | cons first tail =>
            simp only at h
            split at h
            · contradiction
            · rename_i _ child
              exact ih child x other

theorem Draft.edit_keys_safe {data result : Draft} {raw : String} {value : Option Json} {force : Bool}
    (h : data.edit raw value force = .ok result) (k : String) (mem : Step.key k ∈ parse raw) :
    k ≠ "__proto__" ∧ k ≠ "constructor" ∧ k ≠ "prototype" := by
  cases planned : writePath raw value force data (parse raw) with
  | error err =>
    unfold Draft.edit at h
    split at h
    · contradiction
    · rw [planned] at h
      contradiction
  | ok out =>
    have safe := writePath_safe planned (.key k) mem
    simpa [blocked, forbidden] using safe

theorem write_keys_safe {data result : Json} {raw : String} {value : Option Json} {force : Bool}
    (h : write data raw value force = .ok result) (k : String) (mem : Step.key k ∈ parse raw) :
    k ≠ "__proto__" ∧ k ≠ "constructor" ∧ k ≠ "prototype" := by
  cases e : (Draft.packed data).edit raw value force with
  | error _ => simp [write, e, Except.map] at h
  | ok _ => exact Draft.edit_keys_safe e k mem

end Vnpm.Package.Query
