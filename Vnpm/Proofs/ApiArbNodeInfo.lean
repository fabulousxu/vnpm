import Vnpm.Api.ArbNodeInfo
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbNodeInfo
open ArbDecision

theorem graph_identifier (n : Graph.Node) :
    plan (.arr [.str "id",.bool n.isRoot,.bool (!n.packageName.isEmpty),.bool (n.name != n.packageName),
      .str n.name,.str n.packageName,.str (n.pkg.text "version")]) = .ok (.str n.pkgid) := by rfl

theorem project_no_alias (named different : Bool) (folder name version : String) :
    identifier true named different folder name version =
      (if named then name else folder) ++ "@" ++ version := by
  simp [identifier]

theorem child_alias (folder name version : String) :
    identifier false true true folder name version = folder ++ "@npm:" ++ name ++ "@" ++ version := by
  simp [identifier,String.append_assoc]
  rw [← String.append_assoc]
  rfl

theorem ordinary_location (name leaf parent ancestor : String) :
    container false name leaf parent ancestor = true ↔ leaf = name ∧ parent = "node_modules" := by
  simp [container]

theorem scoped_location (name leaf parent ancestor : String) :
    container true name leaf parent ancestor = true ↔
      parent ++ "/" ++ leaf = name ∧ ancestor = "node_modules" := by
  simp [container]

theorem nearest_child (read : String → Bool) (found : read "child" = true) :
    follow read (rules.get "lookup") = .str "child" ∧ lookup.trace read = ["child"] := by
  change follow read (lookup.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [lookup,Tree.run,Tree.trace,found]

theorem ascend_iff (read : String → Bool) :
    follow read (rules.get "lookup") = .str "up" ↔ read "child" = false ∧ read "parent" = true := by
  change follow read (lookup.encode id Json.str) = _ ↔ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases c : read "child" <;> cases p : read "parent" <;> simp [lookup,Tree.run,c,p]

theorem global_root_check (read : String → Bool) :
    follow read (rules.get "global") = .str "project" ↔ read "global" = true ∧ read "parent" = true := by
  change follow read (globalTop.encode id Json.str) = _ ↔ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases c : read "global" <;> cases p : read "parent" <;> simp [globalTop,Tree.run,c,p]

theorem invalid_path (name leaf parent ancestor : String) :
    plan (.arr [.str "container",.null,.str name,.str leaf,.str parent,.str ancestor]) =
      .error invalid := by rfl

end Vnpm.Api.ArbNodeInfo
