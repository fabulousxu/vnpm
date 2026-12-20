import Vnpm.Install.BinLinks

namespace Vnpm.Install.BinLinks

theorem excludes_reserved (seen : Std.HashSet String) (rows : List Entry) (key : String)
    (reserved : seen.contains key = true) :
    key ∉ (choose seen rows).map Entry.destination := by
  induction rows generalizing seen with
  | nil => simp [choose]
  | cons e tail ih =>
    rw [choose]
    split
    · exact ih seen reserved
    · rename_i fresh
      simp only [List.map_cons, List.mem_cons, not_or]
      exact ⟨by rintro rfl; contradiction, ih _ (by simp [reserved])⟩

theorem unique (seen : Std.HashSet String) (rows : List Entry) :
    ((choose seen rows).map Entry.destination).Nodup := by
  induction rows generalizing seen with
  | nil => simp [choose]
  | cons e tail ih =>
    rw [choose]
    split
    · exact ih seen
    · rw [List.map_cons, List.nodup_cons]
      exact ⟨excludes_reserved _ _ _ (by simp), ih _⟩

theorem first_claim (e : Entry) (rows : List Entry) :
    (choose {} (e :: rows)).head? = some e := by simp [choose]

theorem safe_component (rel part : String) (valid : safe rel = true)
    (mem : part ∈ rel.splitOn "/") : part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  simp only [safe, Archive.safePath, Bool.and_eq_true, Bool.not_eq_true'] at valid
  have a := List.all_eq_true.mp valid.1.2 part mem
  have b := List.any_eq_false.mp valid.2 part mem
  simp [Archive.safePart] at a b
  grind

theorem ordinary_unchanged (data : ByteArray) (h : windows data = false) : repair data = data := by
  simp [repair, h]

theorem no_special_bits (old mask : Nat) : mode old mask < 512 := by
  simp only [mode]
  split <;> exact Nat.mod_lt _ (by decide)

end Vnpm.Install.BinLinks
