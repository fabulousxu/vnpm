import Vnpm.CLI.Diagnostics
import Vnpm.Proofs.ApiConfigStore

namespace Vnpm.Config.Validation

attribute [local instance] Api.ConfigStore.lawfulSource

theorem lawfulKind : LawfulBEq Kind :=
  { eq_of_beq := by intro a b; cases a <;> cases b <;> decide
    rfl := by intro a; cases a <;> decide }

attribute [local instance] lawfulKind

theorem checked_cli (ctx : Context) (key : String) (v : Value) :
    checkedField ctx .cli key v = field ctx key v := by
  simp [checkedField]

theorem path_text (ctx : Context) (src : Source) (key s : String)
    (file : src ≠ .cli) (kind : kinds.lookup key = some .path ∨ kinds.lookup key = some .nullablePath) :
    checkedField ctx src key (.text s) =
      .text (if System.Platform.isWindows then WinPath.resolveField ctx.cwd ctx.home ctx.env s
             else Path.resolveField ctx.cwd ctx.home s false) := by
  rcases kind with h | h <;> simp [checkedField, file, h]

theorem non_path (ctx : Context) (src : Source) (key : String) (v : Value)
    (file : src ≠ .cli) (plain : kinds.lookup key ≠ some .path)
    (optional : kinds.lookup key ≠ some .nullablePath) :
    checkedField ctx src key v = v := by
  cases h : kinds.lookup key with
  | none => simp [checkedField, file, h]
  | some k =>
    have p : k ≠ .path := by intro he; exact plain (by rw [h,he])
    have q : k ≠ .nullablePath := by intro he; exact optional (by rw [h,he])
    simp [checkedField, file, h, p, q]

theorem path_record (ctx : Context) (key : String) (isSection : Bool) (fields : Json.Fields)
    (kind : kinds.lookup key = some .path ∨ kinds.lookup key = some .nullablePath) :
    (invalidReason? ctx key (.record isSection fields)).isSome = true := by
  by_cases addr : key = "local-address"
  · subst key
    simp [invalidReason?, localReason?]
  rcases kind with k | k <;>
    simp [invalidReason?, addr, k, Kind.multiple, Kind.nullable] <;>
    repeat' first | rfl | split

theorem path_not_primitive (key : String) (v : Value)
    (path : kinds.lookup key = some .path ∨ kinds.lookup key = some .nullablePath)
    (other : key ∉ urlKeys) (date : key ≠ "before") (host : key ≠ "replace-registry-host") :
    primitiveFailure key v = false := by
  rcases path with h | h <;> simp [primitiveFailure, h, other, date, host]

theorem replace_host_section (fields : Json.Fields) :
    primitiveFailure "replace-registry-host" (.record true fields) = true := by
  rfl

end Vnpm.Config.Validation

namespace Vnpm.CLI

open Config

theorem registry_section (cfg : Layers) (xs : Json.Fields)
    (raw : cfg.get "registry" = some (.record true xs)) :
    registryScope cfg = .error (commandError cfg "" Validation.conversionError) := by
  simp [registryScope, raw, Value.noPrimitive]
  rfl

theorem registry_scope_valid (cfg : Layers) (scope : String)
    (ok : registryScope cfg = .ok scope) :
    ∃ v, cfg.get "registry" = some v ∧ v.noPrimitive = false ∧ Auth.scope? v.render = some scope := by
  unfold registryScope at ok
  cases h : cfg.get "registry" with
  | none => rw [h] at ok; contradiction
  | some v =>
    simp only [h] at ok
    split at ok
    · contradiction
    · split at ok
      · obtain rfl := Except.ok.inj ok
        exact ⟨v, rfl, by simp_all, by assumption⟩
      · contradiction

end Vnpm.CLI
