import Vnpm.Proofs.Json
import Vnpm.Lifecycle.Approval

namespace Vnpm.Lifecycle.Approval

theorem denied (g : Group) (entries : Json.Fields) :
    (deny g entries).entries.lookup g.name = some (.bool false) := by
  simp [deny,put,Json.lookup_put]

theorem existing_denial (g : Group) (entries : Json.Fields) (pin : Bool)
    {k : String} (h : denial g entries = some k) :
    (approve g entries pin).entries = entries ∧ (approve g entries pin).changes = [] ∧
      (approve g entries pin).warning = some (denyWarning g k) := by
  simp [approve,h]

theorem no_pin (g : Group) (entries : Json.Fields) (h : denial g entries = none) :
    (approve g entries false).entries.lookup g.name = some (.bool true) := by
  simp [approve,h,put,Json.lookup_put]

theorem incomplete (g : Group) (entries : Json.Fields) (h : denial g entries = none)
    (missing : ∃ s ∈ g.members, versionedKey s = none) :
    (approve g entries true).entries.lookup g.name = some (.bool true) := by
  simp [approve,h,missing]
  split <;> simp [put,Json.lookup_put]

end Vnpm.Lifecycle.Approval
