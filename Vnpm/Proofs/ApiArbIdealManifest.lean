import Vnpm.Api.ArbIdealManifest
import Vnpm.Api.Pack
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealManifest
open ArbDecision Registry.SourcePolicy

theorem wire_owner (read : String → Bool) :
    follow read (rules.get "owner") =
      .bool (read "project" || read "workspace") := by
  change follow read (owner.encode id Json.bool) = _
  simp [owner,ArbNodeFlags.wire_any]

theorem wire_reuse (read : String → Bool) :
    follow read (rules.get "reuse") = .str (if read "known" then "reuse" else "load") := by
  change follow read (reuse.encode id Json.str) = _
  rw [ArbEdge.follow_correct reuse id Json.str read (by intro; rfl)]
  simp [reuse,Tree.run]

theorem local_short (read : String → Bool) (project : read "project") :
    owner.trace read = ["project"] ∧ follow read (rules.get "owner") = .bool true := by
  simp [owner,anyOf,alternatives,requireAll,Tree.trace,wire_owner,project]

theorem permission_iff (source value : String) (root : Bool) :
    plan (.arr [.str "policy",.str source,.str value,.bool root]) = .ok .null ↔
      sources.any (·.1 == source) = true ∧ allowed value root = true := by
  simp only [plan,policy]
  generalize sources.any (·.1 == source) = known
  cases known <;> cases allowed value root <;> simp

theorem pack_agreement (spec : Package.Spec.Result) (settings : Json) (root : Bool)
    (localKind : sources.any (·.1 == kind spec)) :
    policy (kind spec) (Pack.lookup settings (kind spec)) root = .ok .null ↔
      Pack.permission spec settings root false = .ok () := by
  simp [policy,Pack.permission,localKind]

theorem denial (source value : String) (root : Bool) (code summary : String)
    (failure : policy source value root = .ok (.arr [.str code,.str summary])) :
    allowed value root = false ∧ code = "EALLOW" ++ source.toUpper ∧ summary = message source value := by
  unfold policy at failure
  split at failure <;> simp_all
  split at failure <;> simp_all

theorem unknown_rejected (source value : String) (root : Bool)
    (other : sources.any (·.1 == source) = false) :
    policy source value root = .error invalid := by simp [policy,other]

end Vnpm.Api.ArbIdealManifest
