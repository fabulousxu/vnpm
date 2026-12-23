import Vnpm.Api.ArbReifySweep
import Vnpm.Proofs.ApiArbReifyLink

namespace Vnpm.Api.ArbReifySweep
open Install Isolated ArbDecision

theorem wire_mode (read : String → Bool) :
    follow read (rules.get "mode") = .str (
      if read "write" && read "install" then
        if read "linked" then "linked" else
          if read "full" && read "enabled" then "stale" else "skip"
      else "skip") := by
  change follow read (mode.encode id Json.str) = _
  rw [ArbEdge.follow_correct mode id Json.str read (by intro; rfl)]
  change Json.str (mode.run read) = _
  simp [mode,ArbNodeFlags.requireAll_run,Tree.run]

theorem dry_run (read : String → Bool) (dry : read "write" = false) :
    mode.trace read = ["write"] ∧ follow read (rules.get "mode") = .str "skip" := by
  simp [mode,wire_mode,requireAll,Tree.trace,dry]

theorem lock_only (read : String → Bool) (lock : read "install" = false) :
    follow read (rules.get "mode") = .str "skip" := by simp [wire_mode,lock]

theorem stale_iff (read : String → Bool) :
    follow read (rules.get "mode") = .str "stale" ↔
      read "write" = true ∧ read "install" = true ∧ read "linked" = false ∧
      read "full" = true ∧ read "enabled" = true := by
  rw [wire_mode]
  split <;> simp_all
  split <;> simp_all

theorem wire_role (read : String → Bool) :
    follow read (rules.get "role") = .str (
      if read "store" then "key" else if read "link" && read "implicit" then "ignore" else "entry") := by
  change follow read (role.encode id Json.str) = _
  rw [ArbEdge.follow_correct role id Json.str read (by intro; rfl)]
  change Json.str (role.run read) = _
  simp [role,Tree.run,ArbNodeFlags.requireAll_run]

theorem scoped_key (scope name : String) (rest : List String) (h : scope.startsWith "@" = true) :
    scopedName (scope :: name :: rest) = some (scope ++ "/" ++ name) := by
  simp [scopedName,h]

theorem filtered (discovered requested : List String) (dir : String) :
    dir ∈ directories true discovered requested ↔ dir ∈ requested := by
  simp [directories,List.mem_eraseDups]

theorem unfiltered (discovered requested : List String) (dir : String) :
    dir ∈ directories false discovered requested ↔ dir ∈ discovered ∨ dir ∈ requested := by
  simp [directories,List.mem_eraseDups]

theorem member_key (valid : Graph.Locations) (names : List String) (name : String) :
    name ∈ keys valid names ↔ name ∈ names ∧ part name = true ∧ name ∉ valid := by
  simp [keys]

theorem bin_iff (valid : Graph.Locations) (rows : List (String × Bool)) (name : String) :
    name ∈ bins valid rows ↔ ∃ present, (name,present) ∈ rows ∧
      ArbReifyContents.bin name = true ∧ (binBase name ∉ valid ∨ present = false) := by
  simp [bins,staleBin,List.mem_map]

theorem entry_iff (root dir name : String) (valid : Graph.Locations) (rows : List Observation) :
    name ∈ entries root dir valid rows ↔ ∃ file, (name,file) ∈ rows ∧
      part name = true ∧ orphan root (root ++ "/" ++ dir ++ "/" ++ name) valid name file = true := by
  simp [entries,List.mem_map]

theorem keep_installed (root dir name : String) (valid : Graph.Locations)
    (rows : List Observation) (installed : name ∈ valid) : name ∉ entries root dir valid rows := by
  simp [entry_iff,orphan,installed]

theorem outside_link (root dir name target : String) (valid : Graph.Locations)
    (external : (Config.Path.absolute (Config.Path.parent (root ++ "/" ++ dir ++ "/" ++ name))
      target).startsWith (root ++ "/") = false) :
    name ∉ entries root dir valid [(name,.link target)] := by
  simp [entry_iff,orphan,external]

theorem unrelated_dir (root dir name : String) (valid : Graph.Locations) :
    name ∉ entries root dir valid [(name,.directory false)] := by
  simp [entry_iff,orphan]

theorem safe_key (names : List String) (valid : Graph.Locations) (name partName : String)
    (removed : name ∈ keys valid names) (mem : partName ∈ name.splitOn "/") :
    partName ≠ ".." ∧ partName ≠ "" ∧ partName.toLower ≠ ".git" := by
  have ok := ((member_key ..).mp removed).2.1
  exact BinLinks.safe_component _ _ (Bool.and_eq_true _ _ |>.mp ok).1 mem

end Vnpm.Api.ArbReifySweep
