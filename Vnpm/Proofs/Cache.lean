import Vnpm.Proofs.Integrity
import Vnpm.Runtime.Cache

namespace Vnpm.Cache

theorem modified_row (claimed measured payload : String) (h : claimed ≠ measured) :
    validRow claimed measured payload = none := by
  simp [validRow, h]

theorem appended (key : String) (es : List Entry) (e : Entry) :
    find key (es ++ [e]) =
      if e.key = key then (some e).filter Entry.active else find key es := by
  by_cases h : e.key = key <;> simp [find, h]

theorem deleted (es : List Entry) (e : Entry) (h : e.integrity = "") :
    find e.key (es ++ [e]) = none := by
  simp [appended, Entry.active, h]

theorem latest (es : List Entry) (e : Entry) (h : e.integrity ≠ "") :
    find e.key (es ++ [e]) = some e := by
  simp [appended, Entry.active, h]

theorem listing_lookup (key : String) (es : List Entry) : (index es)[key]? = find key es := by
  rw [← List.reverse_reverse es]
  generalize es.reverse = xs
  induction xs with
  | nil => simp [index, find]
  | cons e xs ih =>
    rw [List.reverse_cons]
    rw [appended]
    unfold index at *
    rw [List.foldl_append]
    generalize List.foldl update (∅ : Index) xs.reverse = m at *
    by_cases he : e.key = key <;> cases ha : e.active <;>
      simp [update, he, ha, ih, Option.filter, Std.HashMap.getElem?_insert, Std.HashMap.getElem?_erase]

theorem index_append (prior : Index) (xs ys : List Entry) :
    index ys (index xs prior) = index (xs ++ ys) prior := by
  simp [index, List.foldl_append]

theorem replay_files (files : List (List Entry)) (prior : Index) :
    files.foldl (fun acc rows => index rows acc) prior = index files.flatten prior := by
  induction files generalizing prior with
  | nil => rfl
  | cons rows files ih => simp only [List.foldl_cons, ih, List.flatten_cons, index_append]

theorem listing_files (key : String) (files : List (List Entry)) :
    (files.foldl (fun acc rows => index rows acc) ({} : Index))[key]? =
      find key files.flatten := by
  rw [replay_files, listing_lookup]

/-- If no other bucket contains the key, scanning the whole cache gives
    exactly the direct lookup, including an absent or deleted key. -/
theorem isolated_lookup (key : String) (before after : List (List Entry)) (rows : List Entry)
    (first : ∀ e ∈ before.flatten, e.key ≠ key)
    (last : ∀ e ∈ after.flatten, e.key ≠ key) :
    ((before ++ rows :: after).foldl (fun acc es => index es acc) ({} : Index))[key]? =
      find key rows := by
  have h₁ : before.flatten.reverse.find? (·.key == key) = none := by
    simpa [List.find?_eq_none] using first
  have h₂ : after.flatten.reverse.find? (·.key == key) = none := by
    simpa [List.find?_eq_none] using last
  rw [listing_files]
  simp [find, List.find?_append, h₁, h₂]

theorem digest_path (h : Integrity.Hash) (parts : List String) (ok : content h = some parts) :
    ∃ bytes : ByteArray, bytes.size = h.alg.bytes ∧ Binary.base64 bytes = h.digest ∧
      parts = "content-v2" :: h.alg.label :: segments bytes := by
  simp [content, Option.bind_eq_some_iff, guard] at ok
  obtain ⟨bytes, valid, size, path⟩ := ok
  exact ⟨bytes, size, Binary.canonical _ _ valid, path.symm⟩

end Vnpm.Cache
