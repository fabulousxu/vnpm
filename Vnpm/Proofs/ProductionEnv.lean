import Vnpm.Proofs.DependencyLayers
import Vnpm.Proofs.Export
import Vnpm.Runtime.Script

namespace Vnpm.Config.Dependencies

open DependencyRules

/-- A source can enable production only after its setup completes.
    The predicate refers to declarations and rule actions before the
    parent's lists are mutated and the child's lists are installed. -/
def enables (prev : Layers) (src : Source) (layer : Layer) : Prop :=
  let cur := prev.set src layer
  let steps := actions cur
  prev.flattenFailure = none ∧ src ≠ .defaults ∧
    (∃ key ∈ layer.keys, key ∈ "omit" :: triggers) ∧
    sourceFailure cur steps layer.keys = none ∧
    (.text "dev" ∈ inputs cur "omit" ∨ .push .omitType (.text "dev") ∈ steps) ∧
    .text "dev" ∉ inputs cur "include" ∧ .push .includeType (.text "dev") ∉ steps

theorem dependency_key (keys : List String) :
    keys.any (("omit" :: triggers).contains ·) = true ↔
      ∃ key ∈ keys, key ∈ "omit" :: triggers := by
  rw [List.any_eq_true]
  simp only [List.contains_iff_mem]

theorem defaults_iff (src : Source) : (src == .defaults) = true ↔ src = .defaults := by
  cases src <;> decide

theorem enables_iff (prev : Layers) (src : Source) (layer : Layer) :
    (applySource prev src layer).productionEnv = true ↔ prev.productionEnv ∨ enables prev src layer := by
  simp only [applySource,Id.run,enables,← dependency_key]
  split
  · rename_i skip
    simp only [Bool.or_eq_true,Option.isSome_iff_ne_none,defaults_iff] at skip
    change prev.productionEnv = true ↔ _
    rcases skip with prevBad|rfl <;> simp_all
  · rename_i run
    simp only [Bool.or_eq_true,Option.isSome_iff_ne_none,defaults_iff,not_or] at run
    have ready : prev.flattenFailure = none := Classical.byContradiction run.1
    by_cases trigger : layer.keys.any (("omit" :: triggers).contains ·) = true
    · simp only [trigger,↓reduceIte]
      cases h : sourceFailure (prev.set src layer) (actions (prev.set src layer)) layer.keys with
      | some why => simp [Layers.set]; rfl
      | none =>
        simp only [ready,ne_eq,run.2,not_false_eq_true,true_and]
        exact install_production (prev.set src layer) src layer (actions (prev.set src layer))
    · simp only [trigger,Bool.false_eq_true,↓reduceIte,false_and,and_false,or_false]
      split <;> rfl

def processSources (raw : Layers) (init : Layers) (sources : List Source) : Layers :=
  sources.foldl (fun cur src => applySource cur src (raw.atSource src)) init

/-- Identify the source and its exact incoming configuration. Earlier
    sources can have assigned inherited lists or reported a setup error. -/
def hasProduction (raw : Layers) (init : Layers) (sources : List Source) : Prop :=
  ∃ prefixSources src tail, sources = prefixSources ++ src :: tail ∧
    enables (processSources raw init prefixSources) src (raw.atSource src)

theorem has_cons (raw init : Layers) (s : Source) (ss : List Source) :
    hasProduction raw init (s :: ss) ↔
    enables init s (raw.atSource s) ∨
      hasProduction raw (applySource init s (raw.atSource s)) ss := by
  constructor
  · rintro ⟨pre,src,tail,eq,on⟩
    cases pre with
    | nil =>
      cases eq
      exact .inl on
    | cons a rest =>
      simp only [List.cons_append,List.cons.injEq] at eq
      obtain ⟨rfl,rfl⟩ := eq
      exact .inr ⟨rest,src,tail,rfl,on⟩
  · rintro (on | ⟨pre,src,tail,eq,on⟩)
    · exact ⟨[],s,ss,rfl,on⟩
    · exact ⟨s :: pre,src,tail,by rw [eq];rfl,on⟩

