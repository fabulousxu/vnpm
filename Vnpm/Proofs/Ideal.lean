import Vnpm.Resolver.Ideal
import Vnpm.Proofs.Verify
import Vnpm.Proofs.ApiArbOptional

namespace Vnpm.Resolver

open Graph

theorem Candidate.seed_select (env : Environment) (src : Node) (kind : Kind)
    (reuse : Option Group) :
    (seed env src).select kind reuse =
      match reuse with
      | some g => if kind.isPeer then .ok g else start env src
      | none => start env src := by
  cases reuse <;> rfl

/-- Compare sharing against constructing the virtual source at every request,
    including both early returns and propagation of provider errors. -/
theorem Candidate.propose_eq_unshared {m : Type → Type} [Monad m]
    (env : Environment) (provider : Provider m) (src : Node) (e : Edge)
    (reuse : Option Group) (limit : Nat) :
    propose env provider src e reuse limit (seed env src) =
      (do
        if let some g := reuse then
          if let some dep := reusable env g e then return ⟨e, g, dep, .virtual⟩
        if let some dep := shortcut env src e then
          return ⟨e, {source := src, tree := env.tree}, dep, .project⟩
        let base ← match reuse with
          | some g => if e.kind.isPeer then pure g else checked (start env src)
          | none => checked (start env src)
        let demand : Demand := {src, edge := e, required := e.kind != .peerOptional}
        let g ← expand env provider base demand limit
        return ⟨e, g, ← g.atName e.name, .virtual⟩ : ExceptT Error m Proposal) := by
  cases reuse <;> cases h : e.kind <;>
    simp only [propose, seed_select, h, Kind.isPeer] <;> rfl

theorem Candidate.project_never_reused (task : Proposal) (origin : task.origin = .project) :
    task.reusableGroup = none := by
  simp [Proposal.reusableGroup, origin]

theorem Candidate.virtual_reused (task : Proposal) (origin : task.origin = .virtual) :
    task.reusableGroup = some task.group := by
  simp [Proposal.reusableGroup, origin]

theorem Candidate.failed_preserves_error (g : Group) (e : Edge) (q : Request) (err : Graph.Error) :
    (fetched g e q (.error err)).error = some err ∧
    (fetched g e q (.error err)).location = Location.dependency "" e.name := by
  simp [fetched, failureNode, Node.create]

theorem Candidate.second_satisfies_parent (g : Group) (e : Edge) (n : Node)
    (chosen : selectSecond g e n = true) :
    e.src = "" ∧ satisfies g.tree n e = true := by
  simpa [selectSecond] using chosen

theorem Candidate.strict_rejects (env : Environment) (g : Group)
    (ordinary : env.settings.placement.force = false)
    (required : env.settings.placement.strict = true ∨ g.source.isRoot = true ∨ g.source.workspace = true) :
    tolerates env g = false := by
  rcases required with h | h | h <;> simp [tolerates, ordinary, h]

theorem Candidate.git_reference (root name : String) (q : Request) (doc : Json)
    (g : Package.Spec.Git) (source : q.spec.source = .git g) (ordinary : q.link = false) :
    (fromManifest root q name doc).gitRef = .fetched (g.attrs.commit.getD "") := by
  simp [fromManifest, Package.Spec.Result.registry,source,ordinary]

theorem Candidate.incomplete_registry (root name : String) (q : Request) (doc : Json)
    (registry : q.spec.registry = true) (bad : (Package.Normalize.common doc true).text "version" = "") :
    ((fromManifest root q name doc).error.map (·.code)) = some "EINCOMPLETEMANIFEST" := by
  simp [fromManifest, registry, bad, failureNode]

theorem Ideal.initial_pending_from (t prior : Tree) (settings : Settings) (w : Work)
    (ok : initial t settings prior = .ok w) :
    ∃ reached, dependencySet prior [""] (fun _ => true) = .ok reached ∧
      ∀ loc, loc ∈ w.pending ↔ loc = "" ∨ loc ∈ settings.targets ∨
        (loc ∈ t.all.map Node.location ∧
          ((loc ∈ reached ∧ needsVisit prior settings loc = true) ∨ requestedVisit t settings loc = true)) := by
  unfold initial at ok
  cases h : dependencySet prior [""] (fun _ => true) with
  | error e =>
    rw [h] at ok
    cases ok
  | ok reached =>
    rw [h] at ok
    cases ok
    refine ⟨reached, rfl, ?_⟩
    intro loc
    simp [initialQueue, seeds]
    grind

