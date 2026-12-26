import Vnpm.CLI.TraceState

namespace Vnpm.CLI.Trace

/-- A fresh path is requested only by an accepted, live boundary event,
    and adding that path cannot exceed the invocation cap. -/
theorem LogPolicy.rotate_iff (p : LogPolicy) (level : String) (files written : Nat)
    (buffered : Bool) :
    p.action level files written buffered = .rotate ↔
      level ≠ "pause" ∧ level ≠ "resume" ∧ (level = "timing" → p.timing = true) ∧
      buffered = false ∧ p.perFile ≤ written + 1 ∧ files + 1 ≤ p.maxFiles := by
  simp [action, Nat.succ_le_iff]
  grind

theorem LogPolicy.close_iff (p : LogPolicy) (level : String) (files written : Nat)
    (buffered : Bool) :
    p.action level files written buffered = .close ↔
      level ≠ "pause" ∧ level ≠ "resume" ∧ (level = "timing" → p.timing = true) ∧
      buffered = false ∧ p.perFile ≤ written + 1 ∧ p.maxFiles ≤ files := by
  simp [action]
  grind

theorem LogPolicy.ignore_iff (p : LogPolicy) (level : String) (files written : Nat)
    (buffered : Bool) :
    p.action level files written buffered = .ignore ↔
      level = "pause" ∨ level = "resume" ∨ (level = "timing" ∧ p.timing = false) := by
  simp [action]
  grind

namespace Clock

private theorem replace_lookup (running : List (String × Nat)) (key : String) (opened now : Nat)
    (found : running.lookup key = some opened) :
    (running.map (fun p => if p.1 == key then (key, now) else p)).lookup key = some now := by
  induction running with
  | nil => simp at found
  | cons p rest ih =>
    obtain ⟨name, time⟩ := p
    by_cases eq : name = key
    · simp [eq]
    · have ne : (key == name) = false := by simp [Ne.symm eq]
      simp [List.lookup_cons, ne] at found
      simpa [eq, List.lookup_cons, ne] using ih found

/-- Includes re-starting a timer before its previous stop. -/
theorem start_lookup (s : Clock) (key : String) (now : Nat) (active : s.listening = true) :
    (s.start key now).running.lookup key = some now := by
  cases found : s.running.lookup key with
  | none => simp [start, active, found, List.lookup_append]
  | some opened => simpa [start, active, found] using replace_lookup s.running key opened now found

theorem start_stop (s : Clock) (key : String) (opened now : Nat) (active : s.listening = true) :
    ((s.start key opened).stop key now).2 = some (timed key opened now) := by
  have listening : (s.start key opened).listening = true := by
    simp [start, active]
    split <;> rfl
  simp [stop, listening, start_lookup s key opened active]

theorem off_quiet (s : Clock) (key : String) (now : Nat) :
    s.off.start key now = s.off ∧ s.off.stop key now = (s.off, none) := by
  simp [off, start, stop]

theorem stop_missing (s : Clock) (key : String) (now : Nat) (active : s.listening = true)
    (missing : s.running.lookup key = none) :
    s.stop key now = (s, some (event .silly "timing" ("Tried to end timer that doesn't exist: " ++ key))) := by
  simp [stop, active, missing]

/-- The timing JSON has precisely the open timer keys, with the two
    signed offsets used by the reference implementation. -/
theorem pending_entry (s : Clock) (duration : Nat) (name : String) (v : Json) :
    (name,v) ∈ s.pending duration ↔ ∃ opened, (name,opened) ∈ s.running ∧
      v = .arr [.num (Int.ofNat opened - Int.ofNat s.origin),
        .num (Int.ofNat duration - Int.ofNat s.origin)] := by
  simp [pending, eq_comm]
  grind

theorem stop_pending (s : Clock) (key name : String) (opened now duration : Nat) (v : Json)
    (active : s.listening = true) (found : s.running.lookup key = some opened) :
    (name,v) ∈ (s.stop key now).1.pending duration ↔
      name ≠ key ∧ (name,v) ∈ s.pending duration := by
  simp [pending_entry, stop, active, found]
  grind

end Clock

end Vnpm.CLI.Trace
