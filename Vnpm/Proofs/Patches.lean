import Vnpm.Runtime.Patches

namespace Vnpm.Resolver.Patches

theorem exact_first (rules : List Selector) (name version : String) (chosen : Selector)
    (hit : rules.find? (·.exact name version) = some chosen) :
    choose rules name version = .ok (some chosen) := by
  simp [choose, hit, pure, Except.pure]

theorem fallback (rules : List Selector) (name version : String)
    (noExact : rules.find? (·.exact name version) = none)
    (noRange : rules.filterMap (·.range? name version) = []) :
    choose rules name version = .ok (rules.find? (fun s => s.name == name && s.spec.isNone)) := by
  simp [choose, noExact, noRange, pure, Except.pure]

theorem valid_path (root path absolute : String) (ok : validate root path = .ok absolute) :
    absolute = Config.Path.absolute root path ∧
    Config.Path.relative root absolute ≠ "" ∧
    (Config.Path.relative root absolute).startsWith ".." = false ∧
    (Config.Path.relative root absolute).startsWith "/" = false ∧ absolute.contains '\x00' = false := by
  unfold validate at ok
  dsimp only at ok
  split at ok
  · rename_i h
    cases ok
    simp [internal, and_assoc] at h
    simpa using h
  · contradiction

theorem rejects_unused (plan : Plan) (unused : List Selector) (rm : List String)
    (s : Selector) (unclaimed : s ∈ unused) (retained : s.name ∉ rm) :
    finish plan unused rm false =
      .error (unusedError (unused.partition (fun s => rm.contains s.name)).2) := by
  simp [finish]
  exact ⟨s, unclaimed, retained⟩

theorem removed_only (before after : Plan) (unused : List Selector) (rm : List String)
    (allow : Bool) (ok : finish before unused rm allow = .ok after)
    (s : Selector) (drop : s ∈ after.dropped) :
    s ∈ unused ∧ s.name ∈ rm := by
  unfold finish at ok
  dsimp only at ok
  split at ok
  · contradiction
  cases ok
  simp [List.partition_eq_filter_filter] at drop
  exact drop

end Vnpm.Resolver.Patches
