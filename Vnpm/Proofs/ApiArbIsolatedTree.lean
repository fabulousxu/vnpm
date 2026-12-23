import Vnpm.Api.ArbIsolatedTree
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.Isolated

namespace Vnpm.Api.ArbIsolatedTree
open ArbDecision Install.Isolated

theorem wire_bundle (read : String → Bool) :
    follow read (rules.get "bundle") =
      .bool (read "target" && read "listed") := by
  change follow read (bundle.encode id Json.bool) = _
  simp [bundle,ArbNodeFlags.wire_any]

theorem wire_copy (read : String → Bool) :
    follow read (rules.get "copyParent") =
      .bool (read "dependency" && read "ordinary") := by
  change follow read (copyParent.encode id Json.bool) = _
  simp [copyParent,ArbNodeFlags.wire_any]

theorem absent_short (read : String → Bool) (h : read "target" = false) :
    bundle.trace read = ["target"] ∧ follow read (rules.get "bundle") = .bool false := by
  simp [bundle,anyOf,alternatives,requireAll,Tree.trace,h,wire_bundle]

theorem wire_owner (read : String → Bool) :
    follow read (rules.get "owner") =
      .str (if read "external" then "store" else if read "project" then "root" else "workspace") := by
  change follow read (owner.encode id Json.str) = _
  rw [ArbEdge.follow_correct owner id Json.str read (by intro; rfl)]
  change Json.str (owner.run read) = _
  cases h : read "external" <;> simp [owner,Tree.run,h]

theorem external_short (read : String → Bool) (h : read "external") :
    owner.trace read = ["external"] ∧ follow read (rules.get "owner") = .str "store" := by
  simp [owner,Tree.trace,h,wire_owner]

theorem cli_groups (branch : Branch) :
    groups.map (fun (field,stored,opt) =>
      (if field == "localDependencies" then branch.dirs
        else if field == "externalDependencies" then branch.deps else branch.optional,stored,opt)) =
      edgeGroups branch.dirs branch.deps branch.optional := by rfl

theorem optional_store (field : String) (stored : Bool) :
    (field,stored,true) ∈ groups ↔ field = "externalOptionalDependencies" ∧ stored := by
  simp [groups,edgeGroups]

theorem declared_member (loc name : String) :
    plan (.arr [.str "member",.bool true,.str loc,.str name]) =
      .ok (.arr [.str ("node_modules/" ++ name),.bool false]) := by rfl

theorem hidden_member (loc name : String) :
    plan (.arr [.str "member",.bool false,.str loc,.str name]) =
      .ok (.arr [.str (Graph.Location.dependency loc name),.bool true]) := by rfl

theorem cli_member (l : Layout) (loc : String) (n : Graph.Node)
    (found : l.view.tree.node? loc = some n) :
    let name := package n
    let declared := l.view.direct.contains name
    let path := Graph.Location.dependency (memberParent declared loc) name
    l.member loc = .ok (l.add name {
      kind := if declared then .member else .undeclared
      origin := loc,path,name,target := some loc}) ∧
    member declared loc name = .arr [.str path,.bool (!declared)] := by
  simp [Layout.member,found,member]
  rfl

theorem cli_location (key name path : String) (permitted : location key name = some path) :
    plan (.arr [.str "store",.str key,.str name]) =
      .ok (.arr [.str (Graph.Location.join (base key) "node_modules"),.str path,.str (storeRef path)]) := by
  rw [(Install.Isolated.permitted key name path permitted).1]
  rfl

end Vnpm.Api.ArbIsolatedTree
