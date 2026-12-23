import Vnpm.Api.ArbIdealDamaged
import Vnpm.Proofs.ApiArbIdealLocator

namespace Vnpm.Api.ArbIdealDamaged
open Package ArbIdealLocator

/-- On a non-alias request changing the home or base may alter a
    successful path, but not whether a locator is inert. -/
theorem independent (a b : Spec.Context) (req : Spec.Request) (value : String)
    (ordinary : req.rawSpec.toLower.startsWith "npm:" = false) :
    inert value (Spec.resolveRequest a req) = inert value (Spec.resolveRequest b req) := by
  by_cases path : Spec.fileSpec req.rawSpec = true
  · simp [Spec.resolveRequest,Spec.classify,path]
    rfl
  · by_cases archive : (req.rawSpec.contains '/' || Spec.tarball req.rawSpec) = true
    · cases host : Hosted.parse? req.rawSpec <;> cases scheme : Spec.protocol? req.rawSpec <;>
        simp only [Spec.resolveRequest,Spec.classify,path,ordinary,Bool.false_eq_true,↓reduceIte,
          host,scheme,archive] <;> rfl
    · simp only [Spec.resolveRequest,Spec.classify,path,ordinary,Bool.false_eq_true,↓reduceIte,archive]

theorem rejected (value : String) (broken : damaged value = true) :
    value.contains ' ' = true ∧ Registry.Address.parse value = none ∧
    ∀ ctx, inert value (Spec.parse ctx value) = true := by
  simp only [damaged,Bool.and_eq_true,Bool.not_eq_true',Option.isNone_iff_eq_none] at broken
  obtain ⟨⟨⟨⟨⟨⟨space,_⟩,_⟩,_⟩,_⟩,url⟩,parse⟩ := broken
  refine ⟨space,url,fun ctx => ?_⟩
  split at parse
  · contradiction
  · rename_i req read
    simp only [Bool.and_eq_true,Bool.not_eq_true'] at parse
    obtain ⟨ordinary,err⟩ := parse
    unfold Spec.parse
    rw [read]
    exact (independent ctx _ req value ordinary).trans err

theorem no_source (value : String) (broken : damaged value = true) (ctx : Spec.Context)
    (result : Spec.Result) (ok : Spec.parse ctx value = .ok result) :
    result.type = "range" ∧ result.registry = true ∧ SemVer.Range.parse value = none := by
  have h := (rejected _ broken).2.2 ctx
  rw [ok] at h
  rcases result with ⟨req,source⟩
  cases source with
  | registry c =>
    cases c <;> simp [inert,Spec.Result.registry,Spec.Result.type,Spec.Constraint.type] at h ⊢
    exact h
  | _ => contradiction

theorem error_code (value : String) (broken : damaged value = true) (ctx : Spec.Context)
    (e : Spec.Error) (bad : Spec.parse ctx value = .error e) :
    e.code = "EINVALIDTAGNAME" := by
  have h := (rejected _ broken).2.2 ctx
  simpa [bad,inert] using h

theorem no_download (raw : Json) (broken : damaged (locator raw) = true) (addr : String) :
    PackRegistry.address raw ≠ .ok addr := by
  intro ok
  obtain ⟨found,url,target⟩ := PackRegistry.source_url _ _ ok
  have missing := (rejected _ broken).2.1
  simp [locator,Json.text,found,target] at missing

theorem strict (name wanted : String) (times raw : Json) (keys : List Json) :
    inspect true name wanted times raw keys =
      PackRegistry.plan (.arr [.str name,.str wanted,times,raw,.arr keys]) := by
  simp [inspect,ArbIdealLocator.strict]

theorem ordinary (verify : Bool) (name wanted : String) (times raw : Json)
    (keys : List Json) (other : damaged (locator raw) = false) :
    inspect verify name wanted times raw keys =
      ArbIdealLocator.inspect verify name wanted times raw keys := by
  simp [inspect,other]

theorem metadata (name wanted : String) (times raw : Json) (keys : List Json) (out : Json)
    (broken : damaged (locator raw) = true) (ok : inspect false name wanted times raw keys = .ok out) :
    ∃ target versions, Packument.target name wanted = .ok target ∧
      keys.mapM Json.string? = some versions ∧ PackRegistry.validate name raw versions = .ok () ∧
      out = .arr [.null,.arr (PackRegistry.edits target times raw)] := by
  simp only [inspect,broken,Bool.not_true,Bool.or_self,Bool.false_eq_true,↓reduceIte] at ok
  obtain ⟨target,read,step⟩ := (bound_success ..).mp ok
  split at step
  · rename_i versions found
    obtain ⟨x,valid,result⟩ := (bound_success ..).mp step
    cases result
    exact ⟨target,versions,read,found,valid,rfl⟩
  · contradiction

theorem identity (name wanted : String) (times raw : Json) (keys : List Json) (out : Json)
    (broken : damaged (locator raw) = true) (ok : inspect false name wanted times raw keys = .ok out) :
    raw.text "name" = name ∧ ∃ versions, keys.mapM Json.string? = some versions ∧
      versions ≠ [] ∧ ∀ v ∈ versions, v = raw.text "version" := by
  obtain ⟨_,vs,_,read,valid,_⟩ := metadata _ _ _ _ _ _ broken ok
  exact ⟨(PackRegistry.exact_name _ _ _ valid).1,vs,read,(PackRegistry.checked_identity _ _ _ valid).2⟩

end Vnpm.Api.ArbIdealDamaged
