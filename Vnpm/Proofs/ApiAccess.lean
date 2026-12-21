import Vnpm.Api.Access
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.Access

open Registry Request

theorem registry_iff (arg : Json) (spec : Package.Spec.Result) :
    registry arg = .ok spec ↔ source arg = .ok spec ∧ spec.registry = true := by
  simp only [registry,bound_success]
  constructor
  · rintro ⟨s,src,h⟩
    split at h
    · contradiction
    · rename_i hreg
      cases h
      exact ⟨src,by simpa using hreg⟩
  · rintro ⟨src,reg⟩
    exact ⟨spec,src,by simp [reg]; rfl⟩

theorem named_iff (arg : Json) (spec : Package.Spec.Result) (name : String) :
    named arg = .ok (spec,name) ↔
      source arg = .ok spec ∧ spec.registry = true ∧ spec.request.name = some name := by
  simp only [named,bound_success,registry_iff]
  constructor
  · rintro ⟨s,⟨src,reg⟩,h⟩
    split at h
    · rename_i eq
      cases h
      exact ⟨src,reg,eq⟩
    · contradiction
  · rintro ⟨src,reg,n⟩
    exact ⟨spec,⟨src,reg⟩,by simp [n]; rfl⟩

theorem team_segments (raw : Json) (e : Registry.Membership.Entity) (ok : parseTeam raw = .ok e) :
    e.org ≠ "." ∧ e.org ≠ ".." ∧ e.team ≠ "." ∧ e.team ≠ ".." := by
  simp only [parseTeam,bound_success,segment_ok,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨_,_,_,⟨a,b⟩,_,⟨c,d⟩,rfl⟩ := ok
  exact ⟨a,b,c,d⟩

theorem fallback (raw : Json) (c : Call) (ok : getPackages raw = .ok c) :
    ∃ e, parseTeam raw = .ok e ∧
      c.primary.path = Registry.Access.packageListPath e ∧
      c.primary.method = none ∧ c.primary.body = [] ∧
      c.fallback = some ("E404", { path := Registry.Access.personal e, options := 1 }) := by
  simp only [getPackages,bound_success,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨e,read,rfl⟩ := ok
  exact ⟨e,read,rfl,rfl,rfl,rfl⟩

theorem query_read (arg : Json) (key : String) (c : Call) (ok : query arg key = .ok c) :
    c.fallback = none ∧ c.primary.method = none ∧ c.primary.body = [] ∧
      ∃ spec, source arg = .ok spec ∧ spec.registry = true ∧
        c.primary.path = Registry.Access.packagePath spec.request key := by
  simp only [query,bound_success,registry_iff,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨s,⟨src,reg⟩,rfl⟩ := ok
  exact ⟨rfl,rfl,rfl,s,src,reg,rfl⟩

theorem mfa_valid (arg : Json) (body : List (String × Value)) (ok : mfa arg = .ok body) :
    arg = .str "none" ∨ arg = .str "publish" ∨ arg = .str "automation" := by
  simp only [mfa,bound_success] at ok
  obtain ⟨_,h,_⟩ := ok
  simp only [mfaBody] at h
  split at h <;> simp_all

theorem mfa_none :
    mfa (.str "none") = .ok [("publish_requires_tfa",.literal (.bool false))] := by rfl

theorem mfa_required (automatic : Bool) :
    mfa (.str (if automatic then "automation" else "publish")) =
      .ok [("publish_requires_tfa",.literal (.bool true)),
        ("automation_token_overrides_tfa",.literal (.bool automatic))] := by
  cases automatic <;> rfl

theorem setting_post (arg : Json) (level : Option Json) (c : Call) (ok : setting arg level = .ok c) :
    c.fallback = none ∧ c.primary.method = some .post ∧ c.primary.reply = .ignore ∧
      ∃ spec name, named arg = .ok (spec,name) ∧ c.primary.spec = some spec.format ∧
        c.primary.path = Registry.Access.packagePath spec.request "access" ∧
        (∀ mode, level = some mode → mfa mode = .ok c.primary.body) ∧
        (level = none → c.primary.body = [("access",.argument 1)]) := by
  simp only [setting,bound_success,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨⟨spec,name⟩,src,body,result,rfl⟩ := ok
  refine ⟨rfl,rfl,rfl,spec,name,src,rfl,rfl,?_,?_⟩
  · rintro mode rfl
    exact result
  · rintro rfl
    cases result
    rfl

theorem permission_change (arg pkg : Json) (grant : Bool) (c : Call)
    (ok : permission arg pkg grant = .ok c) :
    c.fallback = none ∧ c.primary.reply = .ignore ∧
    c.primary.method = some (if grant then Submit.Method.put else .delete) ∧
    ∃ team spec name, parseTeam arg = .ok team ∧ team.safe = true ∧ named pkg = .ok (spec,name) ∧
      c.primary.path = team.path ++ "/package" ∧
      c.primary.scope = some (Registry.Membership.component team.org) ∧
      c.primary.spec = some spec.format ∧
      c.primary.body = [("package",.literal (.str name))] ++
        (if grant then [("permissions",.argument 2)] else []) := by
  simp only [permission,bound_success] at ok
  obtain ⟨⟨spec,name⟩,src,team,read,result⟩ := ok
  split at result
  · rename_i safe
    cases result
    exact ⟨rfl,rfl,rfl,team,spec,name,read,safe,src,rfl,rfl,rfl,rfl⟩
  · contradiction

end Vnpm.Api.Access
