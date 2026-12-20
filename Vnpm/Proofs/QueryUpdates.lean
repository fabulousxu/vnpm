import Vnpm.Graph.Query.Outdated

namespace Vnpm.Graph.Query.Updates

theorem newer_iff (current : SemVer.Version) (rs : List Release) (r : Release) :
    r ∈ newer current rs ↔ r ∈ rs ∧ SemVer.cmp r.version current = .gt := by
  simp [newer]

theorem edge_iff (spec : String) (inside : Bool) (rs : List Release) (r : Release) :
    r ∈ matching spec inside rs ↔
      r ∈ rs ∧ (SemVer.Range.parse spec).any (·.test r.version) = inside := by
  simp [matching]

theorem partition (spec : String) (rs : List Release) (r : Release) :
    (r ∈ matching spec true rs ∨ r ∈ matching spec false rs) ↔ r ∈ rs := by
  rw [edge_iff, edge_iff]
  cases (SemVer.Range.parse spec).any (·.test r.version) <;> simp

theorem disjoint (spec : String) (rs : List Release) (r : Release)
    (hin : r ∈ matching spec true rs) : r ∉ matching spec false rs := by
  rw [edge_iff] at hin
  simp [edge_iff, hin.2]

theorem within_cutoff (times : Json) (cutoff : Int) (key : String)
    (ht : Package.Update.truthy times = true) (h : eligible times (some cutoff) key = true) :
    ∃ ms, Registry.ReleaseTime.millis (times.text key) = some ms ∧ ms ≤ cutoff := by
  simp [eligible, ht] at h
  cases he : Registry.ReleaseTime.millis (times.text key) with
  | none => simp [he] at h
  | some ms => exact ⟨ms, rfl, by simpa [he] using h⟩

end Vnpm.Graph.Query.Updates
