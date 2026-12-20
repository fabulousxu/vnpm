import Vnpm.Install.Extract

namespace Vnpm.Install.Extract

open Vnpm.Archive Integrity

theorem checked_against_claim (s : Source) (sri : String) (claim : s.claim = some sri) :
    ∃ v : Verified, s.payload = .checked v ∧ matchesDigest (parse sri) v.measured = true := by
  have valid := s.valid
  cases hp : s.payload <;> simp_all [allowed]

theorem unverified_cannot_satisfy (sri : String) (bytes : ByteArray) (hash : Hash) :
    authorize (some sri) (.measured bytes hash) = .error invalid := by
  simp [authorize, allowed]

theorem no_special_modes (archived mask processMask : Nat) (exe : Bool) :
    mode archived mask processMask exe < 512 := Nat.mod_lt _ (by decide)

theorem safe_member (m : Member) (part : String) (found : part ∈ m.path.parts) :
    part ≠ ".." ∧ part ≠ "." ∧ part ≠ "" ∧ ¬part.contains '/' := by
  have h := m.path.valid
  simp only [safePath, Bool.and_eq_true] at h
  have valid := List.all_eq_true.mp h.2 part found
  simp [safePart] at valid ⊢
  grind

theorem ignore_priority (p : Archive.Path) (seen : Std.HashSet String)
    (git : p.parts.getLast? = some ".gitignore")
    (npm : seen.contains (String.intercalate "/" (p.parts.dropLast ++ [".npmignore"])) = true) :
    destination p seen = .ok none := by
  simp [destination, git, npm]
  rfl

end Vnpm.Install.Extract
