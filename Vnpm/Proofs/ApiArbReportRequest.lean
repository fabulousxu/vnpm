import Vnpm.Api.ArbReportRequest
import Vnpm.Proofs.ApiArbReportInventory

namespace Vnpm.Api.ArbReportRequest
open ArbDecision Audit

theorem wire_send (read : String → Bool) :
    follow read (rules.get "send") =
      .bool (read "items") := by
  change follow read (send.encode id Json.bool) = _
  simp [send,ArbNodeFlags.wire_any]

theorem wire_populate (read : String → Bool) :
    follow read (rules.get "populate") =
      .bool (read "present") := by
  change follow read (populate.encode id Json.bool) = _
  simp [populate,ArbNodeFlags.wire_any]

theorem wire_address (read : String → Bool) :
    follow read (rules.get "address") =
      .str (if read "configured" then "auditRegistry" else "registry") := by
  change follow read (address.encode id Json.str) = _
  rw [ArbEdge.follow_correct address id Json.str read (by intro; rfl)]
  rfl

theorem fixed_path : rules.get "path" = .str Bulk.endpoint ∧
    rules.get "method" = .str "POST" ∧ rules.get "gzip" = .bool true := by
  exact ⟨rfl,rfl,rfl⟩

def facts (enabled offline : Bool) (s : Bulk.Scope) : String → Bool
  | "disabled" => !enabled
  | "offline" => offline
  | "alone" => s.tree.nodes.size == 1
  | _ => !(Bulk.payload s).fields.isEmpty

def eligible (enabled offline : Bool) (s : Bulk.Scope) : Prop :=
  follow (facts enabled offline s) (ArbReportInventory.rules.get "skip") = .bool false ∧
    follow (facts enabled offline s) (rules.get "send") = .bool true

theorem scope_iff (enabled offline : Bool) (s : Bulk.Scope) (root : 0 < s.tree.nodes.size) :
    eligible enabled offline s ↔ enabled = true ∧ offline = false ∧
      s.tree.nodes.size > 1 ∧ (Bulk.payload s).fields ≠ [] := by
  simp [eligible,ArbReportInventory.wire_skip,wire_send,facts]
  grind

theorem offline_excluded (enabled : Bool) (s : Bulk.Scope) : ¬eligible enabled true s := by
  simp [eligible,facts,ArbReportInventory.wire_skip]

theorem empty_excluded (enabled offline : Bool) (s : Bulk.Scope)
    (empty : (Bulk.payload s).fields = []) : ¬eligible enabled offline s := by
  simp [eligible,facts,wire_send,empty]

variable {m : Type → Type} [Monad m] {α : Type}
    (enabled offline : Bool) (base : String) (s : Bulk.Scope)
    (request : Registry.Http.Request → ByteArray → m α)

theorem cli_skipped (root : 0 < s.tree.nodes.size) (blocked : ¬eligible enabled offline s) :
    Bulk.query enabled offline base s request = pure none := by
  rw [scope_iff enabled offline s root] at blocked
  by_cases empty : (Bulk.payload s).fields = []
  · exact Bulk.no_inventory _ _ _ _ _ empty
  apply Bulk.no_request
  grind

theorem cli_dispatched (root : 0 < s.tree.nodes.size) (chosen : eligible enabled offline s) :
    Bulk.query enabled offline base s request =
      (do let result ← request (Bulk.request base) (Bulk.payload s).render.toUTF8
          pure (some result)) := by
  obtain ⟨rfl,rfl,large,nonempty⟩ := (scope_iff _ _ _ root).mp chosen
  exact Bulk.sent _ _ _ large nonempty

end Vnpm.Api.ArbReportRequest
