import Vnpm.Proofs.InvocationEnv
import Vnpm.Proofs.ProductionEnv
import Vnpm.Lifecycle.Build
import Vnpm.Lifecycle.Version

namespace Vnpm.Lifecycle

open Config

/-- A single path to a scalar in a package field. Object members may
    collide after joining with underscores, so this is a relation. -/
inductive PackageLeaf : String → Json → String → String → Prop where
  | null (p) : PackageLeaf p .null p ""
  | no (p) : PackageLeaf p (.bool false) p ""
  | yes (p) : PackageLeaf p (.bool true) p "true"
  | text (p s) : PackageLeaf p (.str s) p s
  | number (p n) : PackageLeaf p (.num n) p (toString n)
  | field {p fields k v out val} (atField : (k,v) ∈ fields)
      (child : PackageLeaf (p ++ "_" ++ k) v out val) :
      PackageLeaf p (.obj fields) out val
  | index {p xs} {i : Nat} {v out val} (atIndex : xs[i]? = some v)
      (child : PackageLeaf (p ++ "_" ++ toString i) v out val) :
      PackageLeaf p (.arr xs) out val

theorem PackageLeaf.emitted {p k s : String} {v : Json} (h : PackageLeaf p v k s) :
    (k,s) ∈ flatten p v := by
  induction h with
  | null | no | yes | number | text =>
    simp [flatten, Inspect.asString, Json.render] <;> rfl
  | field mem _ ih =>
    rw [flatten]
    exact List.mem_flatMap.mpr ⟨_,mem,ih⟩
  | @index p xs i v out val atIndex child ih =>
    rw [flatten]
    obtain ⟨lt,rfl⟩ := List.getElem?_eq_some_iff.mp atIndex
    refine List.mem_flatMap.mpr ⟨(xs.attach[i]'(by simpa),i),?_,?_⟩
    · exact List.mem_zipIdx_iff_getElem?.mpr (List.getElem?_eq_getElem _)
    · simpa only [List.getElem_attach] using ih

theorem flatten_leaf {p k s : String} {v : Json} (h : (k,s) ∈ flatten p v) :
    PackageLeaf p v k s := by
  induction p, v using flatten.induct with
  | case1 p =>
    rw [flatten, List.mem_singleton, Prod.mk.injEq] at h
    obtain ⟨rfl,rfl⟩ := h
    exact .null _
  | case2 p =>
    rw [flatten, List.mem_singleton, Prod.mk.injEq] at h
    obtain ⟨rfl,rfl⟩ := h
    exact .no _
  | case3 p pairs ih =>
    rw [flatten] at h
    obtain ⟨⟨name,value⟩,mem,row⟩ := List.mem_flatMap.mp h
    exact .field mem (ih _ mem row)
  | case4 p xs ih =>
    rw [flatten] at h
    obtain ⟨⟨entry,i⟩,mem,row⟩ := List.mem_flatMap.mp h
    have atIndex := congrArg (Option.map Subtype.val) (List.mem_zipIdx_iff_getElem?.mp mem)
    simp only [← List.getElem?_map, List.attach_map_subtype_val, Option.map_some] at atIndex
    exact .index atIndex (ih entry i row)
  | case5 p v noNull noFalse noObj noArr =>
    cases v with
    | null => contradiction
    | obj _ => exact (noObj _ rfl).elim
    | arr _ => exact (noArr _ rfl).elim
    | bool b =>
      cases b
      · contradiction
      rw [flatten, List.mem_singleton, Prod.mk.injEq] at h <;> try assumption
      obtain ⟨rfl,rfl⟩ := h
      simp only [Inspect.asString, Json.render, show toString true = "true" by rfl]
      exact .yes _
    | str text =>
      rw [flatten, List.mem_singleton, Prod.mk.injEq] at h <;> try assumption
      obtain ⟨rfl,rfl⟩ := h
      simp only [Inspect.asString]
      exact .text _ _
    | num n =>
      rw [flatten, List.mem_singleton, Prod.mk.injEq] at h <;> try assumption
      obtain ⟨rfl,rfl⟩ := h
      simp only [Inspect.asString, Json.render]
      exact .number _ _

theorem PackageLeaf.prefix {p k s : String} {v : Json} (leaf : PackageLeaf p v k s) :
    ∃ suffix, k = p ++ suffix := by
  induction leaf with
  | null | no | yes | text | number => exact ⟨"",by simp⟩
  | field h _ ih | index h _ ih =>
    obtain ⟨suffix,rfl⟩ := ih
    simp only [String.append_assoc]
    exact ⟨_, rfl⟩

theorem package_member (pkg : Json) (k s : String) :
    (k,s) ∈ packageEnv pkg ↔
      ∃ key ∈ packageKeys, ∃ v, pkg.get? key = some v ∧
        PackageLeaf ("npm_package_" ++ key) v k s := by
  simp only [packageEnv, List.mem_flatMap]
  constructor
  · rintro ⟨key,mem,h⟩
    refine ⟨key,mem,?_⟩
    split at h
    · next v found => exact ⟨v,found,flatten_leaf h⟩
    · contradiction
  · rintro ⟨key,mem,v,found,h⟩
    refine ⟨key,mem,?_⟩
    rw [found]
    exact h.emitted

theorem package_namespace {pkg : Json} {k s : String} (entry : (k,s) ∈ packageEnv pkg) :
    ∃ key ∈ packageKeys, ∃ suffix, k = "npm_package_" ++ key ++ suffix := by
  obtain ⟨key,selected,_,_,leaf⟩ := (package_member pkg _ _).mp entry
  exact ⟨key, selected, leaf.prefix⟩

def fixedNames := ["npm_package_json","npm_lifecycle_event","npm_lifecycle_script",
  "npm_config_node_gyp","NODE_ENV"]

theorem package_separate {pkg : Json} {k s : String} (entry : (k,s) ∈ packageEnv pkg) :
    k ∉ fixedNames ∧ k.toLower ≠ "path" := by
  obtain ⟨name,selected,suffix,rfl⟩ := package_namespace entry
  constructor
  · intro mem
    have disjoint : ∀ key ∈ packageKeys, ∀ fixed ∈ fixedNames,
        ¬ List.IsPrefix ("npm_package_" ++ key).toList fixed.toList := by decide
    apply disjoint name selected _ mem
    exact ⟨suffix.toList,String.toList_append.symm⟩
  · apply Runtime.TreeScripts.not_path
    simp only [String.toList_append, List.length_append]
    have length : "npm_package_".toList.length = 12 := by decide
    omega

theorem package_no_node_env (pkg : Json) :
    (packageEnv pkg).reverse.lookup "NODE_ENV" = none := by
  apply List.lookup_eq_none_iff.mpr
  rintro ⟨k,v⟩ member
  have safe := (package_separate (List.mem_reverse.mp member)).1
  simp only [bne_iff_ne]
  rintro rfl
  exact safe (by decide)

theorem last_package {pkg : Json} {k s : String} :
    (packageEnv pkg).reverse.lookup k = some s ↔
      ∃ earlier later, packageEnv pkg = earlier ++ (k,s) :: later ∧
        ∀ p ∈ later, k ≠ p.1 := by
  rw [List.lookup_eq_some_iff]
  constructor
  · rintro ⟨a,b,eq,no⟩
    refine ⟨b.reverse,a.reverse,?_,fun p hp => bne_iff_ne.mp (no p (List.mem_reverse.mp hp))⟩
    simpa [List.reverse_append] using congrArg List.reverse eq
  · rintro ⟨a,b,eq,no⟩
    refine ⟨b.reverse,a.reverse,?_,fun p hp => bne_iff_ne.mpr (no p (List.mem_reverse.mp hp))⟩
    simp [eq]

theorem Invocation.node_env (inv : Invocation) (root : String) (base : Environment) :
    (inv.env root base).lookup "NODE_ENV" =
      (inv.extra.reverse.lookup "NODE_ENV").or (base.lookup "NODE_ENV") := by
  rw [env,value _ _ _ _ _ (Runtime.TreeScripts.not_path _ (by decide))]
  simp [assignments, List.lookup_append, package_no_node_env, List.lookup]

theorem Build.no_node_env (item : Build.Item) (path : String) (isolated : Bool) :
    (Build.env item path isolated).reverse.lookup "NODE_ENV" = none := by
  cases h : item.target.inStore <;> simp [Build.env, Build.scriptFlags, h, Id.run, pure]

theorem version_no_node_env (change : Package.Bump.Change) :
    (versionEnv change).reverse.lookup "NODE_ENV" = none := by
  simp [versionEnv, List.lookup]

end Vnpm.Lifecycle

namespace Vnpm.Runtime.Script

open Lifecycle Config Config.Dependencies

/-- Skipping a repeated assignment of the default gyp path preserves
    the entire ordered environment, even with arbitrary inherited keys. -/
theorem process_spec (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String) :
    processEnv inv root base nodeGyp =
      if nodeGyp.isEmpty then inv.env root base else
        Environment.ordered (inv.env root base) [("npm_config_node_gyp",nodeGyp)] := by
  by_cases empty : nodeGyp.isEmpty
  · simp [processEnv,empty]
  by_cases same : nodeGyp = Path.absolute root "node_modules/node-gyp/bin/node-gyp.js"
  · subst nodeGyp
    have unique := inv.unique root base (binDirectories inv.dir)
    have found := (inv.fixed root base (binDirectories inv.dir)).2.2.2
    simp [processEnv,empty, Invocation.env,Environment.ordered_existing _ _ _ unique found]
  · simp [processEnv,empty,same]

theorem process_lookup (inv : Invocation) (root : String) (base : Environment)
    (nodeGyp key : String) (other : key ≠ "npm_config_node_gyp") :
    (processEnv inv root base nodeGyp).lookup key = (inv.env root base).lookup key := by
  rw [process_spec]
  split
  · rfl
  rw [Environment.ordered_lookup]
  simp only [List.reverse_singleton, List.lookup_cons, beq_eq_false_iff_ne.mpr other,
    List.lookup_nil, Option.none_or]

theorem process_gyp (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String) :
    (processEnv inv root base nodeGyp).lookup "npm_config_node_gyp" =
      some (if nodeGyp.isEmpty then Path.absolute root "node_modules/node-gyp/bin/node-gyp.js"
        else nodeGyp) := by
  rw [process_spec]
  split
  · exact (inv.fixed root base (binDirectories inv.dir)).2.2.2
  simp [Environment.ordered_lookup]

theorem process_node_env (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String) :
    (processEnv inv root base nodeGyp).lookup "NODE_ENV" =
      (inv.extra.reverse.lookup "NODE_ENV").or (base.lookup "NODE_ENV") := by
  rw [process_lookup _ _ _ _ _ (by decide), Invocation.node_env]

theorem script_production (loaded : Loaded) (raw : Layers) (bin cmd : String)
    (platform : Platform) (processed : loaded.config = Config.Dependencies.flatten raw)
    (inv : Invocation) (nodeGyp : String) :
    (processEnv inv loaded.ctx.appRoot (Caller.npm.environment loaded bin cmd platform)
      nodeGyp).lookup "NODE_ENV" = some "production" ↔
    inv.extra.reverse.lookup "NODE_ENV" = some "production" ∨
      (inv.extra.reverse.lookup "NODE_ENV" = none ∧
        (hasProduction raw {} priority.reverse ∨
         .text "dev" ∈ (Config.Dependencies.flatten raw).values "omit" ∨
         loaded.ctx.env.lookup "NODE_ENV" = some "production")) := by
  rw [process_node_env, ← production_origin loaded raw bin cmd platform processed]
  cases inv.extra.reverse.lookup "NODE_ENV" <;> simp

theorem process_package (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String)
    {k s : String} (last : (packageEnv inv.pkg).reverse.lookup k = some s) :
    (processEnv inv root base nodeGyp).lookup k = some s := by
  obtain ⟨before,after,eq,_⟩ := last_package.mp last
  have member : (k,s) ∈ packageEnv inv.pkg := by simp [eq]
  obtain ⟨fixed,path⟩ := package_separate member
  simp [fixedNames] at fixed
  obtain ⟨json,event,script,gyp,_⟩ := fixed
  rw [process_lookup _ _ _ _ _ gyp, Invocation.env, Invocation.value _ _ _ _ _ path]
  simp only [Invocation.assignments, List.reverse_append, List.reverse_cons, List.reverse_nil,
    List.lookup_append, List.lookup_cons, beq_eq_false_iff_ne.mpr json, beq_eq_false_iff_ne.mpr event,
    beq_eq_false_iff_ne.mpr script, beq_eq_false_iff_ne.mpr gyp, List.lookup_nil, Option.none_or,
    last, Option.some_or]

theorem process_has_leaf (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String)
    {k s : String} (input : (k,s) ∈ packageEnv inv.pkg) :
    ∃ result, (processEnv inv root base nodeGyp).lookup k = some result ∧
      ∃ key ∈ packageKeys, ∃ v, inv.pkg.get? key = some v ∧
        PackageLeaf ("npm_package_" ++ key) v k result := by
  cases h : (packageEnv inv.pkg).reverse.lookup k with
  | none =>
    have ne := List.lookup_eq_none_iff.mp h (k,s) (List.mem_reverse.mpr input)
    simp at ne
  | some value =>
    obtain ⟨before,after,eq,_⟩ := last_package.mp h
    exact ⟨value, process_package inv root base nodeGyp h,
      (package_member _ _ _).mp (by simp [eq])⟩

end Vnpm.Runtime.Script
