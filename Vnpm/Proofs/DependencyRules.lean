import Vnpm.Proofs.Validation

namespace Vnpm.Config.Dependencies

open DependencyRules

theorem production_truthy (cfg : Layers) (v : Value)
    (only : cfg.get "only" = some .null)
    (prod : cfg.get "production" = some v) (on : v.truthy) :
    Action.push .omitType (.text "dev") ∈ actions cfg := by
  simp [actions,groups,action,only,prod,matchesRule,Value.noPrimitive,Value.render,on]

theorem optional_strict (v : Value) :
    (matchesRule ⟨"optional",.no,.omitType⟩ v ↔ v = .flag false) ∧
    (matchesRule ⟨"optional",.yes,.includeType⟩ v ↔ v = .flag true) := by
  simp [matchesRule]

theorem additions_iff (side : Side) (xs : List Action) (v : Value) :
    v ∈ additions side xs ↔ Action.push side v ∈ xs := by
  simp only [additions, List.mem_filterMap]
  constructor
  · rintro ⟨item, mem, found⟩
    cases item with
    | fail => contradiction
    | push target value =>
      simp at found
      obtain ⟨rfl,rfl⟩ := found
      exact mem
  · exact fun mem => ⟨_, mem, by simp⟩

theorem resolve_omitted (cfg : Layers) (v : Value) :
    v ∈ (resolve cfg).omitTypes ↔
      (v ∈ inputs cfg "omit" ∨ .push .omitType v ∈ actions cfg) ∧
      v ∉ inputs cfg "include" ∧ .push .includeType v ∉ actions cfg := by
  rw [resolve,combine,omit_iff]
  simp [additions_iff]

theorem resolve_exclusive (cfg : Layers) {v : Value} (h : v ∈ (resolve cfg).includeTypes) :
    v ∉ (resolve cfg).omitTypes :=
  disjoint _ _ h

theorem input_scalar (cfg : Layers) (key : String) (v : Value)
    (found : fileScalar cfg key = some v) :
    inputs cfg key = [] ∧ ((nonArray cfg key).isSome ↔ v.truthy) := by
  cases truth : v.truthy <;> simp [inputs, nonArray, found, truth, guard]

theorem failure_action (cfg : Layers) (steps : List Action) (why : String)
    (h : steps.findSome? (actionError cfg) = some why) :
    failure cfg steps = some why := by
  simp [failure,h]

theorem failure_omit (cfg : Layers) (steps : List Action) (kind : String)
    (ok : steps.findSome? (actionError cfg) = none) (bad : nonArray cfg "omit" = some kind) :
    failure cfg steps = some (iterableError kind) := by
  simp [failure,ok,bad]

theorem numeric_scalar (cfg : Layers) (key : String) (src : Source) (n : Decimal)
    (selected : cfg.find key = some (src,.number n))
    (file : src ∈ [Source.builtin,.global,.user,.project]) :
    inputs cfg key = [] ∧
      nonArray cfg key = (if n.mantissa = 0 then none else some ("number " ++ n.render)) := by
  have scalar : fileScalar cfg key = some (.number n) := by
    simp at file
    rcases file with rfl|rfl|rfl|rfl <;> simp [fileScalar,selected,guard] <;> rfl
  refine ⟨(input_scalar _ _ _ scalar).1, ?_⟩
  by_cases zero : n.mantissa = 0 <;> simp [nonArray,scalar,Value.truthy,zero,guard,Value.render]
  rfl

theorem numeric_omit_failure (cfg : Layers) (steps : List Action) (src : Source) (n : Decimal)
    (selected : cfg.find "omit" = some (src,.number n))
    (file : src ∈ [Source.builtin,.global,.user,.project])
    (nonzero : n.mantissa ≠ 0)
    (ok : steps.findSome? (actionError cfg) = none) :
    failure cfg steps = some (iterableError ("number " ++ n.render)) := by
  apply failure_omit _ _ _ ok
  simp [(numeric_scalar _ _ _ _ selected file).2,nonzero]

