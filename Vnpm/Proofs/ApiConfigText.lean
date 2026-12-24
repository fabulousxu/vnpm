import Vnpm.Api.ConfigText
import Vnpm.Proofs.Interpolation

namespace Vnpm.Api.ConfigText

open Config Config.Interpolation

/-- Interpret the cases consumed by config-text.cjs on a string-valued
    environment. The result of the lookup is appended without rescanning. -/
def renderPart (env : Environment) : Json → Option String
  | .str s => some s
  | .arr [.str _key,.str _,.str literal] => some literal
  | .arr [.str key,.str fallback,.null] => some ((env.lookup key).getD fallback)
  | _ => none

theorem part_agrees (env : Environment) (p : Part) :
    renderPart env (encode p) = some (expand env p) := by
  cases p with
  | text => rfl
  | field key fallback escaped => cases escaped <;> rfl

def render (env : Environment) : Json → Option String
  | .arr xs => xs.foldl (fun acc part => do
      let text ← acc
      let field ← renderPart env part
      pure (text ++ field)) (some "")
  | _ => none

theorem syntax_agrees (env : Environment) (s : String) :
    render env (syntaxOf s) = some (interpolate env s) := by
  unfold syntaxOf render interpolate
  rw [← Array.foldl_toList]
  generalize (split s).toList = pieces
  suffices ∀ start : String, (pieces.map encode).foldl (fun acc part => do
        let text ← acc
        let field ← renderPart env part
        pure (text ++ field)) (some start) =
      some (pieces.foldl (fun out p => out ++ expand env p) start) from this ""
  induction pieces with
  | nil => intro; rfl
  | cons p ps ih =>
    intro start
    simp only [List.map_cons, List.foldl_cons,part_agrees]
    exact ih (start ++ expand env p)

theorem syntax_render_iff (env : Environment) (s value : String) :
    render env (syntaxOf s) = some value ↔ Render env s.toList value := by
  rw [syntax_agrees, Option.some.injEq, interpolate_iff]

theorem escaped_reference (env : Environment) (name : String) (optional : Bool) (n : Nat) :
    expand env (reference name optional (2 * n + 1)) =
      "${" ++ name ++ (if optional then "?" else "") ++ "}" := by
  have h : (2 * n + 1) % 2 = 1 := by omega
  simp [expand,reference,h]

theorem single_substitution (env : Environment) (key value : String) (optional : Bool) (n : Nat)
    (found : env.lookup key = some value) :
    expand env (reference key optional (2 * n)) = value := by
  have h : (2 * n) % 2 = 0 := by omega
  simp [expand,reference,h,found]

theorem optional_absent (env : Environment) (key : String) (n : Nat)
    (missing : env.lookup key = none) :
    expand env (reference key true (2 * n)) = "" := by
  have h : (2 * n) % 2 = 0 := by omega
  simp [expand,reference,h,missing]

theorem required_absent (env : Environment) (key : String) (n : Nat)
    (missing : env.lookup key = none) :
    expand env (reference key false (2 * n)) = "${" ++ key ++ "}" := by
  have h : (2 * n) % 2 = 0 := by omega
  simp [expand,reference,h,missing]

theorem script_membership (entries : List String) (part : String) :
    part ∈ Lifecycle.Policy.parseList entries ↔
      (∃ input ∈ entries, ∃ fragment ∈ input.splitOn ",", JS.trim fragment = part) ∧ part ≠ "" := by
  simp [Lifecycle.Policy.parseList, List.mem_flatMap, SemVer.trim]
  grind

theorem script_append (first rest : List String) :
    Lifecycle.Policy.parseList (first ++ rest) =
      Lifecycle.Policy.parseList first ++ Lifecycle.Policy.parseList rest := by
  simp [Lifecycle.Policy.parseList]

theorem reject_non_string (xs : List Json) (bad : (xs.mapM Json.string?).isNone = true) :
    scripts (.arr xs) = .error invalid := by
  simp only [scripts]
  cases h : xs.mapM Json.string? with
  | none => rfl
  | some => simp [h] at bad

end Vnpm.Api.ConfigText
