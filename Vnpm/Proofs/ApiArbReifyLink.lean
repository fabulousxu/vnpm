import Vnpm.Api.ArbReifyLink
import Vnpm.Proofs.ApiArbReifyPath
import Vnpm.Proofs.ApiArbRebuildScope

namespace Vnpm.Api.ArbReifyLink
open ArbDecision Install

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "force" || read "seen") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem wire_edge (read : String → Bool) :
    follow read (rules.get "edge") =
      .bool (read "root" && read "override") := by
  change follow read (edge.encode id Json.bool) = _
  simp [edge,ArbNodeFlags.wire_any]

theorem wire_save (read : String → Bool) :
    follow read (rules.get "save") =
      .bool (read "strict" && read "enabled" && read "policy" && read "fresh") := by
  change follow read (save.encode id Json.bool) = _
  simp [save,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_overridden (read : String → Bool) :
    follow read (rules.get "overridden") =
      .bool (read "edge" || (read "root" && read "target" && read "entry" && read "named")) := by
  change follow read (overridden.encode id Json.bool) = _
  simp [overridden,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_valid (read : String → Bool) :
    follow read (rules.get "valid") = .bool (!read "exists" || read "directory") := by
  change follow read (valid.encode id Json.bool) = _
  cases e : read "exists" <;> cases d : read "directory" <;>
    simp [valid,Tree.encode,follow,e,d]

theorem rebuild_policy (read : String → Bool) :
    follow read (rules.get "save") = .bool true ↔
      follow read (ArbRebuildScope.rules.get "strict") = .bool true ∧ read "fresh" = true := by
  simp [wire_save,ArbRebuildScope.wire_strict,and_assoc]

theorem wire_route (read : String → Bool) :
    follow read (rules.get "route") = .str (if read "local" && read "overridden" then
      if read "file" then "override" else "stored" else "relative") := by
  change follow read (route.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (route.run read) = _
  simp [route,Tree.run,ArbNodeFlags.requireAll_run]

theorem skip_nonlocal (read : String → Bool) (nonlocal : read "local" = false) :
    route.trace read = ["local"] ∧ follow read (rules.get "route") = .str "relative" := by
  simp [route,Tree.trace,requireAll,wire_route,nonlocal]

theorem root_short (read : String → Bool) (given : read "edge") :
    overridden.trace read = ["edge"] ∧ follow read (rules.get "overridden") = .bool true := by
  simp [overridden,Tree.trace,anyOf,alternatives,requireAll,wire_overridden,given]

theorem override_cli (t : Graph.Tree) (n root : Graph.Node) (value : String.Slice)
    (found : t.node? "" = some root)
    (file : ((root.pkg.get "overrides").text n.name).dropPrefix? "file:" = some value) :
    plan (.arr [.str "override",.str (Config.Path.parent n.path),.str t.opts.root,.str value.toString]) =
      .ok (.str (Materialize.linkTarget t n)) := by
  simp [plan,Materialize.linkTarget,found,file]

theorem slot_component (path part : String) (ok : slot path = true)
    (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  simp only [slot,Bool.and_eq_true] at ok
  exact ArbReifyPath.components path part ok.1 mem

theorem container (path : String) (ok : plan (.arr [.str "modules",.str path]) = .ok .null) :
    (path.splitOn "/").getLast? = some "node_modules" := by
  simp [plan,modules] at ok
  exact ok.2

end Vnpm.Api.ArbReifyLink
