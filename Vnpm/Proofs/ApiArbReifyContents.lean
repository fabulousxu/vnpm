import Vnpm.Api.ArbReifyContents
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyContents
open ArbDecision

theorem wire_alias (read : String → Bool) :
    follow read (rules.get "alias") =
      .bool (read "legacy" && read "absent") := by
  change follow read (alias.encode id Json.bool) = _
  simp [alias,ArbNodeFlags.wire_any]

theorem wire_normalize (read : String → Bool) :
    follow read (rules.get "normalize") = .str (if read "all" then "declarations"
      else if read "object" && read "notArray" then "keys" else "keep") := by
  change follow read (normalize.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (normalize.run read) = _
  simp [normalize,Tree.run,ArbNodeFlags.requireAll_run]

theorem private_directory (p : String × Bool) :
    visible p = false ↔ p.2 = true ∧ p.1 = "node_modules" := by simp [visible]

theorem files_kept (rows : List (String × Bool)) (name : String) (h : (name,false) ∈ rows) :
    (name,false) ∈ rows.filter visible := by simp [visible,h]

theorem bin_component (name : String) (ok : bin name = true) :
    name ≠ ".." ∧ name ≠ "." ∧ ¬name.contains '/' ∧ name.toLower ≠ ".git" := by
  simp [bin,Archive.safePart] at ok ⊢
  grind

theorem nearest_none (name : String) (scopes : List (List String)) :
    nearest name scopes = none ↔ ∀ names ∈ scopes, name ∉ names := by
  induction scopes with
  | nil => simp [nearest]
  | cons names rest ih =>
    by_cases h : name ∈ names <;> simp [nearest,h,ih]

theorem nearest_prefix (name : String) (before after : List (List String)) (names : List String) :
    nearest name (before ++ names :: after) = some before.length ↔
      (∀ xs ∈ before, name ∉ xs) ∧ name ∈ names := by
  induction before with
  | nil =>
    by_cases h : name ∈ names
    · simp [nearest,h]
    · simp [nearest,h]
  | cons xs rest ih =>
    by_cases h : name ∈ xs
    · simp [nearest,h]
    · simp [nearest,h,ih]

theorem nearest_bound (name : String) (scopes : List (List String)) (i : Nat)
    (hit : nearest name scopes = some i) : i < scopes.length := by
  induction scopes generalizing i with
  | nil => simp [nearest] at hit
  | cons first rest ih =>
    by_cases h : name ∈ first
    · simp [nearest,h] at hit; simp [← hit]
    · simp [nearest,h] at hit
      obtain ⟨j,hj,rfl⟩ := hit
      exact Nat.succ_lt_succ (ih j hj)

theorem locate_null (name : String) (scopes : List (List String)) :
    locate scopes name = .ok .null ↔ ∀ names ∈ scopes, name ∉ names := by
  rw [← nearest_none]
  cases h : nearest name scopes <;> simp [locate,h] <;> split <;> simp

theorem hoisted (name : String) (before after : List (List String)) (names : List String)
    (safe : Package.Name.validOld name = true) (present : name ∈ names)
    (unshadowed : ∀ xs ∈ before, name ∉ xs) :
    locate (before ++ names :: after) name = .ok (.num before.length) := by
  simp [locate,(nearest_prefix name before after names).mpr ⟨unshadowed,present⟩,safe]

end Vnpm.Api.ArbReifyContents
