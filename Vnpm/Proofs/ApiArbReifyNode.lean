import Vnpm.Api.ArbReifyNode
import Vnpm.Proofs.ApiArbIsolatedGraph
import Vnpm.Proofs.ApiArbIdealBuild

namespace Vnpm.Api.ArbReifyNode
open ArbDecision

theorem wire_selection (read : String → Bool) :
    follow read (rules.get "select") = .str
      (if read "specified" then if read "resolved" then "resolved" else "damaged"
      else if read "name" && read "version" then "package" else "damaged") := by
  change follow read (selection.encode id Json.str) = _
  rw [ArbEdge.follow_correct selection id Json.str read (by intro; rfl)]
  change Json.str (selection.run read) = _
  simp [selection,Tree.run,ArbNodeFlags.requireAll_run]

theorem damaged_iff (read : String → Bool) :
    follow read (rules.get "select") = .str "damaged" ↔
      (read "specified" = true ∧ read "resolved" = false) ∨
        (read "specified" = false ∧ (read "name" = false ∨ read "version" = false)) := by
  rw [wire_selection]
  cases s : read "specified" <;> cases r : read "resolved" <;>
    cases n : read "name" <;> cases v : read "version" <;> simp

theorem explicit_source (read : String → Bool) (present : read "specified" = true) :
    selection.trace read = ["specified","resolved"] ∧
    follow read (rules.get "select") ≠ .str "package" := by
  cases h : read "resolved" <;> simp [selection,Tree.trace,present,wire_selection,h]

theorem no_name (read : String → Bool) (none : read "specified" = false)
    (missing : read "name" = false) :
    selection.trace read = ["specified","name"] ∧
    follow read (rules.get "select") = .str "damaged" := by
  simp [selection,requireAll,Tree.trace,none,missing,wire_selection]

theorem fallback_iff (read : String → Bool) :
    follow read (rules.get "select") = .str "package" ↔
      read "specified" = false ∧ read "name" = true ∧ read "version" = true := by
  rw [wire_selection]
  split <;> split <;> simp_all

theorem wire_root (read : String → Bool) :
    follow read (rules.get "root") =
      .bool (read "valid" && (read "root" || read "workspace")) :=
  ArbIsolatedGraph.wire_root_dep read

theorem invalid_edge (read : String → Bool) (bad : read "valid" = false) :
    ArbIsolatedGraph.rootDep.trace read = ["valid"] ∧
    follow read (rules.get "root") = .bool false := by
  simp [ArbIsolatedGraph.rootDep,requireAll,Tree.trace,wire_root,bad]

theorem wire_registry (read : String → Bool) :
    follow read (rules.get "registry") =
      .str (if read "registry" then "registry" else "original") :=
  ArbIdealBuild.wire_registry read

theorem registry_options (read : String → Bool) :
    (follow read (rules.get "registry") = .str "registry" ∧
      rules.get "allow" = .str "all" ∧ rules.get "keep" = .str "never") ↔
      read "registry" = true := by
  rw [wire_registry]
  have opt : rules.get "allow" = .str "all" ∧ rules.get "keep" = .str "never" := ⟨rfl,rfl⟩
  cases h : read "registry" <;> simp [opt]

theorem wire_directory (read : String → Bool) :
    follow read (rules.get "directory") = .bool (read "exists" && read "nonDirectory") := by
  change follow read (directory.encode id Json.bool) = _
  simp [directory,ArbNodeFlags.wire_any]

theorem absent_directory (read : String → Bool) (missing : read "exists" = false) :
    directory.trace read = ["exists"] ∧ follow read (rules.get "directory") = .bool false := by
  simp [directory,anyOf,alternatives,requireAll,Tree.trace,wire_directory,missing]

theorem named_spec (name value : String) :
    plan (.arr [.str "spec",.str name,.str value]) = .ok (.str (name ++ "@" ++ value)) := by
  simp [plan]

end Vnpm.Api.ArbReifyNode
