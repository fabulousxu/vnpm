import Vnpm.Resolver.Ideal
import Vnpm.Proofs.Verify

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
          if let some dep := reusable env g e then return ⟨e, g, dep⟩
        if let some dep := shortcut env src e then
          return ⟨e, {source := src, tree := env.tree}, dep⟩
        let base ← match reuse with
          | some g => if e.kind.isPeer then pure g else checked (start env src)
          | none => checked (start env src)
        let demand : Demand := {src, edge := e, required := e.kind != .peerOptional}
        let g ← expand env provider base demand limit
        return ⟨e, g, ← g.atName e.name⟩ : ExceptT Error m Proposal) := by
  cases reuse <;> cases h : e.kind <;>
    simp only [propose, seed_select, h, Kind.isPeer] <;> rfl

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

theorem Candidate.incomplete_registry (root name : String) (q : Request) (doc : Json)
    (registry : q.spec.registry = true) (bad : (Package.Normalize.common doc true).text "version" = "") :
    ((fromManifest root q name doc).error.map (·.code)) = some "EINCOMPLETEMANIFEST" := by
  simp [fromManifest, registry, bad, failureNode]

theorem Ideal.initial_pending (t : Tree) (settings : Settings) (w : Work)
    (ok : initial t settings = .ok w) :
    ∃ reached, dependencySet t [""] (fun _ => true) = .ok reached ∧
      ∀ loc, loc ∈ w.pending ↔ loc = "" ∨ loc ∈ settings.targets ∨
        (loc ∈ t.all.map Node.location ∧
          ((loc ∈ reached ∧ needsVisit t settings loc = true) ∨ requestedVisit t settings loc = true)) := by
  unfold initial at ok
  cases h : dependencySet t [""] (fun _ => true) with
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

theorem Ideal.transfer_work (w : Work) (m : Mutation.Move) (loc : String) :
    (loc ∈ (w.transfer m).pending ↔ ∃ old ∈ w.pending, m.location old = loc) ∧
    (loc ∈ (w.transfer m).links ↔ ∃ old ∈ w.links, m.location old = loc) ∧
    (loc ∈ (w.transfer m).failures ↔ ∃ old ∈ w.failures, m.location old = loc) ∧
    (loc ∈ (w.transfer m).seen ↔ ∃ old ∈ w.seen, m.location old = loc) := by
  simp [Work.transfer, Std.HashSet.mem_ofList]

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
