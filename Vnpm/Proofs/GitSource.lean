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

theorem strict_lookup (g : Spec.Git) (ignore : Bool)
    (strict : ignore = false ∨ localRepo g = none) :
    lookupFolder g ignore = folder g.attrs := by
  rcases strict with off | remote
  · simp [lookupFolder,off]
  · simp [lookupFolder,remote]

theorem bind_directory_iff (attrs : Spec.GitAttributes) :
    bindDirectory attrs = true ↔ rawFolder attrs ≠ "" ∧
      ((∃ ref, attrs.commit = some ref ∧ ref ≠ "") ∨
       (∃ r, attrs.range = some r ∧ r ≠ "")) := by
  simp [bindDirectory,Option.any_eq_true]

theorem resolution_directory (req actual : Spec.GitAttributes)
    (ok : matchesResolution req actual = true) :
    rawFolder actual = installFolder req := by
  simp only [matchesResolution, Bool.and_eq_true, beq_iff_eq] at ok
  exact ok.1.symm

theorem bound_resolution (req actual : Spec.GitAttributes)
    (selected : bindDirectory req = true) (ok : matchesResolution req actual = true) :
    rawFolder actual = rawFolder req ∧ validId (actual.commit.getD "") = true ∧
      (validId (req.commit.getD "") = true → req.commit.getD "" = actual.commit.getD "") := by
  have path := (bind_directory_iff req).mp selected
  cases id : validId (actual.commit.getD "") <;>
    simp [matchesResolution,installFolder,selected,id,String.isEmpty_iff,path.1] at ok ⊢
  exact ⟨ok.1.symm, fun pin => by simpa [pin] using ok.2⟩

theorem resolved_directory (g : Spec.Git) (sha : Id)
    (moving : g.attrs.commit ≠ some sha.text) (nested : rawFolder g.attrs ≠ "") :
    scopedAddress g sha (rawFolder g.attrs) =
      resolved g sha ++ "::path:" ++ rawFolder g.attrs := by
  simp [scopedAddress,moving,String.isEmpty_iff,nested]

theorem fixed_directory (g : Spec.Git) (sha : Id)
    (fixed : g.attrs.commit = some sha.text) (path : String) :
    scopedAddress g sha path = resolved g sha := by
  simp [scopedAddress,fixed]

theorem retained_scope (g : Spec.Git) (sha : Id) (dir : String)
    (ok : folder g.attrs = some dir) :
    scopedAddress g sha (rawFolder g.attrs) = scopedAddress g sha dir := by
  have same : rawFolder g.attrs = dir := by
    unfold folder at ok
    dsimp only at ok
    split at ok
    · simp_all
    · simp [Option.bind_eq_some_iff, guard] at ok
      exact ok.2
  rw [same]

theorem local_checkout (g : Spec.Git) (repo dir : String)
    (localPath : localRepo g = some repo) :
    lookupFolder g true = some dir ↔
      (∀ s ∈ checkoutParts g.attrs, Archive.safePart s = true ∧ s.toLower ≠ ".git") ∧
      String.intercalate "/" (checkoutParts g.attrs) = dir := by
  simp [lookupFolder,localPath,Option.bind_eq_some_iff,guard]

theorem checkout_component (g : Spec.Git) (repo dir : String)
    (localPath : localRepo g = some repo) (ok : lookupFolder g true = some dir)
    (s : String) (mem : s ∈ (g.attrs.subdir.getD "").splitOn "/") :
    s ≠ ".." ∧ s.toLower ≠ ".git" ∧ s.contains '\x00' = false ∧
      s.contains '\\' = false ∧ s.contains ':' = false := by
  by_cases skip : s = "" ∨ s = "."
  · rcases skip with rfl | rfl <;>
      simp only [String.contains_char_eq, ne_eq, String.ext_iff, String.toLower, String.toList_map] <;>
      decide
  obtain ⟨empty,dot⟩ := not_or.mp skip
  have part : s ∈ checkoutParts g.attrs := by simp [checkoutParts, mem, empty, dot]
  have h := ((local_checkout g repo dir localPath).mp ok).1 s part
  simp [Archive.safePart] at h ⊢
  grind

theorem checkout_roundtrip (g : Spec.Git) (repo dir : String)
    (localPath : localRepo g = some repo) (ok : lookupFolder g true = some dir) :
    (dir.split '/').toList.map String.Slice.copy =
      if checkoutParts g.attrs = [] then [""] else checkoutParts g.attrs := by
  obtain ⟨safe,rfl⟩ := (local_checkout g repo dir localPath).mp ok
  have clean : ∀ s ∈ checkoutParts g.attrs, '/' ∉ s.toList := by
    intro s mem
    have h := (safe s mem).1
    simp [Archive.safePart] at h
    exact h.1.1.1.2
  exact String.toList_split_intercalate clean

theorem pinned (wanted : String) (commit : Id) (fixed : validId wanted = true)
    (ok : verify wanted commit = true) : commit.text = wanted := by
  simp [verify, fixed] at ok
  exact ok.symm

theorem declared_commit (attrs : Spec.GitAttributes) (ref : String) :
    declaredCommit attrs = some ref ↔ attrs.commit = some ref ∧ attrs.range = none ∧
      40 ≤ ref.length ∧ ref.length ≤ 64 ∧
      ∀ c ∈ ref.toList, c.isDigit = true ∨ 'a' ≤ c ∧ c ≤ 'f' := by
  simp [declaredCommit,Option.bind_eq_some_iff,guard,and_assoc]
  grind

theorem literal_declared (attrs : Spec.GitAttributes) (ref : String)
    (source : attrs.commit = some ref) (direct : attrs.range = none) (fixed : validId ref = true) :
    declaredCommit attrs = some ref := by
  simp [validId] at fixed
  rw [declared_commit]
  exact ⟨source,direct,by omega,by omega,fixed.2⟩

theorem exact_ref (claim : String) (names : List String) :
    ("refs/tags/" ++ claim ∈ names → declaredRef claim names = "refs/tags/" ++ claim) ∧
    ("refs/tags/" ++ claim ∉ names → "refs/heads/" ++ claim ∈ names →
      declaredRef claim names = "refs/heads/" ++ claim) ∧
    ("refs/tags/" ++ claim ∉ names → "refs/heads/" ++ claim ∉ names →
      declaredRef claim names = claim) := by
  simp [declaredRef]
  grind

theorem confirmed_commit (claim : String) (actual accepted : Id) :
    confirmCommit claim actual = .ok accepted ↔ actual = accepted ∧ accepted.text = claim := by
  unfold confirmCommit
  split <;> simp_all <;> grind

theorem declared_mismatch (claim : String) (actual : Id) (different : actual.text ≠ claim) :
    confirmCommit claim actual =
      .error s!"Commit mismatch: expected SHA {claim} and cloned HEAD {actual.text}" := by
  simp [confirmCommit, Ne.symm different]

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
