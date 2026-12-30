import Vnpm.Graph.RegistryAlias

namespace Vnpm.Graph.RegistryAlias

open Package

def Matches (ctx : Spec.Context) (e : Dependency) (n : Node) : Prop :=
  n.isLink = false → n.workspace = false → n.isRoot = false → n.packageName ≠ "" →
  (n.resolved = "" ∨ n.resolved.startsWith "https://" = true ∨ n.resolved.startsWith "http://" = true) →
  ∀ requested, target? ctx e = some requested → requested = n.packageName

theorem conflict_iff (ctx : Spec.Context) (e : Dependency) (n : Node) :
    conflict? ctx e n = none ↔ Matches ctx e n := by
  cases h : target? ctx e with
  | none => simp [conflict?,Matches,guard,h]
  | some name =>
    simp [conflict?,Matches,guard,h]
    grind

def Consistent (t : Tree) : Prop :=
  ∀ owner ∈ t.all, owner.isRoot = true ∨ owner.workspace = true →
    ∀ e ∈ t.edgesOut owner.location, ∀ n, e.dest.bind t.node? = some n →
      Matches ⟨owner.realpath,t.opts.home⟩ e.toDependency n

theorem consistent_iff (t : Tree) :
    conflicts t = [] ↔ Consistent t := by
  simp only [conflicts,List.flatMap_eq_nil_iff,Consistent]
  refine forall_congr' fun owner => forall_congr' fun _ => ?_
  split
  · rename_i h
    rw [List.filterMap_eq_nil_iff]
    simp only [Bool.or_eq_true] at h
    simp only [h, true_implies]
    refine forall_congr' fun e => forall_congr' fun _ => ?_
    unfold atEdge
    simp only [Option.bind_eq_bind, Option.bind_eq_none_iff, conflict_iff]
  · rename_i h
    simp only [Bool.or_eq_true] at h
    simp [h]

theorem peer (ctx : Spec.Context) (e : Dependency) (isPeer : e.kind.isPeer = true) :
    target? ctx e = none := by
  simp [target?,guard,isPeer]

theorem alias (ctx : Spec.Context) (e : Dependency) (req target : Spec.Request) (k : Spec.Constraint)
    (ordinary : e.kind.isPeer = false) (external : e.kind ≠ .workspace)
    (spec : Spec.resolve ctx e.name e.spec = .ok ⟨req,.alias target k⟩) :
    target? ctx e = target.name := by
  simp [target?,guard,ordinary,external,spec, Except.toOption, Spec.Result.registryTarget?]

theorem check_iff (opts : Options) (src : Node) (d : Dependency) (n : Node) (v : Validation)
    (active : opts.repairRegistrySlots = true)
    (project : src.isRoot = true ∨ src.workspace = true) :
    (check opts src d n v).valid = true ↔
      v.valid = true ∧ Matches ⟨src.realpath,opts.home⟩ d n := by
  have owner : (src.isRoot || src.workspace) = true := by simpa only [Bool.or_eq_true] using project
  rw [← conflict_iff]
  cases h : conflict? ⟨src.realpath,opts.home⟩ d n <;> simp [check,active,owner,h]

theorem peer_unchanged (opts : Options) (src : Node) (d : Dependency) (n : Node) (v : Validation)
    (isPeer : d.kind.isPeer = true) : check opts src d n v = v := by
  simp [check,conflict?,peer _ d isPeer]

theorem binding_matches (idx : Index) (src n : Node) (d : Dependency) (loc : String)
    (active : idx.opts.repairRegistrySlots = true)
    (project : src.isRoot = true ∨ src.workspace = true)
    (hit : idx.resolve src d = some (loc,n))
    (ok : (idx.bind src d).problem = none) :
    Matches ⟨src.realpath,idx.opts.home⟩ d n := by
  simp only [Index.bind, Index.bindWith,hit,Dependency.problem] at ok
  apply Classical.byContradiction
  intro mismatch
  have bad (v : Validation) : (check idx.opts src d n v).valid = false := by
    cases h : (check idx.opts src d n v).valid with
    | false => rfl
    | true => exact False.elim (mismatch ((check_iff _ _ _ _ _ active project).mp h).2)
  simp only [bad,Bool.false_eq_true,↓reduceIte] at ok
  split at ok <;> contradiction

theorem keep_consistent (t : Tree) (locked : Bool) (single : t.opts.workspaces = [])
    (consistent : Consistent t) : reconsider t locked = .ok t := by
  simp [reconsider,single,(consistent_iff t).mpr consistent]
  rfl

end Vnpm.Graph.RegistryAlias
