import Vnpm.Commands.Trust

namespace Vnpm.Registry.Trust

theorem publish_allowed (publish stage : Bool) :
    Json.str "createPackage" ∈ permissions publish stage ↔ publish = true := by
  cases publish <;> cases stage <;> simp [permissions]

theorem stage_allowed (publish stage : Bool) :
    Json.str "createStagedPackage" ∈ permissions publish stage ↔ stage = true := by
  cases publish <;> cases stage <;> simp [permissions]

theorem grants_only {x : Json} {pub stg : Bool} (h : x ∈ permissions pub stg) :
    x = .str "createPackage" ∨ x = .str "createStagedPackage" := by
  cases pub <;> cases stg <;> simp [permissions] at h <;> simp [h]

theorem preview (p : Plan) (agree : Bool) : p.submit true agree = none := by
  simp [Plan.submit]

theorem cancelled (p : Plan) (dry : Bool) : p.submit dry false = none := by
  simp [Plan.submit]

theorem no_grants (p : Plan) (h : p.publish = false) (g : p.stage = false) (dry agree : Bool) :
    p.submit dry agree = none := by simp [Plan.submit,h,g]

theorem delivered {p : Plan} {dry agree : Bool} {op : Submit.Change}
    (ok : p.submit dry agree = some op) :
    dry = false ∧ agree = true ∧ (p.publish = true ∨ p.stage = true) ∧
    op.method = .post ∧ op.data = some p.body.render.toUTF8 ∧
    p.body.items.map (·.get "claims") = [p.claims.json] ∧
    p.body.items.map (·.get "permissions") = [p.permissions] ∧
    p.body.items.map (·.text "type") = [p.claims.provider.key] := by
  unfold Plan.submit at ok
  split at ok
  · contradiction
  · rename_i good
    cases ok
    simp at good
    exact ⟨good.1.1,good.1.2,by cases a : p.publish <;> simp_all,
      rfl,rfl,rfl,rfl,rfl⟩

theorem affirmative (answer : String) :
    consent answer = true ↔ answer.toLower = "y" ∨ answer.toLower = "yes" := by
  simp [consent]

theorem revoke_preview (id : String) : revocation true id = none := by simp [revocation]

theorem unsafe_id (dry : Bool) (id : String) (bad : Membership.resource id = false) :
    revocation dry id = none := by simp [revocation,bad]

theorem revoke_target {dry : Bool} {id path : String} {op : Submit.Change}
    (ok : revocation dry id = some (path,op)) :
    dry = false ∧ Membership.resource id = true ∧ Http.safeValue id = true ∧
    path = "trust/" ++ Membership.component id ∧ op.method = .delete ∧ op.data = none := by
  unfold revocation at ok
  split at ok
  · contradiction
  · rename_i good
    cases ok
    simp at good
    exact ⟨good.1.1,good.1.2,good.2,rfl,rfl,rfl⟩

theorem github_fields (file repo env : String) :
    let c := (Claims.github file repo env).json
    c.text "repository" = repo ∧ (c.get "workflow_ref").text "file" = file ∧
      c.get? "project_path" = none ∧ c.text "environment" = env := by
  simp only [Claims.json,optional]
  by_cases e : env.isEmpty = true
  · simp only [e, ↓reduceIte]
    simp at e
    subst env
    exact ⟨rfl,rfl,rfl,rfl⟩
  · simp only [e]
    exact ⟨rfl,rfl,rfl,rfl⟩

theorem gitlab_fields (file project env : String) :
    let c := (Claims.gitlab file project env).json
    c.text "project_path" = project ∧ (c.get "ci_config_ref_uri").text "file" = file ∧
      c.get? "repository" = none ∧ c.text "environment" = env := by
  simp only [Claims.json,optional]
  by_cases e : env.isEmpty = true
  · simp only [e, ↓reduceIte]
    simp at e
    subst env
    exact ⟨rfl,rfl,rfl,rfl⟩
  · simp only [e]
    exact ⟨rfl,rfl,rfl,rfl⟩

theorem circle_fields (org project pipeline origin : String) (contexts : List String) :
    let c := (Claims.circleci org project pipeline origin contexts).json
    c.text "oidc.circleci.com/org-id" = org ∧ c.text "oidc.circleci.com/project-id" = project ∧
    c.text "oidc.circleci.com/pipeline-definition-id" = pipeline ∧
    c.text "oidc.circleci.com/vcs-origin" = origin ∧
    (c.get "oidc.circleci.com/context-ids").items = contexts.map Json.str := by
  cases contexts <;> exact ⟨rfl,rfl,rfl,rfl,rfl⟩

end Vnpm.Registry.Trust

namespace Vnpm.TrustCommand

open Config

theorem no_auto_consent (cfg : Layers) (s : Source) (source : s ≠ .cli)
    (set : cfg.find "yes" = some (s,.flag true)) :
    confirm cfg = pure false := by cases s <;> simp_all [confirm]

end Vnpm.TrustCommand
