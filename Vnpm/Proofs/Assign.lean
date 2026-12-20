import Vnpm.Install.Assign
import Vnpm.Proofs.Replacement

namespace Vnpm.Install.Materialize

open Graph Transaction

theorem assignment (t : Task) (staged : Option String) (job : Pending)
    (ok : t.assign staged = .ok job) :
    job.dest = t.location ∧ job.source = staged ∧
    t.edit.desired?.isSome = staged.isSome ∧
    (∀ n, t.edit.desired? = some n → n.location = t.location) := by
  cases h : t.edit.desired? <;> cases staged <;>
    simp [Task.assign,h] at ok ⊢
  · subst job; exact ⟨rfl,rfl⟩
  split at ok <;> simp_all
  subst job; exact ⟨rfl,rfl⟩

/-- With all packages staged at disjoint ready slots, the executed list
    achieves the requested edit for every assigned task. A replacement
    installs the very item that was staged, including an opaque subtree. -/
theorem targets (jobs : List Replacement) (s : Store α)
    (ready : ∀ r ∈ jobs, r.Ready s) (apart : (jobs.flatMap Replacement.paths).Nodup) :
    ∃ u, run s (jobs.flatMap Replacement.actions) = some u ∧
      (∀ p ∉ jobs.flatMap Replacement.paths, u p = s p) ∧
      ∀ (t : Task) (staged : Option String) (job : Pending) (backup : Option String),
        t.assign staged = .ok job → job.reserve backup ∈ jobs →
          (t.edit.desired? = none → u t.location = .empty) ∧
          (∀ n, t.edit.desired? = some n → ∃ src, staged = some src ∧
            u n.location = s src ∧ u n.location ≠ .empty ∧ u src = .empty) := by
  obtain ⟨u,done,all,rest⟩ := Replacement.batch jobs s ready apart
  refine ⟨u,done,rest,?_⟩
  intro t staged job backup ok member
  obtain ⟨dest,source,kind,path⟩ := assignment t staged job ok
  obtain ⟨value,_,cleared⟩ := all _ member
  have live := (ready _ member).2
  simp only [Pending.reserve,Replacement.desired,dest,source] at value cleared live
  constructor
  · intro deleted
    rw [deleted] at kind
    cases staged <;> simp_all
  · intro n wanted
    rw [wanted] at kind
    cases staged with
    | none => simp at kind
    | some src =>
      rw [path n wanted]
      simp at value
      exact ⟨src,rfl,value,by rw [value]; exact live src rfl,cleared src rfl⟩

end Vnpm.Install.Materialize
