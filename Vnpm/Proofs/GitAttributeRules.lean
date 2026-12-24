import Vnpm.Archive.GitAttributeRules

namespace Vnpm.Archive.GitAttributeRules

theorem rules_path (name : String) (ok : isRules name = true) :
    safePath (name.splitOn "/") = true ∧
    (∀ part ∈ name.splitOn "/", part.toLower ≠ ".git") ∧
    (name = ".gitattributes" ∨ name.endsWith "/.gitattributes" = true) := by
  simp [isRules,GitTree.contained] at ok
  exact ⟨ok.2.1,ok.2.2,ok.1⟩

theorem rule_selected (blobs : Array GitTree.Blob) (paths : Array String)
    (b : GitTree.Blob) (h : b ∈ applicable blobs paths) :
    b ∈ blobs ∧ isRules b.name = true := by
  simp only [applicable] at h
  split at h <;> simp only [Array.mem_filter] at h
  · exact h
  · exact h.1

theorem restart (c : Cursor) : advance c 10 = .start := by
  simp [advance]

theorem unchanged_pattern (raw : ByteArray) (c : Cursor) (i : Nat) (b : UInt8)
    (h : c ≠ .fields) : distinguish raw c i b = b := by
  simp [distinguish,h]

theorem change_requires_assignment (raw : ByteArray) (c : Cursor) (i : Nat) (b : UInt8)
    (h : distinguish raw c i b ≠ b) :
    c = .fields ∧ (b = 115 ∨ b = 117) ∧
    (keyBefore raw i "text=".toUTF8 ∨ keyBefore raw i "crlf=".toUTF8 ∨
      keyBefore raw i "ident=".toUTF8) ∧
    (wordAt raw i "set".toUTF8 ∨ wordAt raw i "unset".toUTF8) ∧
    distinguish raw c i b = b - 32 := by
  unfold distinguish at *
  split at h
  · rename_i ok
    rw [ite_eq_left ok]
    simp only [Bool.and_eq_true, Bool.or_eq_true, beq_iff_eq] at ok
    exact ⟨ok.1.1.1,ok.1.1.2,or_assoc.mp ok.1.2,ok.2,rfl⟩
  · contradiction

theorem fold_size (raw : ByteArray) (s : State) (xs : List UInt8) :
    (xs.foldl (step raw) s).2.size = s.2.size + xs.length := by
  induction xs generalizing s with
  | nil => simp
  | cons b xs ih =>
    rw [List.foldl_cons,ih]
    simp only [step,ByteArray.size_push,List.length_cons]
    omega

theorem query_size (raw : ByteArray) : (query raw).size = raw.size := by
  unfold query
  split
  · rw [← Array.foldl_toList,fold_size]
    change 0 + raw.data.toList.length = raw.size
    simp
  · rfl

end Vnpm.Archive.GitAttributeRules