theorem Ideal.initial_pending (t : Tree) (settings : Settings) (w : Work)
    (ok : initial t settings = .ok w) :
    ∃ reached, dependencySet t [""] (fun _ => true) = .ok reached ∧
      ∀ loc, loc ∈ w.pending ↔ loc = "" ∨ loc ∈ settings.targets ∨
        (loc ∈ t.all.map Node.location ∧
          ((loc ∈ reached ∧ needsVisit t settings loc = true) ∨ requestedVisit t settings loc = true)) := by
  exact initial_pending_from t t settings w ok

theorem Ideal.update_requested (t : Tree) (settings : Settings) (w : Work)
    (ok : initial t settings = .ok w) (loc : String) (e : Edge) (n : Node)
    (member : loc ∈ t.all.map Node.location) (edge : e ∈ t.edgesOut loc)
    (target : e.dest.bind t.node? = some n)
    (localTree : t.opts.global = false) (selected : settings.targets ≠ [])
    (named : n.name ∈ settings.placement.updateNames) (child : n.isTop = false)
    (free : (Bundle.bundler t n.location).any (!·.isEmpty) = false) :
    loc ∈ w.pending := by
  obtain ⟨_,_,pending⟩ := initial_pending t settings w ok
  apply (pending loc).mpr
  refine Or.inr (Or.inr ⟨member, Or.inr ?_⟩)
  apply List.any_eq_true.mpr
  exact ⟨e, edge, by simp [target,namedTarget,localTree,selected,named,child,free]⟩

theorem Ideal.deferred_unrequested (t : Tree) (settings : Settings) (w : Work)
    (ok : initial t settings = .ok w) {reached : Locations}
    (closure : dependencySet t [""] (fun _ => true) = .ok reached)
    (loc : String) (other : loc ≠ "") (outside : loc ∉ reached)
    (implicit : loc ∉ settings.targets) (idle : requestedVisit t settings loc = false) :
    loc ∉ w.pending := by
  obtain ⟨_,h,pending⟩ := initial_pending t settings w ok
  rw [closure] at h
  cases h
  simp [pending,other,outside,implicit,idle]

namespace Ideal.Shadow

theorem restored_iff (tree : Tree) (e : Edge) (loc : String) :
    restored tree e loc = true ↔ ∃ live, edge? tree e.src e.name = some live ∧
      live.toDependency = e.toDependency ∧ live.problem = none ∧ live.dest = some loc := by
  simp only [restored, Option.any_eq_true, Bool.and_eq_true, Option.isNone_iff_eq_none, beq_iff_eq]
  simp [and_assoc]

theorem retained_consumer (before after : Tree) (edge e : Edge) (child replacement : String)
    (ok : acceptable before after edge child replacement = true)
    (incoming : e ∈ before.edgesIn child) (live : e.src ∈ after.nodes) :
    restored after e replacement = true := by
  simp only [acceptable, Bool.and_eq_true, List.all_eq_true] at ok
  simpa [live] using ok.1.2 e incoming

theorem protected_link (before after : Tree) (edge : Edge) (child replacement : String)
    (ok : acceptable before after edge child replacement = true)
    (n : Node) (member : n ∈ before.all) (live : n.location ∈ after.nodes)
    (dest : String) (target : n.link = some dest) (original : dest ∈ before.nodes) :
    dest ∈ after.nodes := by
  simp only [acceptable, Bool.and_eq_true, List.all_eq_true] at ok
  simpa [live,target,original] using ok.2 n member

