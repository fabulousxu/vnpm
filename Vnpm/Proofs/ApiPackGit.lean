import Vnpm.Runtime.ApiGit
import Vnpm.Proofs.ApiStore
import Vnpm.Proofs.GitArchive

namespace Vnpm.Api.PackGit

open Package Vnpm.Archive.GitArchive

theorem accepted (spec : Spec.Result) (root : Bool) (policy : Json) (home : String) (s : Source)
    (ok : accept spec root policy home = .ok s) :
    spec.source = .git s.git ∧ Pack.authorize spec policy root false = .ok () ∧
    GitSource.folder s.git.attrs = some s.subdir ∧
    (GitRemote.repositoryRoute false (GitHosted.transport s.git)).isOk = true ∧
    s.spec = spec ∧ s.home = home ∧ s.root = root := by
  simp only [accept] at ok
  split at ok
  · rename_i g hs
    obtain ⟨_,allow,rest⟩ := (bound_success ..).mp ok
    split at rest
    · rename_i dir path
      split at rest
      · rename_i approved
        cases rest
        exact ⟨hs,allow,path,approved,rfl,rfl,rfl⟩
      · contradiction
    · contradiction
  · contradiction

theorem path_safe (spec : Spec.Result) (root : Bool) (policy : Json) (home : String) (s : Source)
    (ok : accept spec root policy home = .ok s) :
    s.subdir = "" ∨ Vnpm.Archive.safePath (s.subdir.splitOn "/") = true :=
  GitSource.safe_subdirectory _ _ (accepted _ _ _ _ _ ok).2.2.1

theorem policy_ok (spec : Spec.Result) (root : Bool) (policy : Json) (home : String) (s : Source)
    (ok : accept spec root policy home = .ok s) :
    Registry.SourcePolicy.allowed (Pack.lookup policy "git") root = true := by
  obtain ⟨src,granted,_⟩ := accepted _ _ _ _ _ ok
  simp [Pack.authorize,Pack.permission,Registry.SourcePolicy.kind,Spec.Result.registry,Spec.Result.type,src] at granted
  exact granted

theorem second_all (spec : Spec.Result) (policy : Json) (home : String) (s : Source)
    (ok : accept spec false policy home = .ok s) :
    Pack.lookup policy "git" = "all" := by
  simpa [Registry.SourcePolicy.allowed] using policy_ok _ _ _ _ _ ok

theorem hosted_ok (s : Source) (cache rules : String) (out : Hosted)
    (ok : hosted s cache rules = .ok out) :
    s.pinned = some out.pin ∧ out.source = s ∧ out.cache = cache ∧
    Pack.absolute cache = true ∧ cache ≠ "/" := by
  unfold hosted at ok
  obtain ⟨u,path,rest⟩ := (bound_success ..).mp ok
  split at rest
  · rename_i item found
    cases rest
    exact ⟨found,rfl,rfl,(PackStore.location_ok ..).mp path⟩
  · contradiction

theorem pinned_origin (s : Source) (cache rules : String) (out : Hosted)
    (ok : hosted s cache rules = .ok out) :
    ∃ h : Package.Hosted.Repo, out.source.git.hosted = some h ∧
      Package.Hosted.providers.lookup h.provider = some h.host ∧ h.auth = "" ∧
      out.source.git.attrs.commit = some out.pin.sha.text ∧ GitSource.validId out.pin.sha.text = true ∧
      address h = some (provider out.pin).url := by
  obtain ⟨found,eq,_⟩ := hosted_ok _ _ _ _ ok
  obtain ⟨h,_,src,known,noAuth,_,_,commit,valid,path,_⟩ := fixed_origin found
  rw [eq]
  exact ⟨h,src,known,noAuth,commit,valid,path⟩

theorem no_claim (pin : Fixed) :
    (provider pin).expected = none ∧ (provider pin).packageId = pin.target.url ∧
    (provider pin).label = pin.target.label ∧ (provider pin).cacheTarball = false := by
  exact ⟨rfl,rfl,rfl,rfl⟩

end Vnpm.Api.PackGit
