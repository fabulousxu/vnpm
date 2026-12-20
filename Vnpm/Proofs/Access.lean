import Vnpm.Registry.Access

namespace Vnpm.Registry.Access

open Vnpm.Registry.Membership Http

theorem required_mfa (override : Bool) :
    let body := (Setting.mfa (some override)).body
    body.get "publish_requires_tfa" = .bool true ∧
    body.get "automation_token_overrides_tfa" = .bool override := by
  exact ⟨rfl,rfl⟩

theorem without_mfa :
    (Setting.mfa none).body.get "publish_requires_tfa" = .bool false ∧
    (Setting.mfa none).body.get? "automation_token_overrides_tfa" = none := by
  exact ⟨rfl,rfl⟩

theorem policy {s : Setting} {req : Package.Spec.Request} {dry : Bool} {op : Submit.Change}
    (ok : s.change dry req = some op) :
    dry = false ∧ req.name.isSome = true ∧ (s.scoped = true → req.scope?.isSome = true) ∧
    op.method = .post ∧ op.data = some s.body.render.toUTF8 := by
  simp [Setting.change] at ok
  obtain ⟨⟨⟨d,n⟩,h⟩,rfl⟩ := ok
  exact ⟨d,Option.isSome_iff_ne_none.mpr n,fun hs => Option.isSome_iff_ne_none.mpr (h hs),rfl,rfl⟩

theorem scope_required (req : Package.Spec.Request) (missing : req.scope? = none) (flag dry : Bool) :
    (Setting.visibility flag).change dry req = none := by
  simp [Setting.change,Setting.scoped,missing]

theorem no_submit (s : Setting) (req : Package.Spec.Request) :
    s.change true req = none := by simp [Setting.change]

theorem permission_iff (raw : String) (p : Permission) :
    Permission.parse raw = some p ↔ raw = p.label := by
  constructor
  · intro ok
    unfold Permission.parse at ok
    split at ok <;> cases ok <;> rfl
  · rintro rfl
    cases p <;> rfl

theorem authority {e : Entity} {name : Option String} {p : Option Permission} {dry : Bool}
    {op : Submit.Change} (ok : permissions e name p dry = some op) :
    dry = false ∧ e.safe = true ∧ name.isSome = true := by
  cases name <;> cases dry <;> cases h : e.safe <;> simp [permissions,h,guard] at ok ⊢ <;> contradiction

theorem granting (e : Entity) (good : e.safe = true) (name : String) (p : Permission) :
    permissions e (some name) (some p) false =
      some (Submit.json .put (.obj [("package",.str name),("permissions",.str p.label)])) := by
  simp [permissions,good]
  rfl

theorem revoking (e : Entity) (good : e.safe = true) (name : String) :
    permissions e (some name) none false = some (Submit.json .delete (.obj [("package",.str name)])) := by
  simp [permissions,good]
  rfl

theorem not_found {m : Type → Type} [Monad m] (e : Entity) (request : String → m Outcome) {r : Response}
    (missing : r.status = 404) :
    afterLookup e (.ok r) request = (do return (personal e, ← request (personal e))) := by
  simp [afterLookup,missing]

theorem denied {m : Type → Type} [Monad m] (e : Entity) (request : String → m Outcome) {r : Response}
    (other : r.status ≠ 404) :
    afterLookup e (.ok r) request = pure (packageListPath e,.ok r) := by
  simp [afterLookup,other]

theorem transport_failure {m : Type → Type} [Monad m] (e : Entity) (request : String → m Outcome)
    (err : Failure) :
    afterLookup e (.error err) request = pure (packageListPath e,.error err) := by rfl

end Vnpm.Registry.Access