theorem production_sources (raw init : Layers) (sources : List Source) :
    (processSources raw init sources).productionEnv = true ↔
      init.productionEnv ∨ hasProduction raw init sources := by
  induction sources generalizing init with
  | nil => simp [processSources,hasProduction]
  | cons src ss ih =>
    change (processSources raw (applySource init src (raw.atSource src)) ss).productionEnv = true ↔ _
    rw [ih,enables_iff,has_cons,or_assoc]

theorem production_iff (raw : Layers) :
    (flatten raw).productionEnv = true ↔ hasProduction raw {} priority.reverse := by
  change (processSources raw {} priority.reverse).productionEnv = true ↔ _
  rw [production_sources]
  simp only [Bool.false_eq_true,false_or]

end Vnpm.Config.Dependencies

namespace Vnpm.Lifecycle

open Config Config.Dependencies

theorem production_in_command (ctx : Context) (snapshot raw : Layers) (paths : Paths)
    (bin cmd : String) (platform : Platform) (ci : String) :
    (commandEnv ctx snapshot (Dependencies.flatten raw) paths bin cmd platform ci).lookup "NODE_ENV" =
      some "production" ↔
    hasProduction raw {} priority.reverse ∨
      .text "dev" ∈ (Dependencies.flatten raw).values "omit" ∨
      (Export.apply ctx snapshot paths bin).lookup "NODE_ENV" = some "production" := by
  rw [← production_iff]
  by_cases on : (Dependencies.flatten raw).productionEnv = true ∨
      Value.text "dev" ∈ (Dependencies.flatten raw).values "omit"
  · rw [command_production _ _ _ _ _ _ _ _ on,← or_assoc]
    simp [on]
  · rw [not_or] at on
    rw [command_environment_kept _ _ _ _ _ _ _ _ (by simpa using on.1) on.2]
    simp only [on.1,on.2,Bool.false_eq_true,false_or]

end Vnpm.Lifecycle

namespace Vnpm.Runtime.Script

open Config Config.Dependencies

theorem production_in_script (loaded : Loaded) (raw : Layers) (bin cmd : String)
    (platform : Lifecycle.Platform) (processed : loaded.config = flatten raw) :
    (Caller.npm.environment loaded bin cmd platform).lookup "NODE_ENV" = some "production" ↔
      hasProduction raw {} priority.reverse ∨
      .text "dev" ∈ (flatten raw).values "omit" ∨
      (Export.apply loaded.ctx loaded.exportConfig loaded.paths bin).lookup "NODE_ENV" = some "production" := by
  rw [Caller.environment,processed]
  exact Lifecycle.production_in_command ..

theorem production_direct (loaded : Loaded) (bin cmd : String)
    (platform : Lifecycle.Platform) (notice : String → IO Unit) :
    ((Caller.direct notice).environment loaded bin cmd platform).lookup "NODE_ENV" =
      loaded.ctx.env.lookup "NODE_ENV" := by
  rfl

end Vnpm.Runtime.Script

namespace Vnpm.Config.Export

theorem node_name (key : String) : envName key ≠ "NODE_ENV" := by
  have bound : "npm_config_".length ≤ (envName key).length := by simp [envName]
  intro eq
  rw [eq] at bound
  exact (by decide : ¬ "npm_config_".length ≤ "NODE_ENV".length) bound

theorem variable_node_env (cfg : Layers) (p : String × String) (hp : p ∈ variables cfg) :
    p.1 ≠ "NODE_ENV" := by
  obtain ⟨key,_,h⟩ := List.mem_filterMap.mp hp
  simp [entry?,Option.bind_eq_some_iff,guard] at h
  grind [node_name]

