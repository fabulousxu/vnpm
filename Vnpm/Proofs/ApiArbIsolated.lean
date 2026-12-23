import Vnpm.Api.ArbIsolated
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIsolated
open ArbDecision

theorem initial_keys : ((initial.map Prod.fst) ++ direct).Nodup := by decide
theorem option_keys : options.Nodup := by decide

theorem allocate (k t : String) :
    descriptor k t ∈ (rules.get "initial").items ↔ (k,t) ∈ initial := by
  change _ ∈ (initial.map fun (a,b) => descriptor a b) ↔ _
  simp [descriptor,Prod.exists]

theorem shared_script (read : String → Bool) :
    follow read (rules.get "scripts") =
      .bool (read "declared" || read "install" || read "preinstall" || read "postinstall") := by
  change follow read (ArbNodeFlags.scripts.encode id Json.bool) = _
  simp [ArbNodeFlags.scripts,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem option_wire (k : String) (read : String → Bool) :
    follow read ((option k).encode id Json.str) = .str ((option k).run read) :=
  ArbEdge.follow_correct (option k) id Json.str read (by intro; rfl)

theorem falsy (k : String) (read : String → Bool) (h : read k = false) :
    follow read ((option k).encode id Json.str) = .str "keep" := by
  rw [option_wire]
  simp [option,Tree.run,h]

theorem enabled_iff (k : String) (read : String → Bool) :
    follow read ((option k).encode id Json.str) = .str "true" ↔
      read k = true ∧ k ∈ flags := by
  rw [option_wire]
  cases h : read k <;> simp [option,Tree.run,h]

theorem reference_iff (k : String) (read : String → Bool) :
    follow read ((option k).encode id Json.str) = .str "read" ↔
      read k = true ∧ k ∉ flags := by
  rw [option_wire]
  cases h : read k <;> simp [option,Tree.run,h]

theorem kept_once (k : String) (read : String → Bool) :
    (option k).trace read = [k] := by
  cases h : read k <;> simp [option,Tree.trace,h]

theorem always_listed (k : String) (h : k ∈ flags) :
    entry k ∈ (rules.get "options").items := by
  change entry k ∈ options.map entry
  exact List.mem_map_of_mem (by simp [options,h])

end Vnpm.Api.ArbIsolated
