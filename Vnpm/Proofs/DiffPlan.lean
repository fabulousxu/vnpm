import Vnpm.Diff.Plan

namespace Vnpm.Diff

theorem installed_match (p : Project) (name : String) (node : Graph.Node)
    (found : installed p name = some node) :
    node.name = name ∧ node.version ≠ "" ∧ ∃ t, p.tree = some t ∧ node ∈ t.all := by
  cases ht : p.tree with
  | none => simp [installed, ht] at found
  | some tree =>
    cases hn : tree.all.find? (·.name == name) with
    | none => simp [installed, ht, hn] at found
    | some n =>
      by_cases hv : n.version = ""
      · simp [installed, ht, hn, hv, guard, Option.bind_eq_some_iff] at found
      simp [installed, ht, hn, hv, guard] at found
      subst node
      have equal := List.find?_some hn
      exact ⟨beq_iff_eq.mp equal, hv, tree, rfl, List.mem_of_find?_eq_some hn⟩

theorem explicit_unchanged (p : Project) (arg : String) (spec : Package.Spec.Result)
    (parsed : Package.Spec.parse p.ctx arg = .ok spec) (explicit : spec.request.rawSpec ≠ "*") :
    locate p arg = .ok arg := by
  simp [locate, parsed, explicit, bind, Except.bind, pure, Except.pure]

theorem default_comparison (p : Project) (resolved : Plan) (ok : plan p [] = .ok resolved) :
    p.name ≠ "" ∧ resolved = .direct (p.name ++ "@" ++ p.tag) ("file:" ++ p.dir) := by
  simp [plan] at ok
  split at ok
  · contradiction
  · cases ok
    simp_all [Project.here]

theorem two_versions (p : Project) (a b : String) (versionA : (SemVer.Range.parse a).isSome = true)
    (versionB : (SemVer.Range.parse b).isSome = true) (present : p.name ≠ "") :
    qualify p a b = .ok (p.name ++ "@" ++ a, p.name ++ "@" ++ b) := by
  simp [qualify, versionA, versionB, present, pure, Except.pure]

end Vnpm.Diff
