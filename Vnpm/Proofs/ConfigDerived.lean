import Vnpm.Config.Dependencies
import Vnpm.Install.Options

namespace Vnpm.Config.Dependencies

open DependencyRules

private theorem splitPoint (rows : Bindings) (test : String × Value → Bool) :
    rows.takeWhile test ++ rows.drop (rows.takeWhile test).length = rows := by
  induction rows with
  | nil => rfl
  | cons a rows ih => cases h : test a <;> simp [List.takeWhile, h, ih]

private theorem lookup_filter (rows : Bindings) (key other : String) (ne : other ≠ key) :
    (rows.filter (·.1 != key)).lookup other = rows.lookup other := by
  induction rows with
  | nil => rfl
  | cons pair rows ih =>
    rcases pair with ⟨name, value⟩
    by_cases h : name = key
    · subst name
      simp [List.lookup, beq_eq_false_iff_ne.mpr ne, ih]
    · simp [List.filter, List.lookup, bne_iff_ne.mpr h, ih]

theorem assign_lookup (layer : Layer) (key : String) (v : Value) :
    (assign layer key v).bindings.lookup key = some v := by
  have after (xs : Bindings) : (xs.filter (·.1 != key)).reverse.lookup key = none := by
    apply List.lookup_eq_none_iff.mpr
    intro p h
    exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp (List.mem_reverse.mp h)).2))
  simp [assign, List.lookup_append, after]

theorem assign_other (layer : Layer) (key other : String) (v : Value) (ne : other ≠ key) :
    (assign layer key v).bindings.lookup other = layer.bindings.lookup other := by
  have h := congrArg (fun xs => xs.reverse.lookup other)
    (splitPoint layer.bindings.reverse (·.1 != key))
  simp only [List.reverse_append, List.reverse_reverse, List.lookup_append] at h
  simpa [assign, List.lookup_append, ← List.filter_reverse, lookup_filter _ _ _ ne,
    List.lookup, beq_eq_false_iff_ne.mpr ne] using h

theorem projection_prefix (cfg : Layers) (key : String)
    (trigger : key = "save-exact" ∨ key = "save-prefix") :
    projection cfg key = some ("save-prefix",
      if (cfg.get "save-exact").any Value.truthy then .text ""
      else (cfg.get "save-prefix").getD .undefined) := by
  rcases trigger with h | h <;> subst key <;> rfl

theorem exact_overrides_prefix (cfg : Layers) (prepared layer : Layer) (key : String) (value : Value)
    (trigger : key = "save-exact" ∨ key = "save-prefix")
    (found : cfg.get "save-exact" = some value) (active : value.truthy) :
    (projectKey cfg prepared layer key).bindings.lookup "save-prefix" = some (.text "") := by
  have skip : ("omit" :: triggers).contains key = false := by
    rcases trigger with h | h <;> subst key <;> decide
  simp only [projectKey, skip, Bool.false_eq_true, ↓reduceIte, projection_prefix cfg key trigger]
  simp [found,active,assign_lookup]

theorem project_write (cfg : Layers) (prepared layer : Layer) (key name : String) (v : Value)
    (scalar : ("omit" :: triggers).contains key = false)
    (write : projection cfg key = some (name,v)) :
    (projectKey cfg prepared layer key).bindings.lookup name = some v := by
  simp only [projectKey, scalar, Bool.false_eq_true, ↓reduceIte, write, assign_lookup]

theorem project_key_raw (cfg : Layers) (prepared layer : Layer) (key : String) :
    (projectKey cfg prepared layer key).raw = layer.raw := by
  simp only [projectKey]
  split
  · rfl
  · split <;> rfl

theorem fold_raw (cfg : Layers) (prepared layer : Layer) (keys : List String) :
    (keys.foldl (projectKey cfg prepared) layer).raw = layer.raw := by
  induction keys generalizing layer with
  | nil => rfl
  | cons k keys ih => simp only [List.foldl_cons, ih, project_key_raw]

