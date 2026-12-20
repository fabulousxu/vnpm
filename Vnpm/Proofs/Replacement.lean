import Vnpm.Install.Replacement
import Vnpm.Proofs.Transaction

namespace Vnpm.Install.Transaction.Replacement

theorem move_ready {s : Store α} {src dst : String} (present : s src ≠ .empty)
    (available : s dst = .empty) :
    step s (.move src dst) = some (put (put s src .empty) dst (s src)) := by
  cases h : s src <;> simp_all [step]

theorem one (r : Replacement) (s : Store α) (ready : r.Ready s) (apart : r.paths.Nodup) :
    ∃ t, run s r.actions = some t ∧ r.Installed s t ∧ ∀ p ∉ r.paths, t p = s p := by
  obtain ⟨dest,backup,source⟩ := r
  cases backup with
  | none =>
    cases source with
    | none =>
      simp [Ready] at ready
      exact ⟨s,rfl,by simp [Installed,desired,ready],fun _ _ => rfl⟩
    | some src =>
      simp [Ready] at ready
      simp [paths] at apart
      refine ⟨put (put s src .empty) dest (s src),?_,?_,?_⟩
      · simp [run,actions,move_ready ready.2 ready.1]
      · simp [Installed,desired,put,Ne.symm apart]
      · intro p hp
        simp [paths] at hp
        simp [put,hp]
  | some old =>
    have first : s dest ≠ .empty ∧ s old = .empty := ready.1
    let saved := put (put s dest .empty) old (s dest)
    have move : step s (.move dest old) = some saved := move_ready first.1 first.2
    cases source with
    | none =>
      simp [paths] at apart
      refine ⟨saved,?_,?_,?_⟩
      · simp [actions,run,move]
      · simp [Installed,desired,saved,put,apart]
      · intro p hp
        simp [paths] at hp
        simp [saved,put,hp]
    | some src =>
      simp [paths] at apart
      obtain ⟨⟨dOld,dSrc⟩,oSrc⟩ := apart
      have available : saved dest = .empty := by simp [saved,put,dOld]
      have read : saved src = s src := by simp [saved,put,Ne.symm oSrc,Ne.symm dSrc]
      have present : saved src ≠ .empty := by rw [read]; exact ready.2 _ rfl
      refine ⟨put (put saved src .empty) dest (saved src),?_,?_,?_⟩
      · simp [actions,run,move,move_ready present available]
      · simp [Installed,desired,put,saved,Ne.symm dOld,Ne.symm dSrc,Ne.symm oSrc,oSrc]
      · intro p hp
        simp [paths] at hp
        simp [saved,put,hp]

theorem ready_of_same (r : Replacement) (s t : Store α)
    (same : ∀ k ∈ r.paths, t k = s k) (ok : r.Ready s) : r.Ready t := by
  obtain ⟨dest,backup,source⟩ := r
  cases backup <;> cases source <;> simp [paths,Ready] at * <;> grind

theorem installed_of_same (r : Replacement) (s t u v : Store α)
    (before : ∀ k ∈ r.paths, s k = t k) (after : ∀ k ∈ r.paths, u k = v k)
    (ok : r.Installed t u) : r.Installed s v := by
  obtain ⟨dest,backup,source⟩ := r
  cases backup <;> cases source <;> simp [paths,Installed,desired] at * <;> grind

/-- Before publication every package is staged and every backup name is
    unused. Disjoint slots allow any order and preserve unmentioned paths.
    Directory subtrees are atomic slots here, not simultaneous descendants. -/
theorem batch (jobs : List Replacement) (s : Store α)
    (ready : ∀ r ∈ jobs, r.Ready s) (apart : (jobs.flatMap paths).Nodup) :
    ∃ t, run s (jobs.flatMap actions) = some t ∧
      (∀ r ∈ jobs, r.Installed s t) ∧
      (∀ p ∉ jobs.flatMap paths, t p = s p) := by
  induction jobs generalizing s with
  | nil => exact ⟨s,rfl,by simp,fun _ _ => rfl⟩
  | cons r rest ih =>
    rw [List.flatMap_cons,List.nodup_append] at apart
    obtain ⟨separate,disjoint,cross⟩ := apart
    obtain ⟨u,step,current,outside⟩ := one r s (ready r (by simp)) separate
    have prior : ∀ j ∈ rest, ∀ p ∈ j.paths, u p = s p := by
      intro j hj p hp
      apply outside
      intro h
      exact cross p h p (List.mem_flatMap.mpr ⟨j,hj,hp⟩) rfl
    have pending : ∀ j ∈ rest, j.Ready u := by
      intro j hj
      exact ready_of_same j s u (prior j hj) (ready j (List.mem_cons_of_mem _ hj))
    obtain ⟨v,done,installed,kept⟩ := ih u pending disjoint
    refine ⟨v,?_,?_,?_⟩
    · rw [List.flatMap_cons,Transaction.append,step]
      exact done
    · intro j hj
      rcases List.mem_cons.mp hj with eq | h
      · subst j
        apply installed_of_same r s s u v (fun _ _ => rfl) _ current
        intro p hp
        exact (kept p (fun h => cross p hp p h rfl)).symm
      · exact installed_of_same j s u v v (fun p hp => (prior j h p hp).symm)
          (fun _ _ => rfl) (installed j h)
    · intro p hp
      rw [List.flatMap_cons,List.mem_append,not_or] at hp
      exact (kept p hp.2).trans (outside p hp.1)

theorem batch_reversible (jobs : List Replacement) (s : Store α)
    (ready : ∀ r ∈ jobs, r.Ready s) (apart : (jobs.flatMap paths).Nodup) :
    ∃ t, run s (jobs.flatMap actions) = some t ∧ (∀ r ∈ jobs, r.Installed s t) ∧
      run t (undo (jobs.flatMap actions)) = some s := by
  obtain ⟨t,done,installed,_⟩ := batch jobs s ready apart
  exact ⟨t,done,installed,rollback done⟩

end Vnpm.Install.Transaction.Replacement
