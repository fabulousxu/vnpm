import Vnpm.Api.ArbDependencies
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Proofs.Dependencies

namespace Vnpm.Api.ArbDependencies
open Package.Dependencies ArbDecision

theorem round_trip (kind : SaveType) :
    SaveType.parse? (tag kind) = some kind := by cases kind <;> rfl

theorem exported_order :
    (rules.get "rows").items.map (fun row => row.items.take 2) =
      [[.str "dev",.str "devDependencies"],[.str "optional",.str "optionalDependencies"],
       [.str "prod",.str "dependencies"],[.str "peerOptional",.str "peerDependencies"],
       [.str "peer",.str "peerDependencies"]] := by rfl

theorem ordered_lookup (pkg : Json) (name : String) :
    (priority.find? (fun k => present pkg k name)).getD .prod =
      if present pkg .dev name then .dev else if present pkg .optional name then .optional
      else if present pkg .prod name then .prod else if present pkg .peer name then .peerOptional else .prod := by
  have same : present pkg .peerOptional name = present pkg .peer name := rfl
  cases d : present pkg .dev name <;> cases o : present pkg .optional name <;>
    cases p : present pkg .prod name <;> cases r : present pkg .peer name <;>
    simp [priority,List.find?,same,d,o,p,r]

theorem demote_iff (read : String → Bool) :
    follow read (rules.get "infer") =
      .bool (read "peerOptional" && !(read "hasMeta" && read "optional")) := by
  change follow read (filterPeer.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases k : read "peerOptional" <;> cases h : read "hasMeta" <;> cases o : read "optional" <;>
    simp [filterPeer,Tree.run,k,h,o]

theorem field_selection (pkg : Json) (name : String) :
    let first := (priority.find? (fun k => present pkg k name)).getD .prod
    first.field = (infer pkg name).field := by
  rw [ordered_lookup]
  simp only [infer]
  repeat' first | rfl | split

theorem target_never_dropped (kind : SaveType) :
    kind.field ∉ ((edits kind).get "drop").items.filterMap Json.string? := by
  cases kind <;> decide

theorem peers_never_bundled (kind : SaveType) :
    ((edits kind).get "bundle" = .bool true) ↔ kind ≠ .peer ∧ kind ≠ .peerOptional := by
  cases kind with
  | prod | dev | optional => exact ⟨fun _ => by simp,fun _ => rfl⟩
  | peer | peerOptional => exact ⟨nofun,by simp⟩

theorem keep_existing (read : String → Bool) :
    follow read (rules.get "assign") = .bool (!(read "wildcard" && read "defined")) := by
  change follow read (assign.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases w : read "wildcard" <;> cases d : read "defined" <;> simp [assign,Tree.run,w,d]

theorem preserve_native (pkg : Json) (k : SaveType) (name : String) (v : Json)
    (h : (pkg.get k.field).get? name = some v) :
    follow (fun _ => true) (rules.get "assign") = .bool false ∧ specFor pkg k name "*" = v := by
  exact ⟨rfl,wildcard_preserves pkg k name v h⟩

theorem malformed_name (old next : String) :
    plan (.arr [.str "warning",.str old,.str next,.null]) = .error invalid := by rfl

end Vnpm.Api.ArbDependencies
