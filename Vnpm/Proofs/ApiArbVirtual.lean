import Vnpm.Api.ArbVirtual
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbVirtual
open ArbDecision

theorem reuse_metadata (read : String → Bool) :
    follow read (rules.get "reuse") =
      .bool (read "root" && read "meta") := by
  change follow read (reuse.encode id Json.bool) = _
  simp [reuse,ArbNodeFlags.wire_any]

theorem mixed_flags (read : String → Bool) :
    follow read (rules.get "mixed") =
      .bool (read "devOptional" || read "dev" || read "optional") := by
  change follow read (mixed.encode id Json.bool) = _
  simp [mixed,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem skip_root (read : String → Bool) :
    follow read (rules.get "exclude") =
      .bool (read "root" || (read "link" && read "toRoot")) := by
  change follow read (exclude.encode id Json.bool) = _
  simp [exclude,ArbNodeFlags.wire_any]

theorem first_level_bundle (read : String → Bool) :
    follow read (rules.get "bundle") =
      .bool (read "bundled" && read "parentOutside" && read "declared") := by
  change follow read (bundle.encode id Json.bool) = _
  simp [bundle,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem protect_supplied (read : String → Bool) :
    follow read (rules.get "reset") =
      .bool (read "nonRoot" && read "different") := by
  change follow read (reset.encode id Json.bool) = _
  simp [reset,ArbNodeFlags.wire_any]

theorem locked_flag (pkg : Json) :
    follow (fun k => Package.Update.truthy (pkg.get k)) (rules.get "mixed") =
      .bool (Graph.Flags.fromLock pkg).devOptional := by
  rw [mixed_flags]
  rfl

theorem dev_short_circuit (read : String → Bool) (h : read "devOptional" = false) (d : read "dev") :
    mixed.trace read = ["devOptional","dev"] := by
  simp [mixed,anyOf,alternatives,requireAll,Tree.trace,h,d]

theorem no_bundle_lookup (read : String → Bool) (h : read "bundled" = true)
    (p : read "parentOutside" = false) :
    bundle.trace read = ["bundled","parentOutside"] := by
  simp [bundle,anyOf,alternatives,requireAll,Tree.trace,h,p]

theorem copy_all (bit : ArbFlags.Bit) :
    Json.str bit.name ∈ (rules.get "copy").items := by
  change Json.str bit.name ∈ copyOrder.map fun i => .str i.name
  exact List.mem_map.mpr ⟨bit,by cases bit <;> decide,rfl⟩

theorem copy_once : (rules.get "copy").items.Nodup := by
  change (copyOrder.map fun i => Json.str i.name).Nodup
  simp [copyOrder,ArbFlags.Bit.name]

theorem open_iff (loaded supplied : Bool) :
    plan (.arr [.str "open",.bool loaded,.bool supplied]) = .ok .null ↔
      loaded = true ∨ supplied = true := by
  cases loaded <;> cases supplied <;> simp [plan,requireLock]

theorem open_without_root (state : Lockfile.State) :
    plan (.arr [.str "open",.bool state.loaded,.bool false]) =
      ((Lockfile.requireVirtual state).mapError issue).map (fun _ => .null) := by
  cases h : state.loaded <;> simp [plan,Lockfile.requireVirtual,h] <;> rfl

theorem link_status (opts : Graph.Options) (nodes : Graph.Map Graph.Node) (loc dest : String) :
    plan (.arr [.str "link",.str loc,.str dest,.bool nodes[dest]?.isSome]) =
      ((Graph.Virtual.link opts nodes loc dest).mapError issue).map (fun _ => .null) := by
  cases h : nodes[dest]? <;> simp [plan,Graph.Virtual.link,h] <;> rfl

theorem missing_details (loc dest : String) :
    plan (.arr [.str "link",.str loc,.str dest,.bool false]) =
      .error {message := (Graph.Virtual.missing loc dest).message, code := "EMISSINGTARGET"} := by
  rfl

end Vnpm.Api.ArbVirtual
