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

theorem digest_path (h : Integrity.Hash) (parts : List String) (ok : content h = some parts) :
    ∃ bytes : ByteArray, bytes.size = h.alg.bytes ∧ Binary.base64 bytes = h.digest ∧
      parts = "content-v2" :: h.alg.label :: segments bytes := by
  simp [content, Option.bind_eq_some_iff, guard] at ok
  obtain ⟨bytes, valid, size, path⟩ := ok
  exact ⟨bytes, size, Binary.canonical _ _ valid, path.symm⟩

end Vnpm.Cache
