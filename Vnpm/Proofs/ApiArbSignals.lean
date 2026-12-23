import Vnpm.Api.ArbSignals

namespace Vnpm.Api.ArbSignals

theorem unique (platform : String) : (names platform).Nodup := by
  unfold names
  split
  · decide
  · split <;> decide

theorem count (platform : String) :
    (names platform).length =
      if platform == "win32" then 5 else if platform == "linux" then 18 else 13 := by
  unfold names
  split
  · rfl
  · split <;> rfl

theorem includes_interrupt (platform : String) :
    "SIGINT" ∈ names platform ∧ "SIGTERM" ∈ names platform := by
  unfold names
  split
  · decide
  · split <;> decide

theorem terminal_group (platform : String) :
    "SIGQUIT" ∈ names platform ↔ platform ≠ "win32" := by
  simp [names,common,posix]
  split <;> simp_all

theorem linux_only (platform : String) : "SIGPWR" ∈ names platform ↔ platform = "linux" := by
  unfold names
  split
  · simp_all [common]
  · split <;> simp_all [common,posix,linux]

theorem no_growth (count maximum : Nat) :
    reserve count maximum = none ↔ count < maximum := by
  simp [reserve]

theorem minimal_room (count maximum : Nat) :
    (reserve count maximum).getD maximum = max maximum (count + 1) := by
  unfold reserve
  split <;> simp <;> omega

theorem listener_bound (n m : Nat) (size : n < 9007199254740991) (valid : m ≤ 9007199254740991)
    (full : m ≤ n) :
    plan (.arr [.str "limit",.num ⟨.ofNat n,0⟩,.num ⟨.ofNat m,0⟩]) = .ok (.num ⟨.ofNat (n + 1),0⟩) := by
  change (if n < 9007199254740991 ∧ m ≤ 9007199254740991 then
      Except.ok ((reserve n m).map Json.num |>.getD .null)
    else Except.error invalid) = _
  rw [ite_eq_left ⟨size,valid⟩,reserve,ite_eq_left full]
  rfl

theorem relay_only_last (remaining : Nat) :
    relay remaining = true ↔ remaining = 0 := by simp [relay]

end Vnpm.Api.ArbSignals
