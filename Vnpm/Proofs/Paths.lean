import Vnpm.Config.Paths

namespace Vnpm.Config

theorem explicit_wins (cwd dir : String) (markers : List Marker) :
    localBase cwd (some dir) markers = dir := by
  simp [localBase]

theorem nearest_project (cwd : String) (near far : List Marker) (root : Marker)
    (empty : ∀ m ∈ near, m.packageFile = false ∧ m.modulesDir = false)
    (found : root.packageFile = true ∨ root.modulesDir = true) :
    localBase cwd none (near ++ root :: far) = root.path := by
  have missing : near.find? Marker.isProject = none := by
    apply List.find?_eq_none.mpr
    intro m hm
    simp [Marker.isProject, (empty m hm).1, (empty m hm).2]
  have here : root.isProject = true := by simp [Marker.isProject, found]
  simp [localBase, List.find?_append, missing, here]

theorem fallback_cwd (cwd : String) (markers : List Marker)
    (empty : ∀ m ∈ markers, m.packageFile = false ∧ m.modulesDir = false) :
    localBase cwd none markers = cwd := by
  have missing : markers.find? Marker.isProject = none := by
    apply List.find?_eq_none.mpr
    intro m hm
    simp [Marker.isProject, (empty m hm).1, (empty m hm).2]
  simp [localBase, missing]

end Vnpm.Config
