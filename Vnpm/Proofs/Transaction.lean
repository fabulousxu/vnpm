import Vnpm.Install.Transaction

namespace Vnpm.Install.Transaction

theorem no_overwrite (s : Store α) (src dst : String) (occupied : s dst ≠ .empty) :
    step s (.move src dst) = none := by
  cases h : s dst <;> cases hs : s src <;> simp_all [step]

private theorem restore_one (s : Store α) (k : String) (v : Slot α) :
    put (put s k v) k (s k) = s := by
  funext x
  by_cases eq : x = k <;> simp [put, eq]

private theorem restore_two (s : Store α) (src dst : String) (different : src ≠ dst)
    (available : s dst = .empty) :
    put (put (put (put s src .empty) dst (s src)) dst .empty) src (s src) = s := by
  funext x
  by_cases hx : x = src
  · simp [put, hx]
  by_cases hd : x = dst
  · simp [put, hd, Ne.symm different, available]
  simp [put, hx, hd]

theorem inverse_step {s t : Store α} {a : Action} (ok : step s a = some t) :
    step t a.inverse = some s := by
  cases a with
  | mkdir k =>
    cases h : s k <;> simp [step, h] at ok
    subst t
    simpa [Action.inverse, step, put, h] using restore_one s k .directory
  | rmdir k =>
    cases h : s k <;> simp [step, h] at ok
    subst t
    simpa [Action.inverse, step, put, h] using restore_one s k .empty
  | move src dst =>
    have ne : src ≠ dst := by
      intro eq
      subst dst
      cases h : s src <;> simp [step, h] at ok
    cases hs : s src <;> cases hd : s dst <;> simp [step, hs, hd] at ok
    all_goals
      subst t
      simpa [Action.inverse, step, put, hs, hd, ne] using restore_two s src dst ne hd

theorem append (s : Store α) (xs ys : List Action) :
    run s (xs ++ ys) = (run s xs).bind (fun t => run t ys) := by
  induction xs generalizing s with
  | nil => rfl
  | cons a xs ih => cases h : step s a <;> simp [run, h, ih]

/-- Applies to every completed prefix, including a failure between moving
    the old destination aside and publishing its replacement. -/
theorem rollback {s t : Store α} {xs : List Action} (done : run s xs = some t) :
    run t (undo xs) = some s := by
  induction xs generalizing s with
  | nil => simp [run] at done; subst t; rfl
  | cons a xs ih =>
    cases h : step s a with
    | none => simp [run, h] at done
    | some u =>
      have rest : run u xs = some t := by simpa [run, h] using done
      have inv : run t (undo xs) = some u := ih rest
      rw [show undo (a :: xs) = undo xs ++ [a.inverse] by simp [undo], append, inv]
      simp [run, inverse_step h]

end Vnpm.Install.Transaction
