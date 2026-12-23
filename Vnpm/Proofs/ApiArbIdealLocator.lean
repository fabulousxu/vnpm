import Vnpm.Api.ArbIdealLocator
import Vnpm.Proofs.ApiArbIdealFetch
import Vnpm.Proofs.ApiPackRegistry

namespace Vnpm.Api.ArbIdealLocator
open Package

theorem parsed (value : String) (ok : ssh value = true) :
    value.startsWith "git+ssh://" = true ∧ value.contains '\x00' = false ∧
    ∃ spec repo again, Spec.parse ⟨"/","/"⟩ value = .ok spec ∧ spec.source = .git repo ∧
      Spec.parse ⟨"/","/"⟩ spec.request.raw = .ok again ∧ again.source = .git repo := by
  simp only [ssh,Bool.and_eq_true,Bool.not_eq_true'] at ok
  obtain ⟨⟨start,clean⟩,found⟩ := ok
  refine ⟨start,clean,?_⟩
  split at found
  · rename_i spec read
    simp only [Bool.and_eq_true,beq_iff_eq] at found
    have kind := found.1
    unfold Spec.Result.type at kind
    cases h : spec.source with
    | git repo =>
      obtain ⟨again,matchRaw,same⟩ := PackInput.reparse _ spec repo h found.2
      exact ⟨spec,repo,again,read,h,matchRaw,same⟩
    | registry c => cases c <;> simp [h,Spec.Constraint.type] at kind
    | path f => cases e : f.archive <;> simp [h,e] at kind
    | _ => simp [h] at kind
  · contradiction

theorem strict (name wanted : String) (times raw : Json) (keys : List Json) :
    inspect true name wanted times raw keys =
      PackRegistry.plan (.arr [.str name,.str wanted,times,raw,.arr keys]) := by
  simp [inspect]

theorem ordinary (verify : Bool) (name wanted : String) (times raw : Json)
    (keys : List Json) (other : ssh (locator raw) = false) :
    inspect verify name wanted times raw keys =
      PackRegistry.plan (.arr [.str name,.str wanted,times,raw,.arr keys]) := by
  simp [inspect,other]

theorem origin (raw : Json) (git : ssh (locator raw) = true) :
    ((raw.get "dist").get "tarball").string? = some (locator raw) := by
  have start := (parsed _ git).1
  unfold locator Json.text at *
  cases h : ((raw.get "dist").get "tarball").string? with
  | none => simp [h] at start
  | some _ => rfl

theorem metadata (name wanted : String) (times raw : Json) (keys : List Json) (out : Json)
    (git : ssh (locator raw) = true) (ok : inspect false name wanted times raw keys = .ok out) :
    ∃ target versions, Packument.target name wanted = .ok target ∧
      keys.mapM Json.string? = some versions ∧ PackRegistry.validate name raw versions = .ok () ∧
      out = .arr [.str (locator raw),.arr (PackRegistry.edits target times raw)] := by
  simp only [inspect,git,Bool.not_true,Bool.or_self,Bool.false_eq_true,↓reduceIte] at ok
  obtain ⟨target,read,step⟩ := (bound_success ..).mp ok
  split at step
  · rename_i versions found
    obtain ⟨x,valid,result⟩ := (bound_success ..).mp step
    cases result
    exact ⟨target,versions,read,found,valid,rfl⟩
  · contradiction

theorem identity (name wanted : String) (times raw : Json) (keys : List Json) (out : Json)
    (git : ssh (locator raw) = true) (ok : inspect false name wanted times raw keys = .ok out) :
    raw.text "name" = name ∧ ∃ versions, keys.mapM Json.string? = some versions ∧
      versions ≠ [] ∧ ∀ v ∈ versions, v = raw.text "version" := by
  obtain ⟨_,vs,_,read,valid,_⟩ := metadata _ _ _ _ _ _ git ok
  exact ⟨(PackRegistry.exact_name _ _ _ valid).1,vs,read,(PackRegistry.checked_identity _ _ _ valid).2⟩

theorem no_permission (raw : Json) (git : ssh (locator raw) = true) (policy : Json) (root : Bool)
    (disabled : Pack.lookup policy "git" = "none") :
    ∃ spec, Spec.parse ⟨"/","/"⟩ (locator raw) = .ok spec ∧
      ∀ out, ArbIdealFetch.route ⟨"/","/"⟩ spec policy root ≠ .ok out := by
  obtain ⟨_,_,spec,repo,_,read,src,_⟩ := parsed _ git
  refine ⟨spec,read,fun out => ArbIdealFetch.denied _ _ _ _ (.inl ?_) out⟩
  simpa [Registry.SourcePolicy.kind,Spec.Result.registry,Spec.Result.type,src] using disabled

end Vnpm.Api.ArbIdealLocator
