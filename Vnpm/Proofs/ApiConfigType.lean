import Vnpm.Api.ConfigType
import Vnpm.Proofs.Umask

namespace Vnpm.Api.ConfigType

open Config.Umask

theorem mask_rejected (s : String) :
    permission s = .null ↔ parse s = none := by
  unfold permission parse
  cases h : classify s.toList with
  | none => simp
  | some t => cases t <;> simp [token]

theorem mask_accepted (s : String) (n : Nat) (parsed : parse s = some n) :
    ∃ t, classify s.toList = some t ∧ permission s = token t ∧ number t = n := by
  obtain ⟨t,found,e⟩ := Option.map_eq_some_iff.mp parsed
  exact ⟨t,found,by simp [permission,found],e⟩

theorem octal_frame (cs : List Char) :
    permission (String.ofList ('0' :: 'o' :: cs)) = .arr [.num 8,.str (String.ofList cs)] ↔
      cs ≠ [] ∧ ∀ c ∈ cs, '0' ≤ c ∧ c ≤ '7' := by
  simp [permission,classify,octal]
  split <;> simp_all [token,octalDigit] <;> grind

theorem decimal_frame (c : Char) (cs : List Char) (nz : c ≠ '0') :
    permission (String.ofList (c :: cs)) = .arr [.num 10,.str (String.ofList (c :: cs))] ↔
      ∀ d ∈ c :: cs, d.isDigit := by
  simp [permission,classify,nz]
  split <;> simp_all [token] <;> grind

theorem floor_accepts (s : String) :
    s.toNat?.any inRange = true ↔ ∃ n, s.toNat? = some n ∧ n / 512 = 0 := by
  cases h : s.toNat? <;> simp [permission_bits]

theorem version_ok (s : String) (v : SemVer.Version) (parsed : SemVer.parse s = some v) :
    version (.str s) = .ok (.str v.format) := by
  simp [version,SemVer.valid,parsed]

theorem version_error (s : String) (failed : SemVer.parse s = none) :
    version (.str s) = .ok .null := by
  simp [version,SemVer.valid,failed]

theorem bad_mode (mode s : String) (h : mode ≠ "text") (h' : mode ≠ "floor") :
    mask (.arr [.str mode,.str s]) = .error invalid := by
  simp [mask,h,h']

end Vnpm.Api.ConfigType
