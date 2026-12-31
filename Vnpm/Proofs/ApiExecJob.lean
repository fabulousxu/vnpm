import Vnpm.Api.ExecJob
import Vnpm.Proofs.ExecGit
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

namespace Git

open Package

theorem requested_iff (op packages add raw origin) :
    requested op packages add raw origin = true ↔
      op = .reify ∧ raw ∈ packages ∧ origin ∈ add := by
  simp [requested, and_assoc]

theorem checked_address (g : Spec.Git) (sha : GitSource.Id) (address : String)
    (ok : confirmed g sha address) :
    GitSource.scopedAddress g sha (GitSource.rawFolder g.attrs) = address ∧
      (GitSource.validId (g.attrs.commit.getD "") → g.attrs.commit.getD "" = sha.text) := by
  simp [confirmed, GitSource.verify] at ok
  exact ⟨ok.2,fun h => ok.1.resolve_left (by simp [h])⟩

theorem looked_up (entries : List Grant) (g : Spec.Git) (checked : GitRemote.Inspection)
    (found : lookup entries g = some checked) :
    ∃ a ∈ entries, (g = a.source ∨ g = a.pinned) ∧ a.inspection = checked := by
  obtain ⟨a,ha,eq⟩ := Option.map_eq_some_iff.mp found
  exact ⟨a,List.mem_of_find?_eq_some ha,by simpa [accepts] using List.find?_some ha,eq⟩

theorem inspected_commit (j g sha mode params checked)
    (ok : inspection? j g sha mode params = some checked) : checked.commit = sha := by
  unfold inspection? at ok
  split at ok <;> try contradiction
  split at ok
  · split at ok <;> try contradiction
    split at ok <;> try contradiction
    simp [Option.bind_eq_some_iff,guard] at ok
    obtain ⟨_,rfl⟩ := ok
    rfl
  · split at ok <;> try contradiction
    simp [Option.bind_eq_some_iff,guard, -Bool.exists_bool] at ok
    obtain ⟨_,_,_,_,_,_,_,_,_,rfl⟩ := ok
    rfl

theorem local_inspection (j g sha mode params checked dir)
    (store : GitRemote.repositoryRoute false g = .ok (.localStore dir))
    (ok : inspection? j g sha mode params = some checked) :
    usable dir ∧ mode = .null ∧ params = .null ∧
      checked = ⟨sha,.mirror,.mirror,false,[],none,none,none⟩ := by
  simp [inspection?,store] at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  simp [guard,Option.bind_eq_some_iff] at ok
  exact ⟨ok.1,rfl,rfl,ok.2.symm⟩

theorem selected (op packages j item a)
    (ok : grant? op packages j item = some a) :
    op = .reify ∧ (∃ raw ∈ packages, ∃ s git address mode params,
      item = .arr [.str raw,.str address,mode,params] ∧ Spec.parse ⟨j.dir,"/"⟩ raw = .ok s ∧
      Pack.origin s ∈ j.add ∧ s.source = .git git ∧ a.source = GitHosted.transport git ∧
      confirmed a.source a.inspection.commit address) ∧
    a.pinned.fetch = a.source.fetch ∧
    a.pinned.attrs.commit = some a.inspection.commit.text ∧
    GitSource.rawFolder a.pinned.attrs = GitSource.installFolder a.source.attrs := by
  unfold grant? at ok
  split at ok
  · simp [Option.bind_eq_some_iff,guard,requested_iff] at ok
    rename_i raw address mode params
    obtain ⟨s,hs,⟨write,key,add⟩,rest⟩ := ok
    have parsed : Spec.parse ⟨j.dir,"/"⟩ raw = .ok s := by
      cases h : Spec.parse ⟨j.dir,"/"⟩ raw <;> simp [h,Except.toOption] at hs ⊢
      assumption
    split at rest <;> try contradiction
    rename_i git source
    simp [Option.bind_eq_some_iff, -Bool.exists_bool] at rest
    obtain ⟨_,_,sha,_,ok,_,bound,checked,chosen,rfl⟩ := rest
    have same := inspected_commit _ _ _ _ _ _ chosen
    subst sha
    exact ⟨write,⟨raw,key,s,git,address,mode,params,rfl,parsed,add,source,rfl,ok⟩,
      Vnpm.Exec.Git.pin_identity _ _ _ _ bound⟩
  · contradiction

theorem authorized (op : Operation) (j : Job) (g : Spec.Git) (checked : GitRemote.Inspection)
    (found : lookup (grants op j) g = some checked) :
    op = .reify ∧ ∃ k, ExecCache.key j.key = .ok k ∧
      ∃ item ∈ (j.input.get "gitManifests").items, ∃ a,
        grant? op k.packages j item = some a ∧ (g = a.source ∨ g = a.pinned) ∧
        g.fetch = a.source.fetch ∧ checked = a.inspection := by
  obtain ⟨a,member,same,rfl⟩ := looked_up _ _ _ found
  unfold grants at member
  split at member
  · contradiction
  rename_i k parsed
  obtain ⟨item,mem,ok⟩ := List.mem_filterMap.mp member
  obtain ⟨write,_,origin,_⟩ := selected _ _ _ _ _ ok
  refine ⟨write,k,parsed,item,mem,a,ok,same,?_,rfl⟩
  rcases same with rfl | rfl
  · rfl
  · exact origin

theorem ideal_closed (j : Job) (g : Spec.Git) : lookup (grants .ideal j) g = none := by
  cases h : lookup (grants .ideal j) g with
  | none => rfl
  | some checked => cases (authorized _ _ _ _ h).1

end Git

end Vnpm.Api.ExecJob
