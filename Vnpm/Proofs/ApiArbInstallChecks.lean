import Vnpm.Api.ArbInstallChecks
import Vnpm.Proofs.Pick

namespace Vnpm.Api.ArbInstallChecks
open Package

theorem text_engine (raw : String) (range : Json) :
    version (.str raw) range = Platform.engine raw range := by
  by_cases h : raw = ""
  · subst raw
    rfl
  · simp [version,Platform.engine,Update.truthy,Json.string?,String.isEmpty_iff,h]

theorem both_engines (node npm : String) (pkg : Json) (force : Bool) :
    engines (.str node) (.str npm) ((pkg.get "engines").get "node") ((pkg.get "engines").get "npm") force =
      Platform.engineOk pkg npm node force := by
  simp [engines,Platform.engineOk,text_engine]

theorem forced_npm (n m r s : Json) :
    engines n m r s true = version m s := by
  simp [engines]

theorem foreign_invalid (range : Json) :
    foreignVersion range = "unsupported" ↔
      (range.string?.bind fun text => SemVer.Range.parse text false true).isNone = true := by
  unfold foreignVersion
  cases range.string?.bind (fun text => SemVer.Range.parse text false true) <;> simp
  split <;> decide

theorem text_prefix (xs : List String) :
    (xs.map Json.str).takeWhile (·.string?.isSome) = xs.map Json.str := by
  induction xs with
  | nil => rfl
  | cons a xs ih => exact congrArg (List.cons (Json.str a)) ih

theorem prefix_keys (xs : List String) :
    (xs.map Json.str).filterMap Json.string? = xs := by
  induction xs with
  | nil => rfl
  | cons a xs ih => simp [Json.string?,ih]

theorem supported (value : String) (xs : List String) :
    check (some value) (xs.map Json.str) = .bool (Platform.checkList value xs) := by
  simp only [check,text_prefix,prefix_keys]
  by_cases denied : "!" ++ value ∈ xs
  · simp [denied,Platform.excluded value xs denied]
  · simp [denied]

theorem negative_not_positive (value : String) (xs : List String)
    (neg : value.startsWith "!") (mixed : ∃ key ∈ xs, key.startsWith "!" = false)
    (ordinary : xs ≠ ["any"]) : check (some value) (xs.map Json.str) = .bool false := by
  rw [supported]
  obtain ⟨key,mem,no⟩ := mixed
  have h : xs.all (·.startsWith "!") = false := by
    cases h : xs.all (·.startsWith "!") with
    | false => rfl
    | true =>
      have one : key.startsWith "!" = true := List.all_eq_true.mp h key mem
      rw [no] at one
      contradiction
  unfold Platform.checkList
  rw [h,neg]
  simp [ordinary]

theorem deny (value : String) (xs : List String) (h : "!" ++ value ∈ xs) :
    check (some value) (xs.map Json.str) = .bool false := by
  rw [supported,Platform.excluded _ _ h]

theorem malformed_tail (value : String) (xs : List String) (rest : List Json) :
    check (some value) (xs.map Json.str ++ .null :: rest) =
      if "!" ++ value ∈ xs then .bool false else .null := by
  have pre : (xs.map Json.str ++ .null :: rest).takeWhile (·.string?.isSome) = xs.map Json.str := by
    induction xs with
    | nil => rfl
    | cons x xs ih => exact congrArg (List.cons (Json.str x)) ih
  simp only [check,pre,prefix_keys]
  simp

theorem unknown_platform (xs : List String) :
    check none (xs.map Json.str) = .bool (xs == ["any"] || xs.all (·.startsWith "!")) := by
  simp only [check,text_prefix,prefix_keys]
  simp

theorem musl_first (text : String) (h : text.contains "musl") : family text = .str "musl" := by
  simp [family,h]

theorem report_glibc (paths : List String) : report true paths = .str "glibc" := by
  simp [report]

theorem report_musl (paths : List String) :
    report false paths = .str "musl" ↔
      ∃ path ∈ paths, path.contains "libc.musl-" = true ∨ path.contains "ld-musl-" = true := by
  simp only [report,Bool.false_eq_true,ite_false]
  split
  · rename_i h
    simpa only [List.any_eq_true,Bool.or_eq_true] using (iff_of_true (Eq.refl (Json.str "musl")) h)
  · rename_i h
    simp only [List.any_eq_true,Bool.or_eq_true] at h
    exact iff_of_false (by intro contra; cases contra) h

end Vnpm.Api.ArbInstallChecks
