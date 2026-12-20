import Vnpm.Archive.GitTree

namespace Vnpm.Package.GitSource

theorem local_absolute (g : Spec.Git) (repo : String) (ok : localRepo g = some repo) :
    repo.startsWith "/" = true ∧ repo.startsWith "//" = false ∧ repo.contains '\x00' = false := by
  simp [localRepo, Option.bind_eq_some_iff, guard] at ok ⊢
  grind

theorem safe_subdirectory (attrs : Spec.GitAttributes) (dir : String) (ok : folder attrs = some dir) :
    dir = "" ∨ Archive.safePath (dir.splitOn "/") = true := by
  unfold folder at ok
  dsimp only at ok
  split at ok
  · simp_all
  · simp [Option.bind_eq_some_iff, guard] at ok
    grind

theorem pinned (wanted : String) (commit : Id) (fixed : validId wanted = true)
    (ok : verify wanted commit = true) : commit.text = wanted := by
  simp [verify, fixed] at ok
  exact ok.symm

theorem ref_argument (ref : String) (ok : safeRef ref = true) :
    ref.startsWith "-" = false ∧ ref.contains ".." = false ∧
      ∀ c ∈ ref.toList, c.toNat > 32 ∧ c.toNat ≠ 127 := by
  simp [safeRef] at ok ⊢
  exact ⟨ok.1.1.1.2, ok.1.1.2, fun c h => (ok.2 c h).1⟩

end Vnpm.Package.GitSource

namespace Vnpm.Archive.GitTree

theorem relative_safe (subdir input name : String) (ok : relative subdir input = some name) :
    contained name = true ∧ (subdir = "" ∧ name = input ∨ input.startsWith (subdir ++ "/") = true ∧
      name = (input.drop (subdir.length + 1)).toString) := by
  unfold relative at ok
  split at ok
  · simp_all [Option.bind_eq_some_iff, guard]
    grind
  · split at ok
    · simp_all [Option.bind_eq_some_iff, guard]
      grind
    · simp at ok

theorem blob_checked (b : Blob) (input payload : ByteArray) (pos : Nat)
    (ok : b.read input pos = some payload) :
    b.endPos pos ≤ input.size ∧ input.extract pos (pos + b.header.size) = b.header ∧
      input[pos + b.header.size + b.size]? = some 10 ∧ payload.size = b.size := by
  simp [Blob.read, Option.bind_eq_some_iff, guard, Blob.endPos] at ok
  simp [Blob.endPos]
  grind [ByteArray.size_extract]

end Vnpm.Archive.GitTree
