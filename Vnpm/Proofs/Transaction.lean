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

theorem permit_requires_endpoints {a : Action} {rows : List (String × Slot α)}
    (ok : permit a rows) : rows.map Prod.fst = a.paths := by
  simp [permit] at ok
  exact ok.1

theorem permit_exact (s : Store α) (a : Action) :
    permit a (a.paths.map fun path => (path, s path)) = (step s a).isSome := by
  cases a with
  | mkdir p | rmdir p => cases h : s p <;> simp [permit, Action.paths, step, put, h]
  | move src dst =>
    by_cases eq : src = dst
    · subst dst
      cases h : s src <;> simp [permit, Action.paths, step, put, h]
    · cases h : s src <;> cases h' : s dst <;> simp [permit, Action.paths, step, put, eq, h, h']

theorem recover_record (log : Array Action) (a : Action) :
    recover (record log a) = a.inverse :: recover log := by
  simp [record, recover, undo]

/-- Given a consistent observation of both endpoints, a permitted action
    extends the completed prefix and keeps the exact journal reversible. -/
theorem recorded_rollback {s t : Store α} {log : Array Action} {a : Action}
    (done : run s log.toList = some t)
    (allowed : permit a (a.paths.map fun path => (path, t path))) :
    ∃ u, step t a = some u ∧ run s (record log a).toList = some u ∧
      run u (recover (record log a)) = some s := by
  rw [permit_exact] at allowed
  obtain ⟨u, advance⟩ := Option.isSome_iff_exists.mp allowed
  have result : run s (record log a).toList = some u := by
    rw [record, Array.toList_push, append, done]
    simp [run, advance]
  exact ⟨u, advance, result, rollback result⟩

end Vnpm.Install.Transaction
