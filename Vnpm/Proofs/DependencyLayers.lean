import Vnpm.Proofs.DependencyRules
import Vnpm.Proofs.CommandColors

namespace Vnpm.Config.Dependencies

open DependencyRules

theorem set_list_lookup (layer : Layer) (key : String) (values : List Value) :
    (setList layer key values).bindings.lookup key = some (Value.fromValues values) := by
  have after (xs : Bindings) : (xs.filter (·.1 != key)).reverse.lookup key = none := by
    apply List.lookup_eq_none_iff.mpr
    intro p h
    exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp (List.mem_reverse.mp h)).2))
  simp [setList,assign,List.lookup_append,after]

theorem own_array (cfg : Layers) (child : Source) (key : String) (value : Value) (xs : List Value)
    (own : cfg.find key = some (child,value)) :
    pushInherited cfg child key xs = cfg := by
  have same : (child == child) = true := by cases child <;> rfl
  simp [pushInherited,own,same]

theorem inherited_array (cfg : Layers) (child owner : Source) (key : String) (v : Value)
    (h : cfg.find key = some (owner,v)) (ne : owner ≠ child) (xs : List Value) (somePush : xs ≠ []) :
    (pushInherited cfg child key xs).read owner key =
      some (Value.fromValues (inputs cfg key ++ xs)) := by
  have diff : (owner == child) = false := by cases owner <;> cases child <;> first | rfl | contradiction
  simp [pushInherited,h,diff,somePush,Layers.set,Layers.read,set_list_lookup]

theorem owner_only (cfg : Layers) (child owner src : Source) (key : String) (v : Value)
    (h : cfg.find key = some (owner,v)) (ne : src ≠ owner) (xs : List Value) :
    (pushInherited cfg child key xs).atSource src = cfg.atSource src := by
  simp [pushInherited,h]
  split <;> simp [Layers.set,ne]

theorem child_shadow (cfg : Layers) (src : Source) (layer : Layer) (steps : List Action) :
    (install cfg src layer steps).atSource src =
      setList (setList layer "omit" (combine cfg steps).omitTypes) "include" (combine cfg steps).includeTypes := by
  simp [install,Layers.set]

theorem install_production (cfg : Layers) (src : Source) (layer : Layer) (steps : List Action) :
    (install cfg src layer steps).productionEnv ↔ cfg.productionEnv ∨
      ((.text "dev" ∈ inputs cfg "omit" ∨ .push .omitType (.text "dev") ∈ steps) ∧
        .text "dev" ∉ inputs cfg "include" ∧ .push .includeType (.text "dev") ∉ steps) := by
  simp only [install, Bool.or_eq_true, List.contains_iff_mem, combine, omit_iff]
  simp [additions_iff]

theorem source_production (cfg : Layers) (src : Source) (layer : Layer)
    (on : cfg.productionEnv) : (applySource cfg src layer).productionEnv := by
  simp [applySource]
  split
  · exact on
  · split
    · exact on
    · split
      · exact (install_production (cfg.set src layer) src layer _).mpr (.inl on)
      · exact on

theorem production_preserved (cfg cur : Layers) (rest : List Source) (on : cur.productionEnv) :
    (rest.foldl (fun acc src => applySource acc src (cfg.atSource src)) cur).productionEnv := by
  induction rest generalizing cur with
  | nil => exact on
  | cons src rest ih => exact ih _ (source_production _ _ _ on)

end Vnpm.Config.Dependencies

namespace Vnpm.Config

theorem Environment.lookup_other (env : Environment) (key name value : String) (ne : key ≠ name) :
    (env.set name value).lookup key = env.lookup key := by
  have diff : (key == name) = false := beq_eq_false_iff_ne.mpr ne
  simp [set,List.lookup,diff]
  induction env with
  | nil => rfl
  | cons x rest ih =>
    obtain ⟨k,v⟩ := x
    by_cases here : k = name
    · simp [here,diff,List.lookup,ih]
    · simp [here,List.lookup,ih]

end Vnpm.Config

namespace Vnpm.Lifecycle

open Config

theorem command_production (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci : String)
    (on : cfg.productionEnv ∨ .text "dev" ∈ cfg.values "omit") :
    (commandEnv ctx snapshot cfg paths npmBin command platform ci).lookup "NODE_ENV" =
      some "production" := by
  simp [commandEnv, commandAssignments, on, Environment.ordered_lookup, List.lookup]

theorem command_environment_kept (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci : String)
    (off : cfg.productionEnv = false) (absent : .text "dev" ∉ cfg.values "omit") :
    (commandEnv ctx snapshot cfg paths npmBin command platform ci).lookup "NODE_ENV" =
      (Export.apply ctx snapshot paths npmBin).lookup "NODE_ENV" := by
  simp [commandEnv, commandAssignments, off, absent, Environment.ordered_lookup, List.lookup]

end Vnpm.Lifecycle
