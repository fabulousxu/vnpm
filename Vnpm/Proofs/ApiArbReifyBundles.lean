import Vnpm.Api.ArbReifyBundles
import Vnpm.Proofs.ApiArbGather
import Vnpm.Proofs.ApiArbIdealTasks

namespace Vnpm.Api.ArbReifyBundles
open ArbDecision ArbGather Install

theorem wire_owner (read : String → Bool) :
    follow read (rules.get "owner") =
      .bool (read "node" && read "dependency" && read "declared" && read "nonempty") := by
  change follow read (owner.encode id Json.bool) = _
  simp [owner,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_active (read : String → Bool) :
    follow read (rules.get "active") =
      .bool (read "attached" && read "nonRoot" && read "keep") := by
  change follow read (active.encode id Json.bool) = _
  simp [active,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem detached (read : String → Bool) (removed : read "attached" = false) :
    active.trace read = ["attached"] ∧ follow read (rules.get "active") = .bool false := by
  simp [active,anyOf,alternatives,requireAll,Tree.trace,removed,wire_active]

theorem wire_payload (read : String → Bool) :
    follow read (rules.get "payload") = .bool (read "id") := by
  change follow read (payload.encode id Json.bool) = _
  simp [payload,ArbNodeFlags.wire_any]

theorem wire_phase (read : String → Bool) :
    follow read (rules.get "phase") = .str (
      if read "past" then if read "none" then "finish" else "prune"
      else if read "work" then "load" else "advance") := by
  change follow read (phase.encode id Json.str) = _
  rw [ArbEdge.follow_correct phase id Json.str read (by intro; rfl)]
  change Json.str (phase.run read) = _
  simp [phase,Tree.run]

theorem no_more_batches (read : String → Bool) (done : read "past" = true) :
    phase.trace read = ["past","none"] ∧
    (follow read (rules.get "phase") = .str "prune" ↔ read "none" = false) := by
  cases h : read "none" <;> simp [wire_phase,phase,Tree.trace,h,done]

theorem next_depth (read : String → Bool) :
    follow read (rules.get "phase") = .str "advance" ↔
      read "past" = false ∧ read "work" = false := by
  rw [wire_phase]
  split <;> split <;> simp_all

def fields (n : Graph.Node) : String → Bool
  | "dependency" => !n.isRoot
  | "nonempty" => !(n.pkg.get "bundleDependencies").items.isEmpty
  | _ => true

theorem ordinary_bundle (n : Graph.Node) (ordinary : n.isLink = false) :
    follow (fields n) (rules.get "owner") = .bool (BundlePayload.declared n) := by
  simp [wire_owner,fields,BundlePayload.declared,ordinary]

/-- After every observed outside use, the referenced package must be
    absent from the next set of candidates for disposal. -/
theorem outside_user (order out : List Nat) (steps : List Removal)
    (ok : prune order steps = some out) (dst src : Nat) (hit : (dst,src) ∈ steps) :
    dst ∉ out := by
  obtain ⟨live,h,rfl⟩ := pruned _ _ _ ok
  intro mem
  have kept : dst ∈ live := by simpa using (List.mem_filter.mp mem).2
  exact ((replay_members _ _ _ h dst).mp kept).2
    (List.mem_map.mpr ⟨(dst,src),hit,rfl⟩)

/-- No later pass can bring a kept dependency back into the discard
    set, even if it was originally part of a dependency cycle. -/
theorem removed_stays_out (order mid out : List Nat) (first next : List Removal)
    (a : prune order first = some mid) (b : prune mid next = some out)
    (dst src : Nat) (hit : (dst,src) ∈ first) : dst ∉ out :=
  fun mem => outside_user _ _ _ a _ _ hit ((ordered _ _ _ b).subset mem)

theorem scan_progress (order out : List Nat) (steps : List Removal)
    (ok : prune order steps = some out) (againNeeded : again order out = true) :
    out.length < order.length ∧ out ≠ [] ∧ steps ≠ [] := by
  simp only [again,Bool.and_eq_true,decide_eq_true_eq] at againNeeded
  exact ⟨againNeeded.2,(rescan_iff _ _ _ ok).mp (by simpa [again] using againNeeded)⟩

theorem late_stop (active cursor size : Nat) :
    follow (ArbIdealTasks.observed active cursor size true)
      (ArbIdealTasks.rules.get "refill") = .str "stop" ↔ active = 0 := by
  rw [ArbIdealTasks.wire_refill]
  by_cases idle : active = 0 <;> simp [ArbIdealTasks.observed,idle]
  split <;> simp

end Vnpm.Api.ArbReifyBundles
