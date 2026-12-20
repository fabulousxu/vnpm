import Vnpm.Resolver.Ideal
import Vnpm.Proofs.Verify

namespace Vnpm.Resolver

open Graph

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

theorem Ideal.requeued (w : Work) (loc : String) :
    loc ∉ (w.enqueue loc true).seen ∧ loc ∈ (w.enqueue loc true).pending := by
  simp [Work.enqueue]
  split <;> simp_all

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

end Vnpm.Resolver
