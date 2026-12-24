import Vnpm.CLI.Dispatch
import Vnpm.Proofs.Trace

namespace Vnpm.Config.LogLimit

theorem booleans (b : Bool) :
    (ofValue (.flag b)).enabled = b ∧ (ofValue (.flag b)).nonpositive = !b := by
  cases b <;> decide

theorem section_invalid (fields : Json.Fields) : ofValue (.record true fields) = .invalid := by
  rfl

theorem invalid_text (s : String) (bad : Numeric.parse? s = none) :
    ofValue (.text s) = .nan := by
  simp [ofValue,Value.noPrimitive,Value.render,bad]

theorem positive_exclusive (limit : LogLimit) (enabled : limit.enabled = true) :
    limit.nonpositive = false := by
  cases limit <;> simp [LogLimit.enabled,nonpositive] at * <;> omega

theorem negative_disabled (n : Decimal) (negative : n.mantissa ≤ 0) :
    (finite n).enabled = false ∧ (finite n).retained = some 0 := by
  simp [enabled,retained,negative]

theorem nan_policy :
    nan.enabled = false ∧ nan.nonpositive = false ∧ nan.retained = none := by decide

theorem integer_difference (size : Nat) (n : Int) (exactSize : n.natAbs + size < 2 ^ 53) :
    difference size (.fromInt n) = some (.fromInt ((Int.ofNat size - n).toNat)) := by
  simp [difference,Decimal.fromInt,exactSize]

theorem removal_bounded (size : Nat) (limit : LogLimit) (msg : String) (count : Nat)
    (selected : limit.removal size = some (msg,count)) : count ≤ size := by
  cases limit with
  | finite n =>
    cases h : difference size n with
    | none =>
      by_cases neg : n.mantissa < 0 <;> simp [removal,h,neg] at selected
      exact Nat.le_of_eq selected.2.symm
    | some d =>
      by_cases pos : d.mantissa > 0 <;> simp [removal,h,pos,guard] at selected
      rw [← selected.2]
      exact Nat.min_le_left _ _
      contradiction
  | _ => simp [removal] at selected <;> omega

theorem no_invalid_removal (size : Nat) :
    removal size .invalid = none ∧ removal size .unlimited = none := by
  exact ⟨rfl,rfl⟩

end Vnpm.Config.LogLimit

namespace Vnpm.CLI.Trace

open Config

theorem nan_retains (current : Option String) (names : List String) :
    rotation .nan current names = some ("NaN",[]) := by
  simp [rotation,LogLimit.removal,retire]

theorem rotation_eligible (limit : LogLimit) (current : Option String) (names removed : List String)
    (amount file : String) (plan : rotation limit current names = some (amount,removed))
    (chosen : file ∈ removed) :
    file ∈ names ∧ some file ≠ current ∧ logName file = true := by
  unfold rotation at plan
  cases h : limit.removal (candidates current names).length with
  | none => simp [h] at plan
  | some pair =>
    obtain ⟨label,n⟩ := pair
    simp [h] at plan
    rw [← plan.2] at chosen
    exact retire_safe chosen

theorem rotation_count (limit : LogLimit) (current : Option String) (names : List String)
    (label : String) (count : Nat)
    (amount : limit.removal (candidates current names).length = some (label,count)) :
    ∃ removed, rotation limit current names = some (label,removed) ∧ removed.length = count := by
  have bound := LogLimit.removal_bounded _ _ _ _ amount
  simp [rotation,amount,retire,List.length_take]
  omega

end Vnpm.CLI.Trace

namespace Vnpm.CLI

open Config

theorem invalid_limit_stops (loaded : Runtime.Loaded) (args : Argv)
    (ready : setupFailure loaded = none) (cmd : args.isVersion = false)
    (ext : misplacedExtension loaded.config = none)
    (bad : LogLimit.read loaded.config = .invalid) :
    (prepare loaded args).action = .done (commandError loaded.config "" Validation.conversionError) := by
  simp only [prepare,ready,cmd,ext,bad]
  rfl

theorem version_precedes_limit (loaded : Runtime.Loaded) (args : Argv)
    (ready : setupFailure loaded = none) (version : args.isVersion = true) :
    (prepare loaded args).action = .done (Result.output loaded.config.toolVersion) := by
  simp only [prepare,ready,version]
  rfl

end Vnpm.CLI