theorem repair_changed (before after : Tree) (src name : String)
    (done : repair before src name = .ok after) (changed : after ≠ before) :
    ∃ e child replacement, edge? before src name = some e ∧
      candidate? before e = some (child,replacement) ∧
      canReplace before child replacement = .ok true ∧
      acceptable before after e child.location replacement.location = true ∧
      restored after e replacement.location = true := by
  unfold repair at done
  cases he : edge? before src name with
  | none => simp [he, pure, Except.pure, Ne.symm changed] at done
  | some e =>
    cases hc : candidate? before e with
    | none => simp [he, hc, pure, Except.pure, Ne.symm changed] at done
    | some pair =>
      obtain ⟨child,replacement⟩ := pair
      cases can : canReplace before child replacement with
      | error err => simp [he,hc,can,bind,Except.bind] at done
      | ok yes =>
        cases yes with
        | false => simp [he,hc,can,bind,Except.bind,pure,Except.pure,Ne.symm changed] at done
        | true =>
          cases hr : Mutation.remove before (.ofList [child.location]) with
          | error err => simp at hr; simp [he,hc,can,hr,bind,Except.bind] at done
          | ok next =>
            simp at hr
            simp [he,hc,can,hr,bind,Except.bind,pure,Except.pure] at done
            split at done
            · rename_i ok
              subst next
              exact ⟨e,child,replacement,rfl,hc,can,ok,
                (Bool.and_eq_true _ _ |>.mp (Bool.and_eq_true _ _ |>.mp ok).1).1⟩
            · exact False.elim (changed done.symm)

end Ideal.Shadow

theorem Ideal.transfer_work (w : Work) (m : Mutation.Move) (loc : String) :
    (loc ∈ (w.transfer m).pending ↔ ∃ old ∈ w.pending, m.location old = loc) ∧
    (loc ∈ (w.transfer m).links ↔ ∃ old ∈ w.links, m.location old = loc) ∧
    (loc ∈ (w.transfer m).failures ↔ ∃ old ∈ w.failures, m.location old = loc) ∧
    (loc ∈ (w.transfer m).seen ↔ ∃ old ∈ w.seen, m.location old = loc) := by
  simp [Work.transfer, Std.HashSet.mem_ofList]

theorem Ideal.revisitedPeers_iff (t : Tree) (loc : String) (replaced : Bool) (request : Edge)
    (key : EdgeId × String) :
    key ∈ revisitedPeers t loc replaced request ↔
      replaced = true ∧ (∃ e ∈ t.edgesOut loc, e.dest = some loc ∧ e.problem.isSome = true) ∧
      ∃ e ∈ t.edgesIn loc, e.src ≠ loc ∧ e.src ≠ request.src ∧ e.kind = .peer ∧
        e.problem = none ∧ (idOf e, loc) = key := by
  simp only [revisitedPeers]
  split <;> simp_all [List.any_eq_true, and_assoc]

theorem Ideal.peerDecision_success (w next : Work) (probe : Except Error Place.Result) :
    w.peerDecision probe = .ok next ↔
      ∃ result, probe = .ok result ∧ {w with warnings := w.warnings ++ result.warnings} = next := by
  cases probe <;> simp [Work.peerDecision, Except.mapError, bind, Except.bind, pure, Except.pure]

theorem Ideal.peerDecision_rejected (w : Work) (probe : Except Error Place.Result) (err : Rejection) :
    w.peerDecision probe = .error err ↔
      ∃ failure, probe = .error failure ∧ w.reject failure = err := by
  cases probe <;> simp [Work.peerDecision, Except.mapError, bind, Except.bind, pure, Except.pure]

theorem Ideal.requeued (w : Work) (loc : String) :
    loc ∉ (w.enqueue loc true).seen ∧ loc ∈ (w.enqueue loc true).pending := by
  simp [Work.enqueue]
  split <;> simp_all

/-- Include the empty queue and the second pass through deferred links.
    Compare the selected node, remaining locations and both visit lists. -/
theorem Ideal.next_order (w : Work) (follow : Bool) :
    let usable := fun (work : Work) => (work.pending.filter (!work.seen.contains ·)).filterMap work.tree.node?
    let first := usable w
    let active := if first.isEmpty then w.resolveLinks follow else w
    let nodes := if first.isEmpty then usable active else first
    (w.next? follow).map (fun (n, rest) => (n, rest.pending, rest.seen, rest.links)) =
      match nodes.mergeSort (before active.tree) with
      | [] => none
      | n :: tail => some (n, tail.map Node.location, active.seen.insert n.location, active.links) := by
  simp only [Work.next?, orderCached_eq]
  split <;> split <;> first | rfl | grind

