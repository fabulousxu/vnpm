import Vnpm.Api.ArbActual
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbActual
open ArbDecision

theorem probe_hidden (read : String → Bool) :
    follow read (rules.get "hidden") =
      .bool (read "local" && read "allowed") := by
  change follow read (hidden.encode id Json.bool) = _
  simp [hidden,ArbNodeFlags.wire_any]

theorem cached_node (read : String → Bool) :
    follow read (rules.get "reuse") =
      .bool (read "cached" && read "concrete") := by
  change follow read (reuse.encode id Json.bool) = _
  simp [reuse,ArbNodeFlags.wire_any]

theorem store_child (read : String → Bool) :
    follow read (rules.get "store") =
      .bool (read "other" && read "underStore") := by
  change follow read (store.encode id Json.bool) = _
  simp [store,ArbNodeFlags.wire_any]

theorem walk_target (read : String → Bool) :
    follow read (rules.get "visit") =
      .bool (read "ordinary" && read "unseen") := by
  change follow read (visit.encode id Json.bool) = _
  simp [visit,ArbNodeFlags.wire_any]

theorem local_edge (read : String → Bool) :
    follow read (rules.get "resolved") =
      .bool (read "exists" && read "concrete" && read "direct") := by
  change follow read (resolved.encode id Json.bool) = _
  simp [resolved,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem fs_parent (read : String → Bool) :
    follow read (rules.get "orphan") =
      .bool (read "found" && read "top" && read "unattached") := by
  change follow read (orphan.encode id Json.bool) = _
  simp [orphan,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem workspace_overrides (read : String → Bool) :
    follow read (rules.get "inherit") =
      .bool (read "workspace" && read "overrides") := by
  change follow read (inherit.encode id Json.bool) = _
  simp [inherit,ArbNodeFlags.wire_any]

theorem linked_strategy (read : String → Bool) :
    follow read (rules.get "link") =
      .bool (read "linked" && read "mapped") := by
  change follow read (link.encode id Json.bool) = _
  simp [link,ArbNodeFlags.wire_any]

theorem workspace_slot (read : String → Bool) :
    follow read (rules.get "synthesize") =
      .bool (read "undeclared" && read "missing") := by
  change follow read (synthesize.encode id Json.bool) = _
  simp [synthesize,ArbNodeFlags.wire_any]

theorem installed_only (read : String → Bool) :
    follow read (rules.get "install") =
      .bool (read "ordinary" && read "dependency" && read "named" && read "installed") := by
  change follow read (install.encode id Json.bool) = _
  simp [install,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem forward_provenance (read : String → Bool) :
    follow read (rules.get "mirror") =
      .bool (read "link" && read "provenance") := by
  change follow read (mirror.encode id Json.bool) = _
  simp [mirror,ArbNodeFlags.wire_any]

theorem forward_override (read : String → Bool) :
    follow read (rules.get "reapply") =
      .bool (read "link" && read "overrides") := by
  change follow read (reapply.encode id Json.bool) = _
  simp [reapply,ArbNodeFlags.wire_any]

theorem replace_root (read : String → Bool) :
    follow read (rules.get "transplant") =
      .bool (read "provided" && read "different") := by
  change follow read (transplant.encode id Json.bool) = _
  simp [transplant,ArbNodeFlags.wire_any]

theorem store_flag (opts : Graph.Options) (loc real : String) (pkg : Json) :
    let n := Graph.Actual.observed opts loc real pkg
    follow (fun k => if k == "other" then !loc.isEmpty else n.realpath.contains "/node_modules/.store/")
      (rules.get "store") = .bool n.inStore := by
  intro n
  rw [store_child]
  rfl

theorem project_no_extension (read : String → Bool) (ordinary : read "ordinary")
    (project : read "dependency" = false) :
    install.trace read = ["ordinary","dependency"] := by
  simp [install,anyOf,alternatives,requireAll,Tree.trace,ordinary,project]

theorem absent_edge (read : String → Bool) (absent : read "exists" = false) :
    resolved.trace read = ["exists"] := by
  simp [resolved,anyOf,alternatives,requireAll,Tree.trace,absent]

theorem declared_workspace (read : String → Bool) (declared : read "undeclared" = false) :
    follow read (rules.get "synthesize") = .bool false ∧ synthesize.trace read = ["undeclared"] := by
  rw [workspace_slot]
  simp [synthesize,anyOf,alternatives,requireAll,Tree.trace,declared]

theorem sequence_iff (g i c : Bool) (data : Json) :
    plan (.arr [.str "steps",.bool g,.bool i,.bool c]) = .ok data ↔
      (g = false ∨ c = false) ∧ data = .arr ((steps g i c).map (fun s => .str s.name)) := by
  cases g <;> cases c <;> simp [plan,eq_comm]

theorem global_cache_invalid (i : Bool) :
    plan (.arr [.str "steps",.bool true,.bool i,.bool true]) = .error invalid := by
  rfl

theorem cached_actions (i : Bool) :
    plan (.arr [.str "steps",.bool false,.bool i,.bool true]) =
      .ok (.arr [.str "map", .str "synthesize", .str "transplant"]) := by
  rfl

theorem unique_actions (g i c : Bool) : ((steps g i c).map Step.name).Nodup := by
  cases g <;> cases i <;> cases c <;> decide

theorem scan_iff (g i c : Bool) : Step.scan ∈ steps g i c ↔ c = false := by
  cases g <;> cases i <;> cases c <;> decide

theorem search_iff (g i c : Bool) : Step.find ∈ steps g i c ↔ c = false ∧ i = false := by
  cases g <;> cases i <;> cases c <;> decide

theorem global_iff (g i c : Bool) : Step.dependencies ∈ steps g i c ↔ c = false ∧ g = true := by
  cases g <;> cases i <;> cases c <;> decide

theorem transplant_once (g i c : Bool) : (steps g i c).count Step.transplant = 1 := by
  cases g <;> cases i <;> cases c <;> decide

theorem before_search (g : Bool) :
    (steps g false false).takeWhile (· != Step.find) =
      [.scan,.map,.targets,.synthesize,.moduleExt,.packageExt] := by
  cases g <;> decide

end Vnpm.Api.ArbActual
