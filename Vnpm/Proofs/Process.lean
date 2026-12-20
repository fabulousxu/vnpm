import Vnpm.Lifecycle.Process

namespace Vnpm.Lifecycle.Process

theorem exited (code : Nat) (h : code < 256) : decode code = .exited code := by
  simp [decode,h]

theorem signaled (number : Nat) (h : number < 256) :
    decode (256 + number) = .signaled number := by
  have low : ¬256 + number < 256 := by omega
  have high : 256 + number < 512 := by omega
  simp [decode,low,high]

theorem failed (errno : Nat) : decode (512 + errno) = .failed errno := by
  have low : ¬512 + errno < 256 := by omega
  have high : ¬512 + errno < 512 := by omega
  simp [decode,low,high]

theorem signal_ne_exit (number : Nat) (h : number < 128) :
    decode (256 + number) ≠ decode (128 + number) := by
  rw [signaled _ (by omega), exited _ (by omega)]
  intro e
  contradiction

theorem direct {tool : String} (h : tool.contains '/' = true) (env : Config.Environment) :
    candidates tool env = [tool] := by simp [candidates,h]

end Vnpm.Lifecycle.Process
