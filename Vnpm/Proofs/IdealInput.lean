import Vnpm.Runtime.Resolve
import Vnpm.Proofs.Ideal

namespace Vnpm.Runtime.IdealInput

open Resolver

theorem transplant_perm (nodes : List Graph.Node) : (transplant nodes).Perm nodes := by
  unfold transplant
  split
  · exact List.mergeSort_perm ..
  · exact .refl _

theorem transplant_order (nodes : List Graph.Node) (synthetic : nodes.any (·.synthesized) = true) :
    let rank := familyRank (slotOrder nodes) (2 * nodes.length + 1)
    (transplant nodes).Pairwise (fun a b => rank a ≤ rank b) := by
  intro rank
  rw [transplant, ite_eq_left synthetic]
  simpa only [decide_eq_true_eq] using List.pairwise_mergeSort
    (le := fun a b => rank a <= rank b)
    (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
    (fun a b => by simp [Nat.le_total]) nodes

theorem transplant_stable (nodes : List Graph.Node) (a b : Graph.Node)
    (earlier : [a, b].Sublist nodes)
    (tie : familyRank (slotOrder nodes) (2 * nodes.length + 1) a =
           familyRank (slotOrder nodes) (2 * nodes.length + 1) b) :
    [a, b].Sublist (transplant nodes) := by
  unfold transplant
  split
  · let rank := familyRank (slotOrder nodes) (2 * nodes.length + 1)
    exact List.pair_sublist_mergeSort (le := fun a b => rank a <= rank b)
      (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
      (fun a b => by simp [Nat.le_total]) (by simp [rank, tie]) earlier
  · exact earlier

theorem inherited_flags_iff (seed : Seed) (s : Settings) (w : Ideal.Work) (values : Graph.Map Graph.Flags) :
    Ideal.initialFlags w (seed.configure s) = some values ↔
      seed.source = .actual ∧ seed.loaded = true ∧ w.changed = false ∧ seed.tree.flags = values := by
  rw [Ideal.initialFlags_iff]
  cases h : seed.source <;> simp [Seed.configure, h]

theorem virtual_iff (o : Options) (change : Requests.Change) (loaded : Bool) :
    source o change loaded = .virtual ↔ considerLock o change = true ∧ loaded = true := by
  unfold source considerLock
  cases o.graph.global <;> cases o.useLock <;> cases change.updateAll <;>
    cases change.update.isEmpty <;> cases loaded <;> simp

theorem update_all_resets (o : Options) (change : Requests.Change) (all : change.updateAll = true) :
    source o change true = .empty ∧ considerLock o change = false := by
  simp [source, considerLock, all]

theorem disabled_present (o : Options) (change : Requests.Change)
    (project : o.graph.global = false) (disabled : o.useLock = false) :
    source o change true = .empty := by
  simp [source, project, disabled]

theorem absent_reuses_actual (o : Options) (change : Requests.Change)
    (project : o.graph.global = false) (partialUpdate : change.updateAll = false) :
    source o change false = .actual := by
  simp [source, project, partialUpdate]

theorem modern_requires_no_inflation (s : Lockfile.State) (version : Int)
    (number : s.originalVersion = some (.num ⟨version, 0⟩)) (modern : version ≥ 2) (recent : s.ancient = false) :
    Inflate.needed s = false := by
  have h : ¬version < 2 := by omega
  simp [Inflate.needed, number, Lockfile.numericVersion, recent, h]

theorem no_fetch {m : Type → Type} [Monad m] (s : Lockfile.State) (t : Graph.Tree)
    (fetch : Candidate.Fetch m) (skip : Inflate.needed s = false) :
    Inflate.run fetch t s = pure {tree := t} := by
  simp [Inflate.run, skip]

theorem local_resolution (n : Graph.Node) (file : n.resolved.startsWith "file:" = true) :
    Inflate.wanted n = n.resolved := by
  have h : n.resolved ≠ "" := by
    intro e
    rw [e] at file
    contradiction
  simp [Inflate.wanted, h, file]

end Vnpm.Runtime.IdealInput

namespace Vnpm.Resolver.Mutation

theorem existing_target (t : Graph.Tree) (loc : String) (dep physical : Graph.Node)
    (link : dep.isLink = true)
    (known : t.node? (Config.Path.relative t.opts.root dep.realpath) = some physical) :
    (clone t loc dep).pkg = physical.pkg := by
  cases h : dep.link <;> simp [Graph.Node.isLink, h] at link
  simp [clone, h, known, Graph.Node.create]

end Vnpm.Resolver.Mutation
