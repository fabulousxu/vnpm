import Vnpm.Cache.Search

namespace Vnpm.Cache.Search

theorem matching_iff (q : Filter) (keys downloads : List String) (key : String) :
    key ∈ matching q keys downloads ↔ key ∈ keys ∧
      (packument q key = true ∨ archive q key = true ∨ key ∈ downloads) := by
  simp [matching, or_assoc]

theorem exact_key (keys : List String) (abbr : String) (h : abbr ∈ keys) :
    expandKey keys abbr = some abbr := by
  simp [expandKey, h]

theorem expansion_member (keys : List String) (abbr full : String)
    (h : expandKey keys abbr = some full) : full ∈ keys := by
  unfold expandKey at h
  split at h
  · simp_all
  split at h
  · contradiction
  split at h
  next k he =>
    have hm : k ∈ keys.filter (·.startsWith abbr) := by rw [he]; simp
    cases Option.some.inj h
    exact (List.mem_filter.mp hm).1
  next => contradiction

end Vnpm.Cache.Search
