import Vnpm.Package.GitRetry

namespace Vnpm.Package.GitRetry

open IO.Process

theorem schedule_invalid (o : Options) : schedule o = none ↔ o.maximum < o.minimum := by
  unfold schedule
  split
  · simp_all
  · split <;> simp_all

theorem schedule_length (o : Options) (delays : List Nat) (ok : schedule o = some delays) :
    delays.length = min (count o.retries) 2 := by
  unfold schedule at ok
  split at ok
  · contradiction
  cases h : count o.retries with
  | zero => simp [h] at ok; subst delays; rfl
  | succ n =>
    cases n with
    | zero => simp [h] at ok; subst delays; rfl
    | succ k =>
      simp [h] at ok
      subst delays
      simp

theorem retryable_iff (out : BinOutput) :
    retryable out = true ↔ out.exitCode ≠ 0 ∧ out.exitCode ≠ 124 ∧
      ∃ message, String.fromUTF8? out.stderr = some message ∧ connection message = true := by
  cases h : String.fromUTF8? out.stderr <;> simp [retryable, h, and_assoc]

theorem stops {m : Type → Type} [Monad m] [LawfulMonad m] (out : BinOutput)
    (pause : Nat → m Unit) (delays : List Nat) (no : retryable out = false) :
    run (pure out) pause delays = pure out := by
  cases delays <;> simp [run, no]

theorem success (out : BinOutput) (ok : out.exitCode = 0) :
    retryable out = false := by
  simp [retryable, ok]

theorem timed_out (out : BinOutput) (stop : out.exitCode = 124) :
    retryable out = false := by
  simp [retryable, stop]

/-- Observe exactly the reads made by the executable retry loop for an
    arbitrary sequence of outcomes. Waiting has no effect on this counter. -/
def readAt (answers : Nat → BinOutput) : StateM Nat BinOutput :=
  fun n => (answers n, n + 1)

theorem run_reads (answers : Nat → BinOutput) (delays : List Nat) (start : Nat) :
    ∃ k, k ≤ delays.length ∧
      (run (readAt answers) (fun _ => pure ()) delays).run start =
        (answers (start + k), start + k + 1) ∧
      (∀ i < k, retryable (answers (start + i)) = true) ∧
      (k = delays.length ∨ retryable (answers (start + k)) = false) := by
  induction delays generalizing start with
  | nil => exact ⟨0, by simp, rfl, by simp, Or.inl rfl⟩
  | cons d tail ih =>
    have step :
        (run (readAt answers) (fun _ => pure ()) (d :: tail)).run start =
          if retryable (answers start) then
            (run (readAt answers) (fun _ => pure ()) tail).run (start + 1)
          else (answers start, start + 1) := by
      simp only [run, pure_bind]
      change (if retryable (answers start) then run (readAt answers) (fun _ => pure ()) tail
        else pure (answers start)) (start + 1) = _
      split <;> rfl
    cases h : retryable (answers start) with
    | false =>
      exact ⟨0, by simp, by simp [step, h], by simp, Or.inr h⟩
    | true =>
      obtain ⟨k, bound, result, earlier, last⟩ := ih (start + 1)
      have index : start + 1 + k = start + (k + 1) := by omega
      rw [index] at result last
      refine ⟨k + 1, by simpa, by simp [step, h, result], ?_, ?_⟩
      · intro i before
        cases i with
        | zero => exact h
        | succ j =>
          rw [show start + (j + 1) = start + 1 + j by omega]
          exact earlier j (by omega)
      · simpa using last

theorem at_most_three (answers : Nat → BinOutput) (o : Options) (delays : List Nat)
    (ok : schedule o = some delays) :
    let result := (run (readAt answers) (fun _ => pure ()) delays).run 0
    1 ≤ result.2 ∧ result.2 ≤ 3 ∧ result.1 = answers (result.2 - 1) := by
  obtain ⟨k, bound, value, _, _⟩ := run_reads answers delays 0
  rw [schedule_length o delays ok] at bound
  simp [value]
  omega

end Vnpm.Package.GitRetry
