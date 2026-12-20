import Vnpm.CLI.Display

namespace Vnpm.CLI.Display

theorem control_allowed (c : Char) (rest : List Char) (special : control c = true)
    (raw : allowed c rest = true) : c = '\x1b' ∧ sgr rest = true := by
  simpa [allowed, special] using raw

theorem visible_printable (c : Char) (special : control c = true) :
    32 ≤ (visible c).toNat ∧ (visible c).toNat ≤ 126 := by
  simp [control] at special
  let n := if c.toNat ≤ 31 then c.toNat + 64 else c.toNat - 64
  have h : n.isValidChar := by unfold Nat.isValidChar n; split <;> omega
  have eq : (Char.ofNat n).toNat = n := by
    simp [Char.ofNat, h, Char.toNat, Char.ofNatAux]
  change 32 ≤ (Char.ofNat n).toNat ∧ (Char.ofNat n).toNat ≤ 126
  rw [eq]
  unfold n
  split <;> omega

theorem untouched (s : String) (plain : ∀ c ∈ s.toList, control c = false) :
    format s = s.replace "\r\n" "\n" := by
  have h : s.toList.any control = false :=
    List.any_eq_false.mpr fun c mem eq => Bool.false_ne_true ((plain c mem).symm.trans eq)
  simp [format, h]

end Vnpm.CLI.Display
