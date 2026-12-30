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

open ScriptIdentity Graph

private def diagnostic (entry : Node × Subject) : Option String :=
  if (nameKey entry.2).isSome then none else some (skipped entry.1)

private theorem collect_tail (nodes : List (Node × Subject)) (b : Buckets) (ws : List String) :
    nodes.foldl collect (b,ws) =
      ((nodes.foldl collect (b,[])).1, (nodes.filterMap diagnostic).reverse ++ ws) := by
  induction nodes generalizing b ws with
  | nil => simp
  | cons a xs ih =>
    cases h : nameKey a.2 with
    | none =>
      simp only [List.foldl_cons, collect, h, List.filterMap_cons, diagnostic]
      rw [ih b (skipped a.1 :: ws), ih b [skipped a.1]]
      simp
    | some name =>
      simp only [List.foldl_cons, collect, h, List.filterMap_cons, diagnostic]
      simpa using ih (b.add name a.2) ws

theorem group_warnings (nodes : List (Node × Subject)) :
    (group nodes).2 = nodes.filterMap fun entry =>
      if (nameKey entry.2).isSome then none else some (skipped entry.1) := by
  unfold group
  rw [collect_tail]
  simp
  rfl

theorem group_unidentified (before after : List (Node × Subject)) (n : Node) (s : Subject)
    (unknown : nameKey s = none) :
    group (before ++ (n,s) :: after) =
      ((group (before ++ after)).1, (group before).2 ++ skipped n :: (group after).2) := by
  apply Prod.ext
  · simp only [group, List.foldl_append, List.foldl_cons, collect, unknown]
    rw [collect_tail after, collect_tail after (before.foldl collect ({}, [])).1
      (before.foldl collect ({}, [])).2]
  · simp [group_warnings, unknown]

theorem update_unidentified (before after : List (Node × Subject)) (n : Node) (s : Subject)
    (unknown : nameKey s = none) (entries : Json.Fields) (grant pin : Bool) :
    update (group (before ++ (n,s) :: after)).1 entries grant pin =
      update (group (before ++ after)).1 entries grant pin := by
  rw [group_unidentified before after n s unknown]

theorem group_unidentified_only (nodes : List (Node × Subject))
    (unidentified : ∀ entry ∈ nodes, nameKey entry.2 = none) :
    (group nodes).1 = [] := by
  induction nodes with
  | nil =>
    have empty : (Json.object []).fields = [] := by
      apply List.eq_nil_iff_forall_not_mem.mpr
      intro p hp
      exact List.not_mem_nil (Json.object_member hp)
    simp [group, Buckets.groups, empty]
  | cons a xs ih =>
    have h := group_unidentified [] xs a.1 a.2 (unidentified a (by simp))
    change group (a :: xs) = _ at h
    rw [h]
    exact ih fun x mem => unidentified x (List.mem_cons_of_mem a mem)

end Vnpm.Lifecycle.Approval
