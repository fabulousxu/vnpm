import Vnpm.Api.ArbIsolatedGraph
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIsolatedGraph
open ArbDecision Install.Isolated

theorem wire_owners (read : String → Bool) :
    follow read (rules.get "owners") =
      .bool (read "root" || read "workspace") := by
  change follow read (owners.encode id Json.bool) = _
  simp [owners,ArbNodeFlags.wire_any]

theorem wire_omit (read : String → Bool) :
    follow read (rules.get "omit") =
      .bool ((read "dev" && read "noDev") || (read "optional" && read "noOptional") ||
        (read "peer" && read "noPeer")) := by
  change follow read (omitEdge.encode id Json.bool) = _
  simp [omitEdge,ArbNodeFlags.wire_any,Bool.or_assoc]

def fields (node : Graph.Node) (keys : List String) (e : Graph.Edge) : String → Bool
  | "root" => node.isRoot
  | "workspace" => node.workspace
  | "dev" => e.kind == .dev
  | "optional" => e.kind.isOptional
  | "peer" => e.kind.isPeer
  | "noDev" => keys.contains "dev"
  | "noOptional" => keys.contains "optional"
  | _ => keys.contains "peer"

theorem cli_edges (node : Graph.Node) (keys : List String) (e : Graph.Edge) :
    let f := fields node keys e
    (follow f (rules.get "owners") = .bool true ∧
      follow f (rules.get "omit") = .bool true) ↔ keepEdge node keys e = false := by
  dsimp only
  rw [wire_owners, wire_omit]
  simp [fields,keepEdge]
  grind

theorem dev_short (read : String → Bool) (h : read "dev") (k : read "noDev") :
    omitEdge.trace read = ["dev","noDev"] := by
  simp [omitEdge,anyOf,alternatives,requireAll,Tree.trace,h,k]

theorem wire_direct (read : String → Bool) :
    follow read (rules.get "direct") =
      .bool (read "ordinary" || read "declared") := by
  change follow read (direct.encode id Json.bool) = _
  simp [direct,ArbNodeFlags.wire_any]

theorem wire_file (read : String → Bool) :
    follow read (rules.get "file") =
      .bool (read "link" && read "file") := by
  change follow read (file.encode id Json.bool) = _
  simp [file,ArbNodeFlags.wire_any]

theorem wire_location (read : String → Bool) :
    follow read (rules.get "location") =
      .bool (read "workspace" || read "child" || read "file") := by
  change follow read (location.encode id Json.bool) = _
  simp [location,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_missing (read : String → Bool) :
    follow read (rules.get "missing") =
      .bool (read "optional" && read "unseen") := by
  change follow read (missing.encode id Json.bool) = _
  simp [missing,ArbNodeFlags.wire_any]

theorem wire_legacy (read : String → Bool) :
    follow read (rules.get "legacy") =
      .bool (read "found" && read "other" && read "active") := by
  change follow read (legacy.encode id Json.bool) = _
  simp [legacy,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_metadata (read : String → Bool) :
    follow read (rules.get "meta") =
      .bool (read "found" && read "other" && read "active" && read "external") := by
  change follow read (metadata.encode id Json.bool) = _
  simp [metadata,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_traverse (read : String → Bool) :
    follow read (rules.get "traverse") =
      .bool (read "present" && read "unbundled" && read "keep") := by
  change follow read (traverse.encode id Json.bool) = _
  simp [traverse,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_root_dep (read : String → Bool) :
    follow read (rules.get "rootDep") =
      .bool (read "valid" && (read "root" || read "workspace")) := by
  change follow read (rootDep.encode id Json.bool) = _
  rw [ArbEdge.follow_correct rootDep id Json.bool read (by intro; rfl)]
  change Json.bool (rootDep.run read) = _
  cases h : read "valid" <;> simp [rootDep,requireAll,Tree.run,h,owners,ArbNodeFlags.anyOf_run]

theorem wire_discover (read : String → Bool) :
    follow read (rules.get "discover") = .str (
      if read "local" && read "outside" && read "targetOutside" then "local"
      else if read "dependency" && read "ordinary" && read "active" && read "outside" &&
          read "targetOutside" then "external" else "skip") := by
  change follow read (discover.encode id Json.str) = _
  rw [ArbEdge.follow_correct discover id Json.str read (by intro; rfl)]
  change Json.str (discover.run read) = _
  simp [discover,ArbNodeFlags.alternatives_run,ArbNodeFlags.requireAll_run,Tree.run,and_assoc]

theorem local_first (read : String → Bool) (h : read "local")
    (outside : read "outside") (target : read "targetOutside") :
    discover.trace read = ["local","outside","targetOutside"] ∧
      follow read (rules.get "discover") = .str "local" := by
  simp [discover,alternatives,requireAll,Tree.trace,h,outside,target,wire_discover]

theorem wire_dependency (read : String → Bool) :
    follow read (rules.get "dependency") = .bool (read "target" && read "unbundled") := by
  change follow read (dependency.encode id Json.bool) = _
  simp [dependency,ArbNodeFlags.wire_any]

theorem wire_selection (stored optional : Bool) (read : String → Bool) :
    follow read ((select stored optional).encode id Json.bool) =
      .bool (acceptsTarget stored optional (read "near") (read "active")) := by
  cases stored <;> cases optional <;>
    simp [select, acceptsTarget, ArbNodeFlags.wire_any, Tree.encode, follow] <;>
    cases h : read "near" <;> simp

theorem observe_select (stored optional : Bool) (read : String → Bool) :
    (select stored optional).trace read =
      if !stored then ["near"] else if optional then ["active"]
      else if read "near" then ["near"] else ["near","active"] := by
  cases stored <;> cases optional <;> cases h : read "near" <;>
    simp [select,anyOf,alternatives,requireAll,Tree.trace,h]

theorem allocation_order :
    rules.get "allocate" = .arr [
      .arr [.str "localDependencies",.str "required",.str "workspace",
        (select false false).encode id Json.bool],
      .arr [.str "externalDependencies",.str "required",.str "external",
        (select true false).encode id Json.bool],
      .arr [.str "externalOptionalDependencies",.str "optional",.str "external",
        (select true true).encode id Json.bool]] := by rfl

def selectionFields (n : Graph.Node) (near : Graph.Node → Bool) (inert : Graph.Locations) :
    String → Bool
  | "near" => near n
  | _ => !inert.contains n.location

/-- For stable observations each selector has the same ordered locations
    (including repeated targets) as the CLI projection of this group. -/
theorem cli_targets (stored optional : Bool) (near : Graph.Node → Bool)
    (inert : Graph.Locations) (nodes : List Graph.Node) :
    (nodes.filterMap fun n =>
      match follow (selectionFields n near inert) ((select stored optional).encode id Json.bool) with
      | .bool b => if b then some n.location else none
      | _ => none) =
      targets stored optional near inert nodes := by
  simp [wire_selection,selectionFields,targets]

theorem observe_file (read : String → Bool) :
    file.trace read = (if read "link" then ["link","file"] else ["link"]) := by
  cases h : read "link" <;> simp [file,anyOf,alternatives,requireAll,Tree.trace,h]

theorem cli_hash_order (b : Branch) :
    groups.flatMap (fun field => if field == "localDependencies" then b.dirs
      else if field == "externalDependencies" then b.deps else b.optional) = b.hashOrder := by
  simp [groups,hashGroups,Branch.hashOrder,List.append_assoc]

end Vnpm.Api.ArbIsolatedGraph