theorem overlay_keeps (env updates : Environment) (key : String)
    (absent : ∀ p ∈ updates, p.1 ≠ key) :
    (env.overlay updates).lookup key = env.lookup key := by
  induction updates generalizing env with
  | nil => rfl
  | cons p rest ih =>
    change ((env.set p.1 p.2).overlay rest).lookup key = _
    rw [ih _ (fun x h => absent _ (List.mem_cons_of_mem _ h)),
      Environment.lookup_other _ _ _ _ (absent p List.mem_cons_self).symm]

theorem no_direct_node_env (cfg : Layers) : (direct cfg).lookup "NODE_ENV" = none := by
  simp [direct,Option.bind_eq_some_iff,guard]
  grind

theorem keep_binding (overrides : Bindings) (env : Environment) (key : String)
    (absent : overrides.lookup key = none) :
    ((env.filterMap fun (name,v) =>
      if (overrides.lookup name).isSome then none else some (name,Value.text v)).lookup key).map Value.render =
      env.lookup key := by
  induction env with
  | nil => rfl
  | cons p rest ih =>
    obtain ⟨k,v⟩ := p
    by_cases eq : key = k
    · subst k
      simp [absent]
      rfl
    · cases h : (overrides.lookup k).isSome <;>
        simp only [List.filterMap_cons,h,Bool.false_eq_true,↓reduceIte,List.lookup_cons,
          beq_eq_false_iff_ne.mpr eq,ih]

theorem node_env (ctx : Context) (snapshot : Layers) (paths : Paths) (bin : String) :
    (apply ctx snapshot paths bin).lookup "NODE_ENV" = ctx.env.lookup "NODE_ENV" := by
  rw [render_lookup]
  have none : (strings (variables snapshot)).reverse.lookup "NODE_ENV" = none := by
    apply List.lookup_eq_none_iff.mpr
    intro p hp
    obtain ⟨row,member,rfl⟩ := List.mem_map.mp (List.mem_reverse.mp hp)
    exact bne_iff_ne.mpr (variable_node_env snapshot row member).symm
  have text : (strings ctx.env).lookup "NODE_ENV" = (ctx.env.lookup "NODE_ENV").map Value.text :=
    Edit.map_values_lookup _ _ _
  simp only [fields, Environment.ordered_lookup, assignments, List.reverse_append,
    List.reverse_reverse, List.lookup_append, no_direct_node_env,text]
  have sep (a b : Environment) : strings (a ++ b) = strings a ++ strings b := List.map_append
  simp only [sep, List.reverse_append, List.lookup_append, none, Option.none_or]
  simp [strings, List.lookup]
  cases ctx.env.lookup "NODE_ENV" <;> rfl

end Vnpm.Config.Export

namespace Vnpm.Runtime.Script

open Config Config.Dependencies

theorem production_origin (loaded : Loaded) (raw : Layers) (bin cmd : String)
    (platform : Lifecycle.Platform) (processed : loaded.config = flatten raw) :
    (Caller.npm.environment loaded bin cmd platform).lookup "NODE_ENV" = some "production" ↔
      hasProduction raw {} priority.reverse ∨
      .text "dev" ∈ (flatten raw).values "omit" ∨
      loaded.ctx.env.lookup "NODE_ENV" = some "production" := by
  rw [production_in_script _ raw _ _ _ processed,Export.node_env]

theorem unchanged_node_env (loaded : Loaded) (raw : Layers) (bin cmd : String)
    (platform : Lifecycle.Platform) (processed : loaded.config = flatten raw)
    (noSource : ¬ hasProduction raw {} priority.reverse)
    (included : .text "dev" ∉ (flatten raw).values "omit") :
    (Caller.npm.environment loaded bin cmd platform).lookup "NODE_ENV" =
      loaded.ctx.env.lookup "NODE_ENV" := by
  have off : (flatten raw).productionEnv = false := by
    rw [← production_iff] at noSource
    simpa using noSource
  rw [Caller.environment,processed,Lifecycle.command_environment_kept _ _ _ _ _ _ _ _ off included,
      Export.node_env]

end Vnpm.Runtime.Script
