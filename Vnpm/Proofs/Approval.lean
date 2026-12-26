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

/-- The fallback used in a warning never inserts, removes or widens a
    grant, even with a matching denial or an explicit no-pin request. -/
theorem unidentified_unchanged (s : ScriptIdentity.Subject) (more : List ScriptIdentity.Subject)
    (entries : Json.Fields) (grant pin : Bool) (unknown : nameKey s = none) :
    (editPackage (s :: more) entries grant pin).entries = entries ∧
    (editPackage (s :: more) entries grant pin).changes = [] := by
  simp [editPackage,unknown]

theorem unidentified_warning (s : ScriptIdentity.Subject) (more : List ScriptIdentity.Subject)
    (entries : Json.Fields) (pin : Bool) (unknown : nameKey s = none) :
    (editPackage (s :: more) entries true pin).warning.isSome =
    (denial ⟨"this package",s,more⟩ entries).isSome := by
  simp [editPackage,unknown]

theorem identified_blocked (s : ScriptIdentity.Subject) (more : List ScriptIdentity.Subject)
    (entries : Json.Fields) (pin : Bool) {name k : String} (named : nameKey s = some name)
    (blocked : denial ⟨name,s,more⟩ entries = some k) :
    (editPackage (s :: more) entries true pin).entries = entries ∧
    (editPackage (s :: more) entries true pin).changes = [] := by
  have h := existing_denial ⟨name,s,more⟩ entries pin blocked
  simpa [editPackage,named] using And.intro h.1 h.2.1

end Vnpm.Lifecycle.Approval
