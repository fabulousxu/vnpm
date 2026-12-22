import Vnpm.Api.ArbAge

namespace Vnpm.Api.ArbAge
open Registry

theorem subSpec_iff (alias registry : Bool) :
    route alias registry = ["subSpec","name"] ↔ alias = true ∧ registry = true := by
  cases alias <;> cases registry <;> simp [route]

theorem own_name_iff (alias registry : Bool) :
    route alias registry = ["name"] ↔ alias = false ∨ registry = false := by
  cases alias <;> cases registry <;> simp [route]

theorem check_eq (name pattern : String) (fits : Utf16.length pattern ≤ maxPattern) :
    plan (.arr [.str "check",.str name,.str pattern]) =
      .ok (.bool (ReleasePolicy.exempt name [pattern])) := by
  simp [plan,check,Nat.not_lt.mpr fits]

theorem too_long (name : Json) (pattern : String) (long : maxPattern < Utf16.length pattern) :
    plan (.arr [.str "check",name,.str pattern]) = .error (typeError "pattern is too long") := by
  simp [plan,check,long]

theorem no_expansion (name pattern : String) (other : pattern ≠ name)
    (refused : NameBrace.expand pattern = []) :
    ReleasePolicy.exempt name [pattern] = false := by
  simp [ReleasePolicy.exempt,ReleasePolicy.matchesName,other,Exclusion.matchesGlob,refused]

theorem oversized_guard (name pattern : String) (other : pattern ≠ name)
    (oversized : maxPattern < Utf16.length pattern) :
    ReleasePolicy.exempt name [pattern] = false := by
  simp [ReleasePolicy.exempt,ReleasePolicy.matchesName,other,Exclusion.matchesGlob,
    Nat.not_le.mpr (show Exclusion.maxPattern < Utf16.length pattern from oversized)]

theorem invalid_range (negative : Bool) (n : Nat) :
    NameClass.Bracket.accepts ⟨negative,[]⟩ n = false := by
  simp [NameClass.Bracket.accepts]

theorem category_bound (n : Nat) : NameClass.category n < 11 :=
  Nat.mod_lt _ (by decide)

theorem star_reach (unicode : Bool) (input : Array Nat) (i j : Nat) (more : List Nat) :
    j ∈ NameSegment.step unicode input (i :: more) .star ↔ i ≤ j ∧ j ≤ input.size := by
  rw [NameSegment.step, List.mem_range'_1]
  omega

theorem exhausted (unicode : Bool) (input : Array Nat) :
    NameSegment.step unicode input [] .star = [] := by
  rfl

end Vnpm.Api.ArbAge
