import Vnpm.Config.Edit
import Vnpm.Proofs.Json

namespace Vnpm.Config.Edit

theorem remove_absent {key : String} {keys : List String} (h : key ∈ keys)
    (entries : Json.Fields) : (remove entries keys).lookup key = none := by
  apply List.lookup_eq_none_iff.mpr
  intro pair hp
  have hn := (List.mem_filter.mp hp).2
  obtain ⟨k,v⟩ := pair
  simp at hn
  apply bne_iff_ne.mpr
  change key ≠ k
  exact fun eq => hn (eq ▸ h)

theorem assign_value (entries : Json.Fields) (key value : String) :
    (assign entries key value).lookup key = if value.isEmpty then none else some (.str value) := by
  unfold assign
  split
  · exact remove_absent (List.mem_singleton_self _) _
  · exact Json.lookup_put _ _ _

theorem setFields_valid {entries result : Json.Fields} {changes : List (String × String)}
    (h : setFields entries changes = .ok result) :
    ∀ p ∈ changes, keyError? p.1 = none := by
  unfold setFields at h
  split at h
  · contradiction
  · rename_i accepted
    exact List.findSome?_eq_none_iff.mp accepted

theorem user_permissions : Location.user.permissions.flags = 384 := by decide

end Vnpm.Config.Edit
