import Vnpm.Package.Query
import Vnpm.Proofs.Json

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

theorem array_append (items : List Json) (value : Json)
    (small : Json.index? (toString items.length) = some items.length) :
    assignArray items (toString items.length) (some value) = .ok (items ++ [value]) := by
  simp only [assignArray, small]
  simp
  rfl

theorem read_array_item (items : List Json) (label raw key : String) (i : Nat) (value : Json)
    (index : Json.index? key = some i) (decimal : key.toInt?.isSome)
    (found : items[i]? = some value) :
    readPath raw false (.arr items) label [.key key] = .ok [(raw, some value)] := by
  have hx : key.toInt?.isNone = false := by simpa using decimal
  cases value <;> simp [readPath, readPath?, Except.map, hx, property?, index, found]

theorem writePath_safe {data result : Json} {raw : String} {value : Option Json} {force : Bool}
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

theorem write_keys_safe {data result : Json} {raw : String} {value : Option Json} {force : Bool}
    (h : write data raw value force = .ok result) (k : String) (mem : Step.key k ∈ parse raw) :
    k ≠ "__proto__" ∧ k ≠ "constructor" ∧ k ≠ "prototype" := by
  cases planned : writePath raw value force data (parse raw) with
  | error err =>
    cases data <;> simp [write, planned] at h
  | ok out =>
    have safe := writePath_safe planned (.key k) mem
    simpa [blocked, forbidden] using safe

end Vnpm.Package.Query
