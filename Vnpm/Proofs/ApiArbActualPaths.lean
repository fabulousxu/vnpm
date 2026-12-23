import Vnpm.Api.ArbActualPaths
import Vnpm.Proofs.Ancestors

namespace Vnpm.Api.ArbActualPaths
open Config Graph

theorem all_names (entries : List String) :
    names false entries = entries.map (·.replace "\\" "/") := by
  simp [names]

theorem direct_sublist (entries : List String) :
    (names true entries).Sublist (names false entries) := by
  rw [all_names]
  exact List.filter_sublist

theorem direct_iff (entries : List String) (name : String) :
    name ∈ names true entries ↔
      (∃ raw ∈ entries, raw.replace "\\" "/" = name) ∧ visible name = true := by
  simp [names]

theorem hidden_absent (entries : List String) (name : String) (dot : name.startsWith "." = true) :
    name ∉ names true entries := by
  simp [direct_iff,visible,dot]

theorem retired_absent (entries : List String) (name scope child : String) (rest : List String)
    (parts : name.splitOn "/" = scope :: child :: rest)
    (atSign : scope.startsWith "@" = true) (full : scope.length > 1)
    (dot : child.startsWith "." = true) : name ∉ names true entries := by
  simp [direct_iff,visible,parts,atSign,full,dot]

theorem search_order (path : String) (h : path ≠ "/") (top : String) :
    (parents (some top) path).IsPrefix (parents none path) := by
  simp [parents,h,Ancestors.directories]
  exact List.takeWhile_prefix _

theorem nearest (top path found : String) (h : path ≠ "/") (present : String → Bool) :
    (parents (some top) path).find? present = some found ↔ present found = true ∧
      ∃ before after, Ancestors.directories top path = before ++ found :: after ∧
        ∀ p ∈ before, present p = false := by
  simpa [parents,h,Ancestors.first] using Ancestors.nearest present top path found

theorem in_bound (top path dir : String) (h : path ≠ "/")
    (mem : dir ∈ parents (some top) path) :
    Ancestors.within (((Path.ancestors path).find? (Path.ancestors top).contains).getD "/") dir := by
  simp [parents,h,Ancestors.directories] at mem
  exact List.all_eq_true.mp List.all_takeWhile _ mem

theorem stop_backslash (common p : String) (sub : common ≠ "/") (ne : p ≠ common)
    (up : p.startsWith (common ++ "/..\\") = true) :
    Ancestors.within common p = false := by
  simp [Ancestors.within,sub,ne,up]

theorem unbounded_root (dir : String) : Ancestors.within "/" dir = true := by
  simp [Ancestors.within]

theorem root_path (root : Option String) : parents root "/" = ["/"] := by
  simp [parents]

end Vnpm.Api.ArbActualPaths
