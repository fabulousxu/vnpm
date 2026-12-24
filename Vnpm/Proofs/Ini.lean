import Vnpm.Config.Input
import Vnpm.Proofs.Json

namespace Vnpm.Config.Ini

theorem put_unrelated (entries : Json.Fields) (key other : String) (array : Bool) (v : Json)
    (diff : other ≠ key) :
    (putValue entries key array v).lookup other = entries.lookup other := by
  unfold putValue
  split
  · rfl
  · exact Json.lookup_put_other diff ..

theorem put_first (entries : Json.Fields) (key : String) (v : Json)
    (allowed : key ≠ "__proto__") (fresh : entries.lookup key = none) :
    (putValue entries key true v).lookup key = some (.arr [v]) := by
  simp [putValue, allowed, Json.lookup_put, fresh, appendValue]

theorem preserve_array (entries : Json.Fields) (key : String) (array : Bool) (xs : List Json) (v : Json)
    (allowed : key ≠ "__proto__") (found : entries.lookup key = some (.arr xs)) :
    (putValue entries key array v).lookup key = some (.arr (xs ++ [v])) := by
  simp [putValue, allowed, Json.lookup_put, found, appendValue]

theorem promote_or_replace (entries : Json.Fields) (key : String) (array : Bool) (old v : Json)
    (allowed : key ≠ "__proto__") (found : entries.lookup key = some old)
    (scalar : ∀ xs, old ≠ .arr xs) :
    (putValue entries key array v).lookup key =
      some (if array then .arr [old, v] else v) := by
  simp only [putValue, beq_eq_false_iff_ne.mpr allowed, Bool.false_eq_true, ↓reduceIte,
    Json.lookup_put, found]
  cases old <;> first | rfl | exact False.elim (scalar _ rfl)

/-- A duplicate key keeps the same slot even if its value changes type. -/
theorem put_order (entries : Json.Fields) (key : String) (array : Bool) (v old : Json)
    (found : entries.lookup key = some old) :
    (putValue entries key array v).map Prod.fst = entries.map Prod.fst := by
  unfold putValue
  split
  · rfl
  · generalize appendValue _ _ _ = next
    induction entries with
    | nil => contradiction
    | cons item rest ih =>
      obtain ⟨name,x⟩ := item
      by_cases eq : key = name
      · simp [Json.put, eq]
      · simp [List.lookup_cons, beq_eq_false_iff_ne.mpr eq] at found
        simp [Json.put, eq, ih found]

theorem ignore_reserved (doc : Document) (line : String) (v : Json) (array : Bool) :
    putValue doc.entries "__proto__" array v = doc.entries ∧
    openSection doc "__proto__" = doc ∧
    readEntry doc (some "__proto__") line = doc := by
  simp [putValue, openSection, readEntry]

theorem section_local (doc : Document) (name key raw : String) (diff : key ≠ name) :
    (readEntry doc (some name) raw).entries.lookup key = doc.entries.lookup key := by
  simp only [readEntry]
  split
  · rfl
  · split
    · exact Json.lookup_put_other diff ..
    · exact Json.lookup_put_other diff ..
    · rfl

theorem section_update (doc : Document) (name line : String) (xs : Json.Fields)
    (allowed : name ≠ "__proto__") (found : doc.entries.lookup name = some (.obj xs)) :
    (readEntry doc (some name) line).entries.lookup name = some (.obj (decodeLine xs line)) := by
  simp [readEntry, allowed, found, Json.lookup_put]

theorem nest_unrelated (s : Sparse) (entries : Json.Fields) (key other leaf : String) (v : Json)
    (path : List String) (diff : other ≠ key) :
    (nest s entries leaf v (key :: path)).1.lookup other = entries.lookup other :=
  Json.lookup_put_other diff ..

theorem nest_direct (s : Sparse) (entries : Json.Fields) (leaf : String) (v : Json) :
    (nest s entries leaf v []).1.lookup leaf = some v :=
  Json.lookup_put ..

theorem length_assignment (s : Sparse) (name : String) (xs : List Json)
    (raw : String) (brackets : Bool) (value : Json)
    (found : assignment? raw = some ("length",brackets,value)) :
    decodeSlot s name xs raw = setProperty s [name] xs "length" value := by
  simp [decodeSlot,found]

theorem failed_line (r : Reader) (lines : List String) (e : String)
    (failed : r.doc.sparse.error = some e) : lines.foldl step r = r := by
  induction lines with
  | nil => rfl
  | cons line lines ih =>
    have skip : step r line = r := by simp [step,failed]
    simp [skip,ih]

theorem null_root (s : Sparse) (entries : Json.Fields) (key leaf : String) (v : Json)
    (ready : s.error = none) (root : entries.lookup key = some .null) (origin : Bool := false) :
    (nest s entries leaf v [key] origin).2.error = some (nullParentError leaf []) := by
  simp [nest, root, insertAt, ready]

theorem null_root_parent (s : Sparse) (entries : Json.Fields) (key mid leaf : String)
    (rest : List String) (v : Json) (ready : s.error = none) (root : entries.lookup key = some .null) (origin : Bool := false) :
    (nest s entries leaf v (key :: mid :: rest) origin).2.error =
      some "Cannot convert undefined or null to object" := by
  cases rest <;> simp [nest, root, insertAt, ready, nullParentError]

theorem renamed_parent (moved : List String) (key : String) (rest : List String)
    (movedKey : key ∈ moved) :
    parentKeys moved (key :: rest) = key.replace "\\." "." :: rest := by
  simp [parentKeys, movedKey]

theorem skip_blank (r : Reader) (raw : String) (blank : JS.trim raw = "") :
    step r raw = r := by
  simp [step, blank, String.isEmpty]

theorem no_flat_section (fields : Json.Fields) : flatValues (.obj fields) = [] := rfl

theorem line_ending (doc : Document) :
    encode doc = "" ∨ ∃ body, body ≠ "" ∧ encode doc = body ++ "\n" := by
  simp only [encode]
  generalize JS.trim _ = body
  split
  · exact Or.inl rfl
  · rename_i h
    exact Or.inr ⟨body, fun e => h (by rw [e]; rfl), rfl⟩

end Vnpm.Config.Ini
