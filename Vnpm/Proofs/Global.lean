import Vnpm.Runtime.Global

namespace Vnpm.Runtime.Global

open Resolver Graph

theorem valid_change (c : Requests.Change) (h : validate c = .ok ()) :
    c.workspaces = [] ∧ c.mutates = true := by
  unfold validate at h
  split at h
  · contradiction
  split at h
  · contradiction
  · simp_all

theorem named_selection (c : Requests.Change) (name : String)
    (named : c.updateAll = false) (chosen : selected c name = true) :
    name ∈ c.update ∧ ∀ part ∈ name.splitOn "/", part.startsWith "." = false := by
  simpa [selected, named] using chosen

theorem hidden_ignored (c : Requests.Change) (name part : String)
    (member : part ∈ name.splitOn "/") (hidden : part.startsWith "." = true) :
    selected c name = false := by
  have hit : (name.splitOn "/").any (·.startsWith ".") = true :=
    List.any_eq_true.mpr ⟨part, member, hidden⟩
  simp [selected, hit]

theorem explicit_named (t : Tree) (c : Requests.Change) (edge : EdgeId)
    (h : edge ∈ explicit t c) :
    t.opts.global = true ∧ ∃ e ∈ t.edgesOut "", e.name ∈ c.update ∧ idOf e = edge := by
  obtain ⟨e, mem, he⟩ := List.mem_filterMap.mp h
  split at he
  · rename_i flag
    simp at flag he
    exact ⟨flag.1, e, mem, flag.2, he⟩
  · contradiction

end Vnpm.Runtime.Global
