import Vnpm.Api.PackGitRetry
import Vnpm.Proofs.GitRetry

namespace Vnpm.Api.PackGitRetry

open Package.GitRetry

theorem generated_ok (options : Options) (forever : Bool) (limit : Option Nat) (p : Plan)
    (ok : generated options forever limit = .ok p) :
    p.limit = limit ∧ p.delays.length ≤ 2 ∧
      (forever = false → schedule options = some p.delays) := by
  unfold generated at ok
  cases h : schedule options with
  | none => simp [h] at ok
  | some ds =>
    have bound := schedule_length options ds h
    cases forever
    · simp [h, pure, Except.pure] at ok
      subst p
      simp [bound]
      omega
    · cases ds with
      | nil => simp [h, pure, Except.pure] at ok; subst p; simp
      | cons x xs =>
        cases xs with
        | nil => simp [h, pure, Except.pure] at ok; subst p; simp
        | cons y ys =>
          simp [h, pure, Except.pure] at ok
          subst p
          simp only [List.length_cons] at bound
          simp only [List.length_cons, Bool.true_eq_false, false_implies, and_true, true_and]
          omega

theorem ordered (args : Json) (xs : List Json) (specified : args.get "retry" = .arr xs) :
    plan args = .ok ⟨(xs.take 2).map waitMs, none⟩ := by
  simp [plan, specified]

theorem cap (args : Json) (p : Plan) (ok : plan args = .ok p) : p.delays.length ≤ 2 := by
  unfold plan at ok
  split at ok
  · cases ok
    simp
    omega
  · exact (generated_ok _ _ _ _ ok).2.1
  · exact (generated_ok _ _ _ _ ok).2.1

/-- For every API plan, including explicit arrays and infinite retry
    requests, the executed loop respects the limit reported on the error. -/
theorem execution_limit (answers : Nat → IO.Process.BinOutput) (args : Json) (p : Plan)
    (ok : plan args = .ok p) :
    let result := (run (readAt answers) (fun _ => pure ()) p.delays).run 0
    1 ≤ result.2 ∧ result.2 ≤ attemptLimit ∧ result.1 = answers (result.2 - 1) := by
  obtain ⟨k, bound, value, _, _⟩ := run_reads answers p.delays 0
  have length := cap args p ok
  simp [value, attemptLimit]
  omega

theorem no_retry (options : Options) (limit : Option Nat)
    (valid : ¬options.maximum < options.minimum) (zero : count options.retries = 0) :
    generated options false limit = .ok ⟨[], limit⟩ := by
  simp [generated, schedule, valid, zero, pure, Except.pure]

end Vnpm.Api.PackGitRetry
