import Vnpm.Api.ArbIdealSettings
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealSettings
open ArbDecision Resolver.Requests

theorem optional_list (read : String → Bool) :
    follow read (rules.get "blank") =
      .bool (read "falsy" || read "empty") := by
  change follow read (blank.encode id Json.bool) = _
  simp [blank,ArbNodeFlags.wire_any]

theorem global_request (read : String → Bool) :
    follow read (rules.get "globalError") =
      .bool (read "noAdd" && read "noRemove" && read "noUpdate" && read "global") := by
  change follow read (globalError.encode id Json.bool) = _
  simp [globalError,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem clear_names (read : String → Bool) :
    follow read (rules.get "reset") =
      .bool (read "all" || read "missing") := by
  change follow read (reset.encode id Json.bool) = _
  simp [reset,ArbNodeFlags.wire_any]

theorem requested (read : String → Bool) :
    follow read (rules.get "mutate") =
      .bool (read "add" || read "remove" || read "all" || read "named") := by
  change follow read (mutate.encode id Json.bool) = _
  simp [mutate,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem update_form (read : String → Bool) :
    follow read (rules.get "updateKind") = .str
      (if read "all" then "all" else if read "array" then "names" else "object") := by
  change follow read (updateKind.encode id Json.str) = _
  rw [ArbEdge.follow_correct updateKind id Json.str read (by intro; rfl)]
  simp [updateKind,Tree.run]

theorem no_length (read : String → Bool) (h : read "falsy") :
    blank.trace read = ["falsy"] := by
  simp [blank,anyOf,alternatives,requireAll,Tree.trace,h]

theorem all_ignores_names (read : String → Bool) (h : read "all") :
    reset.trace read = ["all"] ∧ follow read (rules.get "reset") = .bool true := by
  simp [reset,anyOf,alternatives,requireAll,Tree.trace,clear_names,h]

theorem remove_short_circuit (read : String → Bool) (noAdd : read "add" = false) (rm : read "remove") :
    mutate.trace read = ["add","remove"] := by
  simp [mutate,anyOf,alternatives,requireAll,Tree.trace,noAdd,rm]

def observe (c : Change) : String → Bool
  | "add" => !c.add.isEmpty
  | "remove" => !c.remove.isEmpty
  | "all" => c.updateAll
  | "named" => !c.update.isEmpty
  | _ => false

theorem cli_mutation (c : Change) :
    follow (observe c) (rules.get "mutate") = .bool c.mutates := by
  rw [requested]
  rfl

theorem bare_name (update : Bool) (raw : String) (name : Option String) :
    validate update raw name = .ok .null ↔ name = some raw := by
  simp [validate]

theorem invalid_name (update : Bool) (raw : String) (name : Option String) (h : name ≠ some raw) :
    validate update raw name = .error {
      name := "TypeError", code := if update then "EUPDATEARGS" else "ERMARGS"
      message := (badName update name).message } := by
  simp [validate,h,badName]

theorem parsed_name (ctx : Package.Spec.Context) (raw : String) (u : Bool) (arg : Package.Spec.Result)
    (h : Package.Spec.parse ctx raw = .ok arg) :
    validate u raw arg.request.name = .ok .null ↔ checkName ctx raw u = .ok () := by
  rw [bare_name]
  simp [checkName,h,Except.mapError,bind,Except.bind,throw,throwThe,MonadExceptOf.throw]
  split <;> simp_all <;> rfl

end Vnpm.Api.ArbIdealSettings
