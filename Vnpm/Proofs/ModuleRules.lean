import Vnpm.Resolver.Peers

namespace Vnpm.Resolver.ModuleRules

open Graph

theorem disabled (state : Lockfile.State) (digest : Option String) (n : Node) :
    (plan true state digest).hash = state.npmExtension.bind Json.string? ∧
    action (plan true state digest) n = .keep := by
  simp [plan,action]

theorem changed_iff (state : Lockfile.State) (digest : Option String) :
    (plan false state digest).refresh ↔
      state.loaded ∧ ExtensionRules.sameHash state.npmExtension digest = false := by
  simp [plan]

theorem changed_keeps_digest (state : Lockfile.State) (digest : Option String) :
    (plan false state digest).hash = digest := by
  simp [plan]

theorem protected_node (p : Plan) (n : Node)
    (protectedNode : n.isRoot ∨ n.workspace ∨ n.isTop ∨ n.isLink) :
    action p n = .keep := by
  rcases protectedNode with h|h|h|h <;> simp [action,eligible,h]

theorem refetch_iff (p : Plan) (n : Node) :
    action p n = .refetch ↔ p.refresh ∧ eligible n ∧ n.moduleApplied.isSome := by
  unfold action
  split
  · simp_all
    grind
  · split
    · simp_all
    · split <;> simp_all

theorem probe_iff (p : Plan) (n : Node) :
    action p n = .probe ↔ p.refresh ∧ eligible n ∧ n.moduleApplied.isNone ∧ p.hash.isSome := by
  unfold action
  split
  · simp_all
    grind
  · split
    · rename_i h
      cases h' : n.moduleApplied <;> simp_all
    · split <;> simp_all

theorem removed (p : Plan) (n : Node) (gone : p.hash = none) :
    action p n ≠ .probe := by simp [probe_iff,gone]

theorem unchanged {m : Type → Type} [Monad m] (t : Tree) (p : Plan)
    (same : p.refresh = false) (callback : Callback m) :
    refresh t p callback = pure t := by
  simp [refresh,same]

end Vnpm.Resolver.ModuleRules

namespace Vnpm.Resolver.Candidate

open Graph Package.Extensions

theorem failed_transform (env : Environment) (g : Group) (e : Edge) (q : Request)
    (doc : Json) (failure : Graph.Error) :
    repair env g e q doc (.error failure) = .error failure := by
  rfl

theorem repaired {env : Environment} {g : Group} {e : Edge} {q : Request}
    {doc : Json} {modified : Option Applied} {n : Node}
    (ok : repair env g e q doc (.ok modified) = .ok n) :
    ∃ a, env.extensions.apply ((modified.map (·.pkg)).getD doc) = .ok a ∧
      n.pkg = (fetched g e q (.ok a.pkg)).pkg ∧ n.extensionApplied = a.provenance ∧
      n.moduleApplied = modified.bind (·.provenance) := by
  simp only [repair,bind,Except.bind] at ok
  cases h : env.extensions.apply ((modified.map (·.pkg)).getD doc) with
  | error err => rw [h] at ok; contradiction
  | ok a =>
    rw [h] at ok
    cases ok
    exact ⟨a,rfl,rfl,rfl,rfl⟩

theorem placement_provenance (t : Tree) (target : String) (dep : Node) :
    (Mutation.clone t target dep).extensionApplied = dep.extensionApplied ∧
    (Mutation.clone t target dep).moduleApplied = dep.moduleApplied := by
  simp [Mutation.clone]

end Vnpm.Resolver.Candidate
