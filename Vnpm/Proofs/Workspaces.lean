import Vnpm.Config.Workspaces

namespace Vnpm.Workspaces

theorem validate_unique {members result : List Member} (h : validate members = .ok result) :
    result = members ∧ (result.map Member.name).Nodup := by
  unfold validate at h
  split at h
  · rename_i unique
    cases h
    exact ⟨rfl, unique⟩
  · contradiction

theorem order_sound {patterns : Patterns} {paths : List String} {path : String}
    (h : path ∈ patterns.order paths) :
    path ∈ paths ∧ patterns.includes path := by
  obtain ⟨_, _, included⟩ := List.mem_flatMap.mp (List.mem_eraseDups.mp h)
  exact List.mem_filter.mp (List.mem_mergeSort.mp (List.mem_filter.mp included).1)

theorem promote_iff {localDir root : String} {members : List Member} :
    promote localDir root members = some root ↔ ∃ m ∈ members, m.path = localDir := by
  simp [promote]

theorem explicit_prefix_disables {cfg : Config.Layers} {value : Config.Value}
    (h : cfg.read .cli "prefix" = some value) : enabled cfg = false := by
  simp [enabled, h]

end Vnpm.Workspaces
