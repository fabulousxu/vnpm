import Vnpm.Arborist.Log
import Vnpm.Proofs.RepeatedGrants
import Vnpm.Proofs.AuditBulk
import Vnpm.Proofs.QuickAudit
import Vnpm.Runtime.AuditClient

namespace Vnpm.Arborist.Plan

theorem audit_option (ctx : Config.Context) (o : Options) :
    (loaded ctx (executionOptions o)).config.flag "audit" = audit (o.arb.get? "audit") := by
  change (some (Config.Value.flag (audit ((executionOptions o).arb.get? "audit"))) ==
    some (.flag true)) = _
  rw [untouched_option o "audit" (by decide)]
  cases audit (o.arb.get? "audit") <;> rfl

theorem audit_repeats (xs : List Json) :
    audit (some (.arr xs)) = true ↔ xs ≠ [] ∧ ∀ x ∈ xs, x = .bool true := by
  simp [audit, all_true]

theorem audit_veto (ctx : Config.Context) (o : Options)
    (deny : o.arb.get? "audit" = some (.bool false) ∨ ∃ xs, o.arb.get? "audit" = some (.arr xs) ∧
      .bool false ∈ xs) (cmd : String) (regular : cmd ≠ "audit") (hasPackage dry oneOff : Bool) :
    Install.QuickAudit.enabled (loaded ctx (executionOptions o)).config cmd hasPackage dry oneOff = false := by
  apply Install.QuickAudit.explicit_off _ _ regular
  rw [audit_option]
  rcases deny with off | ⟨xs, array, conflict⟩
  · rw [off]; rfl
  · rw [array, ← Bool.not_eq_true, audit_repeats]
    intro h
    cases h.2 _ conflict

end Vnpm.Arborist.Plan

namespace Vnpm.Runtime.AuditClient

open Config Registry Http Audit

theorem destination_registry (cfg : Layers) (url : String) :
    (destination cfg url).string "registry" = url := by rfl

theorem destination_offline (cfg : Layers) (url : String) :
    (destination cfg url).flag "offline" = cfg.flag "offline" := by rfl

theorem endpoint_override (cfg target : Layers) (url : String) (nonempty : url ≠ "")
    (found : endpoint cfg (some (.str url)) = .ok target) :
    target.string "registry" = url ∧ target.flag "offline" = cfg.flag "offline" ∧
      ∃ addr, Address.parse url = some addr ∧ addr.query = "" ∧ url.contains '#' = false := by
  simp [endpoint, Package.Update.truthy, nonempty] at found
  cases h : Address.parse url <;> simp [h] at found ⊢
  split at found
  · contradiction
  · rename_i ok
    change Except.ok (ε := Graph.Error) (destination cfg url) = .ok target at found
    cases found
    exact ⟨rfl, rfl, by simpa using ok⟩

theorem preview_some (off : Bool) (s : Bulk.Scope) (body : Json) :
    preview off s = some body ↔ off = false ∧ s.tree.nodes.size > 1 ∧ body = Bulk.payload s := by
  simp [preview, and_assoc]
  grind

theorem submitted_iff (off : Bool) (s : Bulk.Scope) :
    submitted (preview off s) = true ↔
      off = false ∧ s.tree.nodes.size > 1 ∧ (Bulk.payload s).fields ≠ [] := by
  unfold preview
  split <;> simp_all [submitted] <;> grind

variable {m : Type → Type} [Monad m] {α : Type} (base : String) (off : Bool)
    (s : Bulk.Scope) (send : Request → ByteArray → m α)

theorem submitted_body (body : Json) (view : preview off s = some body)
    (eligible : submitted (preview off s) = true) :
    Bulk.query true off base s send =
      (do let result ← send (Bulk.request base) body.render.toUTF8; pure (some result)) := by
  obtain ⟨rfl,large,rfl⟩ := (preview_some ..).mp view
  exact Bulk.sent base s send large ((submitted_iff ..).mp eligible).2.2

theorem unsubmitted (empty : submitted (preview off s) = false) :
    Bulk.query true off base s send = pure none := by
  by_cases h : (Bulk.payload s).fields = []
  · exact Bulk.no_inventory true off base s send h
  apply Bulk.no_request true off base s send
  by_cases large : s.tree.nodes.size > 1
  · cases off
    · have yes := (submitted_iff false s).mpr ⟨rfl, large, h⟩
      simp [yes] at empty
    · exact .inr (.inl rfl)
  · exact .inr (.inr (Nat.le_of_not_gt large))

end Vnpm.Runtime.AuditClient

namespace Vnpm.Arborist.Log

theorem masked_option (key : String) (value : Json) (hidden : concealed key value = true) :
    displayOption key value = .str "***" := by simp [displayOption, hidden]

theorem masked_endpoint (v : Json) (key : String)
    (registry : key.toLower.endsWith "registry" = true)
    (sensitive : v.render.contains "@" = true ∨ v.render.contains "?" = true ∨
      v.render.contains "#" = true) :
    displayOption key v = .str "***" := by
  apply masked_option
  rcases sensitive with h | h | h <;> simp [concealed, registry, h]

theorem untrusted_endpoint (v : Json) (bad : (v.string?.bind Registry.Address.parse) = none) :
    displayOption "auditRegistry" v = .str "***" := by
  apply masked_option
  have key : "auditRegistry".toLower = "auditregistry" := by
    rw [← String.toList_inj, String.toLower, String.toList_map]
    decide
  simp [concealed, key, bad]

end Vnpm.Arborist.Log
