import Vnpm.Api.ArbIdealReport
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealReport
open ArbDecision

theorem wire_active (read : String → Bool) :
    follow read (rules.get "active") =
      .bool (read "report" && read "entries") := by
  change follow read (active.encode id Json.bool) = _
  simp [active,ArbNodeFlags.wire_any]

theorem wire_top (read : String → Bool) :
    follow read (rules.get "top") =
      .bool (read "force" && read "report" && read "top") := by
  change follow read (top.encode id Json.bool) = _
  simp [top,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_action (read : String → Bool) :
    follow read (rules.get "action") = .str
      (if read "outside" && read "notWorkspace" then "manual"
       else if read "available" then "update" else "unavailable") := by
  change follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  change Json.str (action.run read) = _
  simp [action,ArbNodeFlags.requireAll_run,Tree.run]

theorem update_iff (read : String → Bool) :
    follow read (rules.get "action") = .str "update" ↔
      (read "outside" = false ∨ read "notWorkspace" = false) ∧ read "available" = true := by
  cases a : read "outside" <;> cases b : read "notWorkspace" <;> cases c : read "available" <;>
    simp [wire_action,a,b,c]

theorem foreign_manual (read : String → Bool) (linked : read "outside")
    (other : read "notWorkspace") :
    action.trace read = ["outside","notWorkspace"] ∧
      follow read (rules.get "action") = .str "manual" := by
  simp [wire_action,action,requireAll,Tree.trace,linked,other]

theorem force_disabled (read : String → Bool) (normal : read "force" = false) :
    top.trace read = ["force"] ∧ follow read (rules.get "top") = .bool false := by
  simp [wire_top,top,anyOf,alternatives,requireAll,Tree.trace,normal]

theorem request_matches_addition (name version spec heading message : String) (major : Bool)
    (ok : plan (.arr [.str "update",.str name,.str version,.bool major]) =
      .ok (.arr [.str heading,.str message,.str spec])) :
    ArbIdealAdd.plan (.arr [.str "pin",.str name,.str version]) = .ok (.str spec) ∧
      message = Audit.Repair.Message.update name version major := by
  simp [plan] at ok
  exact ⟨by rw [← ok.2.2]; rfl,ok.2.1.symm⟩

end Vnpm.Api.ArbIdealReport