theorem failure_filter (cfg : Layers) (steps : List Action) (kind : String)
    (ok : steps.findSome? (actionError cfg) = none) (good : nonArray cfg "omit" = none)
    (bad : nonArray cfg "include" = some kind)
    (nonempty : inputs cfg "omit" ++ additions .omitType steps ≠ []) :
    failure cfg steps = some "include.includes is not a function" := by
  simp [failure,ok,good,bad,nonempty]

theorem agent_text_iff (v : Value) : agentFailure v = none ↔ ∃ s, v = .text s := by
  cases v <;> simp [agentFailure]

theorem null_agent_iff (v : Value) :
    agentFailure v = some "Cannot read properties of null (reading 'replace')" ↔ v = .null := by
  cases v <;> simp [agentFailure]

theorem first_failure_at (cfg : Layers) (steps : List Action) (keys : List String) (why : SetupIssue) :
    sourceFailure cfg steps keys = some why ↔
      ∃ left k right, keys = left ++ k :: right ∧
        (∀ earlier ∈ left, optionFailure cfg keys ((cfg.get "user-agent").bind agentFailure)
          (failure cfg steps) earlier = none) ∧
        optionFailure cfg keys ((cfg.get "user-agent").bind agentFailure) (failure cfg steps) k = some why := by
  unfold sourceFailure
  generalize optionFailure _ _ _ _ = f
  induction keys with
  | nil => simp
  | cons k ks ih =>
    constructor
    · intro found
      cases head : f k with
      | some msg =>
        simp [head] at found
        exact ⟨[],k,ks,rfl,by simp,found ▸ head⟩
      | none =>
        have next : ks.findSome? f = some why := by simpa [head] using found
        obtain ⟨left,name,right,rfl,before,atKey⟩ := ih.mp next
        exact ⟨k :: left,name,right,rfl,by simpa [head] using before,atKey⟩
    · rintro ⟨left,name,right,eq,before,atKey⟩
      cases left with
      | nil =>
        simp at eq
        obtain ⟨rfl,rfl⟩ := eq
        simp [atKey]
      | cons x rest =>
        simp at eq
        obtain ⟨rfl,rfl⟩ := eq
        have none := before k (by simp)
        simpa [none] using ih.mpr ⟨rest,name,right,rfl,fun p h =>
          before p (List.mem_cons_of_mem _ h),atKey⟩

theorem workspace_refresh (cfg : Layers) (steps : List Action) (k why : String)
    (rest : List String) (workspace : k ∈ ["workspace","workspaces","user-agent"])
    (invalid : (cfg.get "user-agent").bind agentFailure = some why) :
    sourceFailure cfg steps (k :: rest) = some (.plain why) := by
  apply (first_failure_at ..).mpr
  exact ⟨[],k,rest,rfl,by simp,by simp [optionFailure,workspace,invalid]⟩

theorem apply_failure (cfg : Layers) (src : Source) (layer : Layer) (why : SetupIssue)
    (prior : cfg.flattenFailure = none) (user : src ≠ .defaults)
    (failed : sourceFailure (cfg.set src layer)
      (if layer.keys.any (("omit" :: triggers).contains ·) then actions (cfg.set src layer) else [])
      layer.keys = some why) :
    (applySource cfg src layer).flattenFailure = some why.message ∧
    (applySource cfg src layer).flattenCode = why.code := by
  have skip : (src == .defaults) = false := by cases src <;> first | rfl | contradiction
  simp only [applySource,prior,skip,Option.isSome_none,Bool.or_false,
    Bool.false_eq_true,ite_false,failed]
  exact ⟨rfl,rfl⟩

theorem error_preserved (cfg : Layers) (src : Source) (layer : Layer) (why : String)
    (h : cfg.flattenFailure = some why) :
    (applySource cfg src layer).flattenFailure = some why := by
  simp [applySource,h,Layers.set]

theorem first_error (cfg cur : Layers) (rest : List Source) (why : String)
    (h : cur.flattenFailure = some why) :
    (rest.foldl (fun acc src => applySource acc src (cfg.atSource src)) cur).flattenFailure =
      some why := by
  induction rest generalizing cur with
  | nil => exact h
  | cons src rest ih => exact ih _ (error_preserved _ _ _ _ h)

end Vnpm.Config.Dependencies
