import Vnpm.Config.Validation

namespace Vnpm.Config.Validation

theorem conflict_clear (key : String) (seen : List String) :
    conflict key seen = none ↔ ∀ earlier ∈ seen, earlier ∉ (exclusive.lookup key).getD [] := by
  rw [conflict, List.find?_eq_none]
  constructor
  · intro clean earlier mem forbidden
    exact clean earlier forbidden (List.contains_iff_mem.mpr mem)
  · intro clean earlier forbidden mem
    exact clean earlier (List.contains_iff_mem.mp mem) forbidden

/-- Complete characterization when the current source cannot be skipped.
    The later declaration is raw and the earlier assignment is expanded. -/
theorem named_iff (env : Environment) (seen keys : List String) :
    namedExclusions env none seen keys = .ok () ↔
      (∀ k ∈ keys, ∀ earlier ∈ seen, earlier ∉ (exclusive.lookup k).getD []) ∧
      keys.Pairwise (fun a b => interpolate env a ∉ (exclusive.lookup b).getD []) := by
  induction keys generalizing seen with
  | nil => simp [namedExclusions]
  | cons k ks ih =>
    rw [namedExclusions, List.pairwise_cons]
    cases h : conflict k seen with
    | some other =>
      have bad := mt (conflict_clear k seen).mpr (by simp [h])
      simp [bad]
    | none =>
      have head := (conflict_clear k seen).mp h
      rw [ih]
      constructor
      · rintro ⟨earlier,tail⟩
        refine ⟨?_,fun b hb => earlier b hb _ (List.mem_cons_self ..),tail⟩
        intro b hb name mem
        rcases List.mem_cons.mp hb with rfl | hk
        · exact head name mem
        · exact earlier b hk name (List.mem_cons_of_mem _ mem)
      · rintro ⟨earlier,first,tail⟩
        refine ⟨?_,tail⟩
        intro b hb name mem
        rcases List.mem_cons.mp mem with rfl | old
        · exact first b hb
        · exact earlier b (List.mem_cons_of_mem _ hb) name old

theorem env_skips (env : Environment) (cli : Layer) (seen rest : List String)
    (key other : String) (hit : conflict key seen = some other)
    (given : (cli.bindings.lookup other).isSome) :
    namedExclusions env (some cli) seen (key :: rest) = namedExclusions env (some cli) seen rest := by
  simp [namedExclusions,hit,given]

theorem env_rejects (env : Environment) (cli : Layer) (seen rest : List String)
    (key other : String) (hit : conflict key seen = some other)
    (absent : cli.bindings.lookup other = none) :
    namedExclusions env (some cli) seen (key :: rest) =
      .error s!"--{key} cannot be provided when using --{other}" := by
  simp [namedExclusions,hit,absent]

theorem input_names (ctx : Context) (cli : Layer) :
    (inputEnvironment ctx cli).declaredKeys = some ((environmentFields ctx.env).map Prod.fst) := by
  simp only [inputEnvironment]
  split <;> rfl

theorem named_input (ctx : Context) (cli : Layer)
    (special : (environmentFields ctx.env).any (fun pair => interpolated pair.1)) :
    (inputEnvironment ctx cli).bindings =
      (environmentFrom ctx ((environmentFields ctx.env).filter fun pair => !shadowed cli pair.1) true).bindings := by
  simp [inputEnvironment,special]

theorem env_rejection_stops (env : Environment) (cfg : Layers) (layer : Layer) (why : String)
    (error : namedExclusions env (some (cfg.atSource .cli)) (previousKeys cfg)
      (layer.declaredKeys.getD layer.keys) = .error why) :
    loadChecked env cfg .env layer = .error why := by
  simp [loadChecked,error]
  rfl

theorem accepted_input (env : Environment) (cfg result : Layers) (src : Source) (layer : Layer)
    (success : loadChecked env cfg src layer = .ok result) :
    result = loadLayer cfg src layer := by
  unfold loadChecked at success
  dsimp only at success
  split at success
  · cases h : namedExclusions env (some (cfg.atSource .cli)) (previousKeys cfg)
      (layer.declaredKeys.getD layer.keys) <;> simp [h,Bind.bind,Except.bind] at success
    exact Except.ok.inj success.symm
  · split at success
    · cases h : namedExclusions env none (previousKeys cfg) (layer.declaredKeys.getD layer.keys) <;>
        simp [h,Bind.bind,Except.bind] at success
      exact Except.ok.inj success.symm
    · cases h : exclusions (previousKeys cfg) (layer.declaredKeys.getD layer.keys) <;>
        simp [h,Bind.bind,Except.bind] at success
      exact Except.ok.inj success.symm

end Vnpm.Config.Validation