theorem Ideal.inheritedProblem_iff (w : Work) (s : Settings) (failures : Locations) (n : Node) :
    inheritedProblem w s failures n = true ↔
      n.location ∉ w.seen ∧ (s.follow = true ∨ "" ∈ n.search) ∧
      ∃ e ∈ w.tree.edgesOut n.location, e.problem ≠ none ∧
        idOf e ∉ w.conflicts ∧ problem w.tree s failures e = true := by
  simp [inheritedProblem, Option.isSome_iff_ne_none, and_assoc]

theorem Ideal.ordinary_first (w : Work) (s : Settings) (next : Node × Work)
    (ordinary : w.next? s.follow = some next) : w.nextStep s = .ok (some next) := by
  simp [Work.nextStep, ordinary, pure, Except.pure]

theorem Ideal.no_inherited_work (w : Work) (s : Settings)
    (unchanged : s.loaded = false ∨ w.changed = false) :
    w.nextStep s = .ok (w.next? s.follow) := by
  cases h : w.next? s.follow <;> rcases unchanged with disabled | disabled <;>
    simp [Work.nextStep, h, disabled, pure, Except.pure]

theorem Ideal.initialFlags_iff (w : Work) (s : Settings) (values : Graph.Map Flags) :
    initialFlags w s = some values ↔
      s.loaded = true ∧ w.changed = false ∧ s.transplanted = some values := by
  by_cases h : s.loaded = true <;> by_cases hm : w.changed = true <;>
    simp [initialFlags, h, hm]

/-- Once a request modified the tree, even the final pruning and error
    paths are independent of all inherited flags in the settings. -/
theorem Ideal.mutation_resets (w : Work) (s : Settings) (changed : w.changed = true) :
    finishTree w s = finishTree w {s with transplanted := none} := by
  simp only [finishTree, initialFlags, needsPrune, changed, Bool.not_true, Bool.and_false,
    Bool.false_eq_true, ↓reduceIte]

theorem Ideal.deferred_prune (tree : Tree) (deferred : Locations) (node : Node) :
    pruneCandidate tree false deferred node = true ↔ node.parent.isSome = true ∧
      (tree.flagsAt node.location).extraneous = true ∧ node.location ∈ deferred := by
  simp [pruneCandidate,and_assoc]

theorem Ideal.Prune.previous_iff (tree candidate : Tree) (conflicts : List EdgeId)
    (e : Edge) (dest : String) :
    previous? tree candidate conflicts e = some dest ↔
    e.kind = .peerOptional ∧ e.dest ≠ none ∧ e.problem = some .invalid ∧ idOf e ∉ conflicts ∧
    ∃ old, edge? tree e.src e.name = some old ∧ old.toDependency = e.toDependency ∧
      old.problem = none ∧ old.dest = some dest ∧ dest ∉ candidate.nodes ∧
      ∃ node, tree.node? dest = some node ∧ node.error = none ∧ satisfies tree node old = true := by
  simp [previous?, exposed, guard, Option.bind_eq_some_iff, Option.isSome_iff_ne_none, and_assoc]
  intro _ _ _ _
  constructor
  · rintro ⟨old, a, b, c, _, d, h, node, j, k, v, rfl⟩
    exact ⟨old, a, b, c, d, h, node, j, k, v⟩
  · rintro ⟨old, a, b, c, d, h, node, j, k, v⟩
    exact ⟨old, a, b, c, dest, d, h, node, j, k, v, rfl⟩

theorem Ideal.Prune.remaining_iff (restored : Locations) (unused : List String) (loc : String) :
    loc ∈ remaining restored unused ↔ loc ∈ unused ∧ loc ∉ restored := by
  simp [remaining]