theorem projection_name (cfg : Layers) (key target : String) (v : Value)
    (h : projection cfg key = some (target,v)) :
    target ∈ ["install-strategy", "auth-type", "save-prefix"] := by
  unfold projection at h
  dsimp only at h
  split at h <;> (try split at h) <;> simp_all <;> grind

theorem project_other (cfg : Layers) (prepared layer : Layer) (key other : String)
    (unrelated : other ∉ ["install-strategy", "auth-type", "save-prefix", "omit", "include"]) :
    (projectKey cfg prepared layer key).bindings.lookup other = layer.bindings.lookup other := by
  simp only [projectKey]
  split
  · rw [assign_other, assign_other] <;> simp_all
  · split
    · rfl
    · rename_i name value projected
      apply assign_other
      have bound := projection_name _ _ _ _ projected
      simp_all
      grind

theorem fold_other (cfg : Layers) (prepared layer : Layer) (keys : List String) (other : String)
    (unrelated : other ∉ ["install-strategy", "auth-type", "save-prefix", "omit", "include"]) :
    (keys.foldl (projectKey cfg prepared) layer).bindings.lookup other = layer.bindings.lookup other := by
  induction keys generalizing layer with
  | nil => rfl
  | cons k keys ih => rw [List.foldl_cons, ih, project_other _ _ _ _ _ unrelated]

theorem source_raw (cfg : Layers) (src : Source) (layer : Layer) :
    ((applySource cfg src layer).atSource src).raw = layer.raw := by
  have proj (prepared : Layer) (h : prepared.raw = layer.raw) :
      (project (cfg.set src layer) layer prepared layer.keys).raw = layer.raw := by
    simp only [project]
    split
    · exact fold_raw _ _ _ _
    · exact h
  simp [applySource]
  split
  · simp [Layers.set]
  · split
    · simp [Layers.set]
    · simp only [Id.run, pure, Layers.set, ↓reduceIte]
      apply proj
      split <;> simp [install, Layers.set, setList, assign]

theorem later_legacy (cfg : Layers) (prepared layer : Layer) (earlier : List String)
    (enabled : (cfg.get "legacy-bundling").any Value.truthy) :
    (project cfg layer prepared (earlier ++ ["legacy-bundling"])).bindings.lookup
      "install-strategy" = some (.text "nested") := by
  have action : projection cfg "legacy-bundling" = some ("install-strategy", .text "nested") := by
    simp [projection, enabled]
  simp only [project, List.any_append, List.any_cons, action, Option.isSome_some]
  simpa using project_write cfg prepared (earlier.foldl (projectKey cfg prepared) layer)
    _ _ _ (by decide) action

theorem later_global_style (cfg : Layers) (prepared layer : Layer) (earlier : List String)
    (enabled : (cfg.get "global-style").any Value.truthy) :
    (project cfg layer prepared (earlier ++ ["global-style"])).bindings.lookup
      "install-strategy" = some (.text "shallow") := by
  have action : projection cfg "global-style" = some ("install-strategy", .text "shallow") := by
    simp [projection, enabled]
  simp only [project, List.any_append, List.any_cons, action, Option.isSome_some]
  simpa using project_write cfg prepared (earlier.foldl (projectKey cfg prepared) layer)
    _ _ _ (by decide) action

end Vnpm.Config.Dependencies

namespace Vnpm.Install

theorem selected_nested (cfg : Config.Layers) (src : Config.Source)
    (localMode : cfg.isGlobal = false)
    (effective : cfg.find "install-strategy" = some (src, .text "nested")) :
    strategy cfg = .nested := by
  simp [strategy, localMode, Config.Layers.string, Config.Layers.get, effective]

theorem selected_hoisted (cfg : Config.Layers) (src : Config.Source)
    (localMode : cfg.isGlobal = false)
    (effective : cfg.find "install-strategy" = some (src, .text "hoisted")) :
    strategy cfg = .hoisted := by
  simp [strategy, localMode, Config.Layers.string, Config.Layers.get, effective]

end Vnpm.Install
