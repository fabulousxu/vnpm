import Vnpm.Api.ConfigNotice

namespace Vnpm.Api.ConfigNotice

theorem recognized (key : String) (exact matchedBase : Bool) :
    known key exact matchedBase = true ↔
      exact = true ∨ key ∈ ["npm-version","global-prefix","local-prefix"] ∨
        (base key).isSome = true ∧ matchedBase = true := by
  simp [known]
  grind

theorem exact_ignored (source key : String) (matchedBase : Bool) :
    classify source key true matchedBase = .null := by
  simp [classify,known]

theorem warning_sources (source key : String) :
    (warning source key).isSome = true ↔ source = "env" ∨ source = "publishConfig" := by
  by_cases h : source = "env" ∨ source = "publishConfig" <;>
    simp [warning,warnings,guard,h]

theorem collected_without_warning (source key : String) (exact matchedBase : Bool)
    (unrecognized : known key exact matchedBase = false) (nonenv : source ≠ "env")
    (nonpub : source ≠ "publishConfig") :
    classify source key exact matchedBase =
      .arr [((base key).map Json.str).getD .null,.null] := by
  have h : warning source key = none := by
    have h := warning_sources source key
    cases e : warning source key <;> simp_all
  simp [classify,unrecognized,h]

theorem shorthand_first (names args : List String) (k : String) :
    shorthand names args = some k ↔
      (Utf16.length k > 1 ∧ "-" ++ k ∈ args) ∧
      ∃ earlier later, names = earlier ++ k :: later ∧
        ∀ x ∈ earlier, Utf16.length x ≤ 1 ∨ "-" ++ x ∉ args := by
  simp [shorthand,List.find?_eq_some_iff_append]

theorem single_hyphen_free (names args : List String) :
    shorthand names args = none ↔
      ∀ k ∈ names, Utf16.length k > 1 → "-" ++ k ∉ args := by
  simp [shorthand,List.find?_eq_none]

theorem abbreviations_fail (k full : String) :
    flags (.arr [.str "abbrev",.str k,.str full]) =
      .error { code := "EUNKNOWNCONFIG", message := CLI.Argv.abbreviated k full } := by rfl

theorem invalid_usage (many : Bool) :
    flags (.arr [.str "usage",.bool true,.bool true,.bool many]) = .error invalid := by rfl

end Vnpm.Api.ConfigNotice