theorem Ideal.Prune.keeps_providers (tree candidate : Tree) (roots unused : List String)
    (restored : Locations) (ok : support tree candidate roots = .ok restored)
    (loc : String) (found : loc ∈ roots) :
    loc ∉ remaining restored unused ∧
      (loc ∈ unused → (remaining restored unused).length < unused.length) := by
  unfold support at ok
  have kept := Api.ArbOptional.keeps_visited _ _ _ _ ok loc
    ((Api.ArbOptional.queue_batch _ _ _).mpr (.inr found))
  refine ⟨by simp [remaining_iff, kept], fun dropped => ?_⟩
  apply List.length_filter_lt_length_iff_exists.mpr
  exact ⟨loc, dropped, by simpa using kept⟩

theorem Ideal.finished_scope (work : Work) (s : Settings) (result : Result)
    (ok : finish work s = .ok result) :
    result.checked.scope.settings = s ∧ result.checked.scope.conflicts = work.conflicts ∧
    finishTree work s = .ok result.tree ∧
    ∃ report, checkPackages result.tree s work.failures = .ok report ∧ report.inert = result.inert := by
  unfold finish at ok
  cases h : finishTree work s with
  | error e => simp [h, Except.mapError, bind, Except.bind] at ok
  | ok tree =>
    cases he : checkPackages tree s work.failures with
    | error e => simp [h, he, Except.mapError, bind, Except.bind] at ok
    | ok report =>
      cases v : Verify.check ⟨tree,s,report.inert,work.conflicts⟩ with
      | error e => simp [h, he, v, Except.mapError, bind, Except.bind] at ok
      | ok c =>
        simp [h, he, v, Except.mapError, bind, Except.bind, pure, Except.pure] at ok
        subst result
        simp [Result.tree, Result.inert, Verify.checked_scope _ _ v, he]

/-- This applies to every returned ideal tree, for any manifest provider.
    Exemptions are those recorded in the same verified result. -/
theorem Ideal.Result.resolved (r : Result) (n : Node) (d : Dependency) (node : n ∈ r.tree.all)
    (declared : d ∈ n.deps) (active : r.checked.scope.exemption ⟨n,d⟩ = none) :
    ∃ e child, edge? r.tree n.location d.name = some e ∧
      resolve? r.tree n.location d.name = some child ∧ e.toDependency = d ∧ e.src = n.location ∧
      e.dest = some child.location ∧ e.problem = none ∧ child.error = none ∧
      child.location ∉ r.inert ∧ satisfies r.tree child e = true :=
  Verify.resolved r.checked n d node declared active

/-- Failure after both the structural and package checks is determined
    by the first failing active declaration, in tree/declaration order. -/
theorem Ideal.finish_invalid_iff (w : Work) (s : Settings) (r : Verify.Request) :
    finish w s = .error (.invalid r) ↔
      ∃ t : Tree, finishTree w s = .ok t ∧
        ∃ report, checkPackages t s w.failures = .ok report ∧
          (Verify.Scope.mk t s report.inert w.conflicts).violations.head? = some r := by
  unfold finish
  cases finishTree w s with
  | error e => simp [Except.mapError,bind,Except.bind]
  | ok t =>
    cases hp : checkPackages t s w.failures with
    | error e => simp [hp,Except.mapError,bind,Except.bind]
    | ok report =>
      cases hv : Verify.check ⟨t,s,report.inert,w.conflicts⟩ with
      | error e => simp [hp,← Verify.reject_iff,hv,Except.mapError,bind,Except.bind]
      | ok c => simp [hp,← Verify.reject_iff,hv,Except.mapError,bind,Except.bind,pure,Except.pure]

theorem Ideal.finish_rejected (w : Work) (s : Settings) (r : Verify.Request)
    (failure : finish w s = .error (.invalid r)) :
    ∃ t : Tree, finishTree w s = .ok t ∧
      ∃ report, checkPackages t s w.failures = .ok report ∧
        let scope := Verify.Scope.mk t s report.inert w.conflicts
        r ∈ scope.requests ∧ scope.exemption r = none ∧ scope.valid r = false := by
  obtain ⟨t,h,report,hp,bad⟩ := (finish_invalid_iff w s r).mp failure
  exact ⟨t,h,report,hp,Verify.rejected _ r ((Verify.reject_iff _ _).mpr bad)⟩

end Vnpm.Resolver
