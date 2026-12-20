import Vnpm.Patch.Registration

namespace Vnpm.Patch.Registration

open Resolver.Patches Selection

theorem marker_scope (rules : List Selector) (r : Release) (path : String) (m : Json) (s : Selector)
    (removed : s ∈ (commit rules r path m).removed) :
    s.key ≠ r.key ∧ s.name = r.name ∧ (m.get "removeKey").string? = some s.key := by
  simp [commit,split,retireOnCommit] at removed
  grind

theorem keep_used (rules : List Selector) (s : Selector) (versions : List String) (v : String)
    (range : exact s = false) (installed : v ∈ versions)
    (winner : choose rules s.name v = .ok (some s)) :
    unused rules s (some versions) = false := by
  simp only [unused,range,Bool.false_or,Option.any_some]
  apply Bool.eq_false_iff.mpr
  intro all
  have no := List.all_eq_true.mp all v installed
  simp [winner] at no

theorem keep_if_unknown (rules : List Selector) (s : Selector) (range : exact s = false) :
    unused rules s none = false := by simp [unused,range]

end Vnpm.Patch.Registration
