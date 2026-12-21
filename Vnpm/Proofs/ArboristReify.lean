import Vnpm.Runtime.TreeReify
import Vnpm.Proofs.ArboristSwitches

namespace Vnpm.Arborist.Preview

open Install.Diff

theorem preview_iff (dry only save linked : Bool) (target : Option Save.Target) :
    action dry only save linked = .print target ↔
      dry = true ∧ only = false ∧ target = (if save then some (if linked then .project else .hidden) else none) := by
  cases dry <;> cases only <;> simp [action, eq_comm]

theorem lock_only_iff (o : Options) :
    decide o = .missingDiff ↔ o.flag "dryRun" = true ∧ o.flag "packageLockOnly" = true := by
  unfold decide
  cases o.flag "dryRun" <;> cases o.flag "packageLockOnly" <;> simp [action]

theorem execution (ctx : Config.Context) (o : Options) :
    decide o = .finish ↔ Install.Command.dry (Plan.loaded ctx o).config "install" = false := by
  rw [Install.Command.dry, Plan.dry]
  unfold decide
  cases o.flag "dryRun" <;> cases o.flag "packageLockOnly" <;> simp [action]

theorem explicit (o : Options) (t : Save.Target) (writes : decide o = .print (some t)) :
    o.flag "dryRun" = true ∧ o.flag "packageLockOnly" = false ∧ o.flag "save" = true ∧
    t.file = if !o.flag "global" && o.arb.text "installStrategy" == "linked"
      then "package-lock.json" else "node_modules/.package-lock.json" := by
  obtain ⟨dry,only,target⟩ := (preview_iff ..).mp writes
  refine ⟨dry,only,?_⟩
  split at target
  · next save =>
    refine ⟨save,?_⟩
    rw [Option.some.inj target]
    split <;> rfl
  · contradiction

theorem visible_edits (p : Install.Diff.Plan) (e : Edit) :
    e ∈ visible p ↔ (∃ change ∈ p.visits, change.edit = e) ∧ e.node.location ≠ "" := by
  simp [visible]

theorem preserves_operation (tree : Graph.Tree) (edit : Edit) :
    (forDisplay tree edit).action = edit.action := by
  cases edit with
  | add n =>
    simp only [forDisplay]
    split <;> rfl
  | _ => rfl

theorem installed (tree : Graph.Tree) (n : Graph.Node)
    (kept : tree.nodes.contains n.location = true) :
    forDisplay tree (.add n) = .add n := by
  simp [forDisplay, kept]

end Vnpm.Arborist.Preview

namespace Vnpm.Resolver

theorem Ideal.prune_requested (s : Settings) (w : Ideal.Work) (explicit : s.pruneAll = true) :
    Ideal.needsPrune w s = true := by
  simp [Ideal.needsPrune, explicit]

theorem Ideal.normal_prune (s : Settings) (w : Ideal.Work) (ordinary : s.pruneAll = false) :
    Ideal.needsPrune w s = true ↔
      s.prune = true ∧ s.loaded = true ∧ (w.changed = true ∨ s.suspect = true) := by
  simp [Ideal.needsPrune, ordinary, and_assoc]

theorem Requests.workspace_spec (opts : Graph.Options) (target : Graph.Node)
    (own shared : List (String × String)) (path : ∃ p ∈ own, memberPath opts target p.2 = true) :
    groupSpecs true opts target own shared = own := by
  simp [groupSpecs, List.any_eq_true, path]

theorem Requests.external_group (scan : Bool) (opts : Graph.Options) (target : Graph.Node)
    (own shared : List (String × String)) (out : ∃ p ∈ own, external opts.root target p.2 = true) :
    groupSpecs scan opts target own shared = own := by
  simp [groupSpecs, additionsFor, List.any_eq_true, out]

end Vnpm.Resolver

namespace Vnpm.Runtime.Reify

theorem orphan_iff (tree : Graph.Tree) (n : Graph.Node) :
    n ∈ orphanTops tree ↔ n ∈ tree.all ∧ n.location ≠ "" ∧ n.parent = none ∧
      ¬∃ link ∈ tree.all, link.link = some n.location := by
  simp [orphanTops, Graph.Node.isRoot, List.mem_filterMap, and_assoc]

theorem keep_target (t : Graph.Tree) (link n : Graph.Node) (present : link ∈ t.all)
    (incoming : link.link = some n.location) : n ∉ orphanTops t := by
  intro removed
  exact ((orphan_iff t n).mp removed).2.2.2 ⟨link,present,incoming⟩

end Vnpm.Runtime.Reify
