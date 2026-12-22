import Vnpm.Diff.Files

namespace Vnpm.Diff

open Archive

theorem selected_entry (rules : List Filter) (entries : List Entry) (entry : Entry)
    (h : entry ∈ select rules entries) :
    entry ∈ entries ∧ entry.directory = false ∧ entry.regular = true ∧
      (rules = [] ∨ ∃ f ∈ rules, f.accept (normalize entry.originalName) = true) := by
  simpa [select, selected, matchesName, and_assoc] using h

theorem all_files (entries : List Entry) (entry : Entry) :
    entry ∈ select [] entries ↔
      entry ∈ entries ∧ entry.directory = false ∧ entry.regular = true := by
  simp [select, selected, matchesName]

theorem valid_utf8 (bytes : ByteArray) (s : String) (h : String.fromUTF8? bytes = some s) :
    Utf8.decode bytes = s := by
  simp [Utf8.decode, h]

end Vnpm.Diff
