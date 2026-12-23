import Vnpm.Api.ArbConstructor
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.Arborist

namespace Vnpm.Api.ArbConstructor
open ArbDecision

theorem conflict (read : String → Bool) :
    follow read (rules.get "conflict") =
      .bool (read "filtered" && read "global") := by
  change follow read (incompatible.encode id Json.bool) = _
  simp [incompatible,ArbNodeFlags.wire_any]

theorem replace_host (read : String → Bool) :
    follow read (rules.get "replace") =
      .bool (read "absent" || read "npmjs") := by
  change follow read (useDefault.encode id Json.bool) = _
  simp [useDefault,ArbNodeFlags.wire_any]

theorem invalid_save (read : String → Bool) :
    follow read (rules.get "save") =
      .bool (read "specified" && read "unknown") := by
  change follow read (invalidSave.encode id Json.bool) = _
  simp [invalidSave,ArbNodeFlags.wire_any]

theorem missing_save (read : String → Bool) (h : read "specified" = false) :
    invalidSave.trace read = ["specified"] := by
  simp [invalidSave,anyOf,alternatives,requireAll,Tree.trace,h]

theorem choose_strategy (read : String → Bool) :
    follow read (rules.get "strategy") = .str
      (if read "global" then "shallow" else if read "configured" then "setting" else "hoisted") := by
  change follow read (strategy.encode id Json.str) = _
  rw [ArbEdge.follow_correct strategy id Json.str read (by intro; rfl)]
  simp [strategy,Tree.run]

theorem global_short (read : String → Bool) (h : read "global") :
    strategy.trace read = ["global"] ∧ follow read (rules.get "strategy") = .str "shallow" := by
  simp [strategy,Tree.trace,choose_strategy,h]

theorem available (v : Decimal) :
    .num v ∈ (rules.get "versions").items ↔ v = 1 ∨ v = 2 ∨ v = 3 := by
  change Json.num v ∈ versions.map Json.num ↔ _
  simp [versions]

theorem cli_versions {o : Arborist.Options} {lock : Lockfile.Options} (h : o.check = .ok lock)
    (specified : o.arb.get "lockfileVersion" ≠ .null) :
    o.arb.get "lockfileVersion" ∈ (rules.get "versions").items := by
  rcases (Arborist.Options.checked_lock h).2 with absent | ⟨v,hv,key,_⟩
  · exact False.elim (specified absent.1)
  rw [key,available]
  simp at hv
  rcases hv with rfl | rfl | rfl <;> decide

theorem no_disk_override :
    Json.num Lockfile.maxVersion ∉ (rules.get "versions").items := by
  rw [available]
  decide

theorem fallback_registry :
    plan (.str "") = .ok (.str "https://registry.npmjs.org/") := by rfl

theorem custom_registry (address : String) (h : Package.Update.truthy (.str address)) :
    plan (.str address) = .ok (.str ((address.dropEndWhile (· == '/')).toString ++ "/")) := by
  simp [plan,TreeOptions.registry,h]
  rfl

end Vnpm.Api.ArbConstructor
