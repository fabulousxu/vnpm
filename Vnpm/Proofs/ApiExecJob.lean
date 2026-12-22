import Vnpm.Api.ExecJob
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.ExecJob

theorem approval_iff (v : Json) : approved v = true ↔ v = .bool true := by
  cases v <;> simp [approved]
  rename_i b
  cases b <;> rfl

theorem validated {key dir cache xs fields j}
    (ok : read (.arr [key,.str dir,.str cache,.arr xs,.obj fields]) = .ok j) :
    (ExecCache.key key).isOk ∧ valid j ∧ j.input.get "audit" ≠ .bool true ∧
      j.dir = dir ∧ j.cache = cache ∧ xs.mapM Json.string? = some j.add := by
  unfold read at ok
  obtain ⟨k,h,ok⟩ := (bound_success ..).mp ok
  split at ok
  · rename_i add mapped
    dsimp only at ok
    split at ok
    · contradiction
    · rename_i v
      split at ok
      · contradiction
      · rename_i a
        cases ok
        simp only [approval_iff] at a
        simp at v
        exact ⟨by rw [h]; rfl,v,a,rfl,rfl,mapped⟩
  · contradiction

theorem cache_roots {j : Job} (ok : valid j) :
    Pack.absolute j.dir ∧ j.dir ≠ "/" ∧ Pack.absolute j.cache ∧ j.cache ≠ "/" ∧ j.add ≠ [] := by
  simp [valid,usable] at ok
  grind

theorem local_only (j : Job) :
    (options j).arb.text "path" = j.dir ∧ (options j).arb.text "cache" = j.cache ∧
      (options j).flag "global" = false ∧ (options j).flag "audit" = false ∧
      (options j).flag "ignoreExtension" = true :=
  ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem persist (j : Job) :
    (options j).flag "save" = true ∧ (options j).flag "dryRun" = false ∧
    (options j).flag "packageLockOnly" = false ∧
    (options j).arb.get "add" = .arr (j.add.map Json.str) := ⟨rfl,rfl,rfl,rfl⟩

theorem explicit_grant (j : Job) :
    (options j).arb.get "dangerouslyAllowAllScripts" = .bool true ↔
      j.input.get "dangerouslyAllowAllScripts" = .bool true := by
  change Json.bool (approved _) = .bool true ↔ _
  simp only [Json.bool.injEq,approval_iff]

theorem real_grant {j : Job} {k : String} (has : (k,.bool true) ∈ (access j).grants.entries) :
    (k,.bool true) ∈ (j.input.get "allowScripts").fields :=
  (List.mem_filter.mp (show (k,Json.bool true) ∈ entries j from has)).1

theorem veto {j : Job} {k : String} (has : (k,.bool false) ∈ (j.input.get "allowScripts").fields) :
    (k,.bool false) ∈ (access j).grants.entries := by
  change (k,Json.bool false) ∈ entries j
  exact List.mem_filter.mpr ⟨has,rfl⟩

theorem preflight (j : Job) :
    (access j).preflight = true ∧ (access j).oneOff = true ∧ (access j).review = none :=
  ⟨rfl,rfl,rfl⟩

theorem link_only {a b : Graph.Node} (swap : linkPair a b) :
    a.isRoot = false ∧ a.isTop = true ∧ b.link = some a.location := by
  simp [linkPair] at swap
  exact ⟨swap.1.1,swap.1.2,swap.2⟩

theorem preserved (xs : List Graph.Node) : (inventory xs).Perm xs := by
  induction xs using inventory.induct with
  | case1 => exact .nil
  | case2 n => exact .refl _
  | case3 a b rest h ih =>
    rw [inventory, ite_eq_left h]
    exact (List.Perm.cons b (.cons a ih)).trans (.swap a b rest)
  | case4 a b rest h ih =>
    rw [inventory, ite_eq_right h]
    exact .cons a ih

theorem physical_paths (root : String) (n : Graph.Node) :
    (node root n).path = n.path ∧ (node root n).realpath = n.realpath ∧
    (node root n).location = n.location ∧ (node root n).resolved = n.resolved := by
  unfold node
  split <;> simp <;> split <;> simp

theorem write_iff (name : String) : operation name = some .reify ↔ name = "exec.reify" := by
  unfold operation
  split <;> simp_all

theorem ideal_iff (name : String) : operation name = some .ideal ↔ name = "exec.ideal" := by
  unfold operation
  split <;> simp_all

theorem solver_failure (c : Causes) (e fallback : Error) :
    ({c with solver := some e} : Causes).choose fallback = e := by
  rfl

theorem strict_failure (child download : Option Error) (e fallback : Error) :
    ({strict := some e,child,download} : Causes).choose fallback = e := by
  rfl

theorem child_failure (download : Option Error) (e fallback : Error) :
    ({child := some e,download} : Causes).choose fallback = e := by
  rfl

theorem download_failure (e fallback : Error) :
    ({download := some e} : Causes).choose fallback = e := by
  rfl

theorem other_failure (e : Error) : ({} : Causes).choose e = e := by
  rfl

end Vnpm.Api.ExecJob
