import Vnpm.Api.ArbReifyFailure
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyFailure
open ArbDecision

theorem rethrow (read : String → Bool) :
    follow read (rules.get "rejection") =
      .bool (read "string" && read "patch") := by
  change follow read (rejection.encode id Json.bool) = _
  simp [rejection,ArbNodeFlags.wire_any]

theorem watch_optional (read : String → Bool) :
    follow read (rules.get "observe") = .bool (read "optional") := by
  change follow read (observe.encode id Json.bool) = _
  cases h : read "optional" <;> simp [observe,Tree.encode,follow,h]

theorem non_string_short (read : String → Bool) (h : read "string" = false) :
    rejection.trace read = ["string"] ∧ follow read (rules.get "rejection") = .bool false := by
  simp [rejection,anyOf,alternatives,requireAll,Tree.trace,rethrow,h]

def fields (optional : Bool) (code : Option String) : String → Bool
  | "optional" => optional
  | "string" => code.isSome
  | _ => code.any (·.startsWith (rules.text "patch"))

theorem may_deactivate (optional : Bool) (code : Option String) :
    (follow (fields optional code) (rules.get "observe") = .bool true ∧
     follow (fields optional code) (rules.get "rejection") = .bool false) ↔
    optional = true ∧ ∀ c ∈ code, c.startsWith Install.Retention.patchPrefix = false := by
  have same : rules.text "patch" = Install.Retention.patchPrefix := rfl
  cases code <;> simp [watch_optional,rethrow,fields,same]

theorem patch_fatal (suffix : String) :
    follow (fields true (some ("EPATCH" ++ suffix))) (rules.get "rejection") = .bool true := by
  rw [rethrow]
  change Json.bool (true && ("EPATCH" ++ suffix).startsWith ("EPATCH" : String)) = _
  simp [String.startsWith_string_iff]

theorem moves (retire : Bool) :
    (rules.get (if retire then "retire" else "delete")).get "move" = .bool retire ∧
    (rules.get (if retire then "retire" else "delete")).text "label" =
      Runtime.Retirement.verb retire := by cases retire <;> exact ⟨rfl,rfl⟩

theorem cli_mark (retire : Bool) (paths : List String) (color : Bool) :
    Runtime.Retirement.mark retire paths color =
      "reify " ++ rules.text "mark" ++ " " ++
      (rules.get (if retire then "retire" else "delete")).text "label" ++ " " ++
      Inspect.value (some (.arr (paths.map Json.str))) color := by
  rw [(moves retire).2]
  rfl

theorem protocol (b : Bool) : plan (.bool b) = .error invalid := rfl

end Vnpm.Api.ArbReifyFailure
