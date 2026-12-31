import Vnpm.Resolver.Place

namespace Vnpm.Resolver

open Graph

theorem retained_iff (drop : Locations) (n : Node) :
    Mutation.retained drop n = true ↔ ∀ loc ∈ n.search, loc ∉ drop := by
  simp [Mutation.retained]

theorem root_protected (drop : Locations) (t : Tree) (hit : "" ∈ drop) :
    ∃ err, Mutation.remove t drop = .error err := by
  have notEmpty := Std.HashSet.isEmpty_eq_false_iff_exists_mem.mpr ⟨"", hit⟩
  simp [Mutation.remove, hit, notEmpty, throw, throwThe, MonadExceptOf.throw, bind, Except.bind]

theorem Mutation.clone_git_reference (t : Tree) (target : String) (dep : Node) :
    (clone t target dep).candidate.gitRef = dep.gitRef := by rfl

theorem Mutation.mem_brokenTargets (incoming outgoing : List Edge) (node target : String) :
    target ∈ brokenTargets node incoming outgoing ↔
      (target ≠ node ∨ externallyRequired node incoming = false) ∧
      ∃ e ∈ outgoing, e.problem.isSome = true ∧ e.dest = some target := by
  simp only [brokenTargets, List.mem_filterMap, List.mem_filter, Option.filter_eq_some_iff,
    Bool.or_eq_true, Bool.not_eq_true', bne_iff_ne]
  grind

theorem Mutation.required_not_seed (incoming outgoing : List Edge) (node : String) (e : Edge)
    (present : e ∈ incoming) (external : e.src ≠ node)
    (required : e.kind.isOptional = false) (satisfied : e.problem = none) :
    node ∉ brokenTargets node incoming outgoing := by
  have need : externallyRequired node incoming = true :=
    List.any_eq_true.mpr ⟨e, present, by simp [external, required, satisfied]⟩
  simp [mem_brokenTargets, need]

theorem Mutation.displaced_survives {t : Tree} {loc : String} {oldDeps : Locations} {cleanup : Cleanup}
    (ok : invalidated t loc oldDeps = .ok cleanup) (e : Edge) (present : e ∈ t.edgesIn loc)
    (external : e.src ≠ loc) (required : e.kind.isOptional = false) (invalid : e.problem = some .invalid) :
    loc ∉ cleanup.drop := by
  have needed : (t.edgesIn loc).any (fun d =>
      d.src != loc && !d.kind.isOptional && d.problem == some .invalid) = true :=
    List.any_eq_true.mpr ⟨e,present,by simp [external,required,invalid]⟩
  unfold invalidated at ok
  cases h : deletionCandidates t loc oldDeps with
  | error err => simp [h,Except.map] at ok
  | ok candidates =>
    simp [h,Except.map] at ok
    rw [← ok]
    simp [preserveDisplaced,needed]

theorem Mutation.other_candidates (loc other : String) (incoming : List Edge) (drop : Locations)
    (different : other ≠ loc) :
    other ∈ (preserveDisplaced loc incoming drop).drop ↔ other ∈ drop := by
  unfold preserveDisplaced
  split <;> simp [Ne.symm different]

theorem Mutation.deferred_iff (loc : String) (incoming : List Edge) (drop : Locations) :
    (preserveDisplaced loc incoming drop).deferred = true ↔
      loc ∈ drop ∧ ∃ e ∈ incoming, e.src ≠ loc ∧ e.kind.isOptional = false ∧ e.problem = some .invalid := by
  simp [preserveDisplaced, and_assoc]
  split <;> simp_all

theorem Mutation.optional_targets (incoming outgoing : List Edge) (node : String)
    (optional : externallyRequired node incoming = false) :
    brokenTargets node incoming outgoing =
      (outgoing.filter (·.problem.isSome)).filterMap (·.dest) := by
  unfold brokenTargets
  apply congrArg (fun f : Edge → Option String =>
    (outgoing.filter (·.problem.isSome)).filterMap f)
  funext e
  cases e.dest <;> simp [optional]

namespace Mutation.Move

theorem nested (m : Move) (suffix : String) :
    m.location (m.before ++ "/node_modules/" ++ suffix) =
      m.after ++ "/node_modules/" ++ suffix := by
  unfold location
  split
  · rename_i rest hit
    have same := (String.append_right_inj _).mp (String.eq_append_of_dropPrefix?_string_eq_some hit)
    rw [same]
  · rename_i miss
    rw [← String.dropPrefix?_toSlice, String.Slice.dropPrefix?_eq_none_iff,
      String.startsWith_toSlice] at miss
    simp at miss

theorem unrelated (m : Move) (loc : String)
    (outside : ∀ suffix, loc ≠ m.before ++ "/node_modules/" ++ suffix) :
    m.location loc = loc := by
  unfold location
  split
  · rename_i rest hit
    exact False.elim (outside _ (String.eq_append_of_dropPrefix?_string_eq_some hit))
  · rfl

theorem transfer (m : Move) (root : String) (n : Node) :
    (m.node root n).location = m.location n.location ∧
    (m.node root n).link = n.link.map m.location ∧
    (m.node root n).pkg = n.pkg ∧ (m.node root n).integrity = n.integrity ∧
    (m.node root n).name = n.name := by
  by_cases fixed : (m.location n.location == n.location && n.link.map m.location == n.link) = true
  · have same := Bool.and_eq_true _ _ |>.mp fixed
    simp [node, beq_iff_eq.mp same.1, beq_iff_eq.mp same.2]
  · simp [node, fixed]

theorem incoming (m : Move) (root : String) (n : Node) (suffix : String)
    (target : n.link = some (m.before ++ "/node_modules/" ++ suffix)) :
    (m.node root n).link = some (m.after ++ "/node_modules/" ++ suffix) := by
  simp [(m.transfer root n).2.1, target, nested]

theorem obsolete_iff (m : Move) (o : Obsolete) (loc : String) :
    (loc ∈ (m.obsolete o).deps ↔ ∃ old ∈ o.deps, m.location old = loc) ∧
    (loc ∈ (m.obsolete o).peers ↔ ∃ old ∈ o.peers, m.location old = loc) := by
  simp [obsolete, Std.HashSet.mem_ofList]

end Mutation.Move

namespace Place

theorem highest_success (trials : List Trial) (choice : Trial) (h : best trials = some choice) :
    choice.decision.result ≠ .conflict ∧
    ∃ higher lower, trials.reverse = higher ++ choice :: lower ∧
      ∀ c ∈ higher, c.decision.result = .conflict := by
  obtain ⟨good, higher, lower, split, rest⟩ := List.find?_eq_some_iff_append.mp h
  refine ⟨by simpa using good, higher, lower, split, ?_⟩
  simpa using rest

theorem strict_success (trials : List Trial) (opts : Place.Options) (mine : Bool)
    (regular : opts.force = false) (required : mine = true ∨ opts.strict = true)
    (result : Option Trial) (ok : select trials opts mine = .ok result) :
    ∃ c ∈ trials, result = some c ∧ c.decision.result ≠ .conflict := by
  unfold select at ok
  cases h : best trials with
  | some c =>
    exact ⟨c, List.mem_reverse.mp (List.mem_of_find?_eq_some h),
      by simpa [h] using ok.symm, (highest_success trials c h).1⟩
  | none =>
    rcases required with r | r <;> simp [h, regular, r] at ok

theorem failure_iff (trials : List Trial) (opts : Place.Options) (mine : Bool) :
    select trials opts mine = .error () ↔ opts.force = false ∧
      (mine = true ∨ opts.strict = true) ∧ ∀ c ∈ trials, c.decision.result = .conflict := by
  have eq : best trials = none ↔ ∀ c ∈ trials, c.decision.result = .conflict := by
    simp [best, List.find?_eq_none]
  rw [← eq]
  unfold select
  cases best trials <;> cases opts.force <;> cases mine <;> cases opts.strict <;> simp

theorem self_only_witness (trials : List Trial) (opts : Place.Options) (mine : Bool)
    (c : Trial) (picked : select trials opts mine = .ok (some c))
    (groupConflict : c.decision.result = .conflict) :
    c ∈ trials ∧ effective c ≠ .conflict ∧ (opts.force = true ∨ (mine = false ∧ opts.strict = false)) := by
  unfold select at picked
  split at picked
  · rename_i full h
    have eq : full = c := by simpa using picked
    subst full
    exact ((highest_success trials c h).1 groupConflict).elim
  split at picked
  · contradiction
  rename_i permissive
  have found : bestSelf trials = some c := by simpa using picked
  refine ⟨List.mem_reverse.mp (List.mem_of_find?_eq_some found), ?_, ?_⟩
  · simpa [effective, groupConflict] using List.find?_some found
  · cases f : opts.force <;> simp [f] at permissive ⊢
    exact permissive

theorem explicit_revisited (ctx : Context) (opts : Place.Options) (e : Edge)
    (explicit : ctx.policy.explicitRequest = true) : alreadyValid ctx opts e = false := by
  simp [alreadyValid, explicit]

theorem notified_conflict (r : Result) (c : Conflict) :
    idOf c.edge ∈ (r.warn c).conflicts ∧ c ∈ (r.warn c).warnings := by
  simp [Result.warn]

end Place
end Vnpm.Resolver
