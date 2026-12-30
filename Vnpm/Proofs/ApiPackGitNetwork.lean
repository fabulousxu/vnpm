import Vnpm.Proofs.ApiPackGitStore
import Vnpm.Proofs.GitRemote

namespace Vnpm.Api.PackGitNetwork

open Package PackGit

theorem selected (s : Source) (offline : Bool) (u : GitRemote.Endpoint)
    (ok : select s offline = .ok u) :
    GitRemote.repositoryRoute offline (GitHosted.transport s.git) = .ok (.fetch u) := by
  unfold select at ok
  split at ok <;> simp_all

theorem permitted (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) (job : Job)
    (ok : network s offline ca cache rules opts mode = .ok job) :
    GitRemote.repositoryRoute offline (GitHosted.transport s.git) = .ok (.fetch job.endpoint) ∧
    job.source = s ∧ job.cache = cache ∧ job.ca = ca ∧ s.pinned = none ∧
    (s.root = true ∨ PackGitStore.pinned s.git = true) ∧
    (ca.isEmpty = true ∨ (Pack.absolute ca = true ∧ Registry.Http.safeValue ca = true)) ∧
    Pack.absolute cache = true ∧ cache ≠ "/" := by
  unfold network at ok
  obtain ⟨_,loc,rest⟩ := (bound_success ..).mp ok
  obtain ⟨u,path,step⟩ := (bound_success ..).mp rest
  split at step
  · rename_i valid
    cases step
    simp only [Bool.and_eq_true,Bool.or_eq_true,Option.isNone_iff_eq_none] at valid
    exact ⟨selected _ _ _ path,rfl,rfl,rfl,valid.1.1,valid.1.2,valid.2,
      (PackStore.location_ok ..).mp loc⟩
  · contradiction

theorem offline_blocked (s : Source) (ca cache rules : String) (opts : Registry.Pick.Options)
    (mode : GitRemote.Clone) (job : Job) :
    network s true ca cache rules opts mode ≠ .ok job := by
  intro ok
  exact GitRemote.repository_isolated _ _ (permitted _ _ _ _ _ _ _ _ ok).1

theorem destination (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) (job : Job)
    (ok : network s offline ca cache rules opts mode = .ok job) :
    offline = false ∧ GitSource.localRepo (GitHosted.transport s.git) = none ∧
    (GitHosted.transport s.git).fetch = some job.endpoint.url ∧
    GitRemote.admissible job.endpoint = true :=
  GitRemote.approved (permitted _ _ _ _ _ _ _ _ ok).1

theorem second_fixed (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) (job : Job)
    (ok : network s offline ca cache rules opts mode = .ok job) (follow : s.root = false) :
    job.source.git.attrs.range = none ∧
      ∃ id : GitSource.Id, job.source.git.attrs.commit = some id.text := by
  obtain ⟨_,src,_,_,_,choice,_⟩ := permitted _ _ _ _ _ _ _ _ ok
  rw [src]
  apply PackGitStore.pinned_id
  simpa [follow] using choice

theorem hint_safe (value : Json) (ref : String) (ok : hint value = .ok (.branch ref)) :
    value = .str ref ∧ GitSource.safeRef ref = true := by
  cases value <;> simp [hint] at ok
  split at ok
  · cases ok
  · split at ok
    · rename_i safe
      cases ok
      exact ⟨rfl,safe⟩
    · contradiction

theorem clone_operands (u : GitRemote.Endpoint) (mode : GitRemote.Clone) :
    let operands := (GitRemote.args u mode).toList.drop 17
    ∃ opts : List String, operands = ["clone"] ++ opts ++
      ["--no-local","--no-recurse-submodules","--template=","--",u.url,"store"] ∧
    (opts = ["--mirror"] ∨ opts = ["--bare"] ∨
      ∃ ref, GitSource.safeRef ref = true ∧ opts = ["--bare","--branch=" ++ ref]) := by
  cases mode with
  | mirror => exact ⟨["--mirror"],rfl,.inl rfl⟩
  | bare => exact ⟨["--bare"],rfl,.inr (.inl rfl)⟩
  | branch ref =>
    simp only [GitRemote.args]
    split
    · rename_i safe
      exact ⟨["--bare","--branch=" ++ ref],rfl,.inr (.inr ⟨ref,safe,rfl⟩)⟩
    · exact ⟨["--mirror"],rfl,.inl rfl⟩

theorem confirmed (job : Job) (id : GitSource.Id) (raw output : String)
    (ok : confirm job id raw = .ok output) :
    output = raw ∧ ∃ spec g u, Spec.parse ⟨"/",job.source.home⟩ output = .ok spec ∧
      spec.source = .git g ∧ GitRemote.repositoryRoute false (GitHosted.transport g) = .ok (.fetch u) ∧
      u.url = job.endpoint.url ∧ GitSource.folder g.attrs = some job.source.subdir ∧
      g.attrs.commit = some id.text ∧ g.attrs.range = none := by
  unfold confirm at ok
  split at ok
  · rename_i spec parsed
    split at ok
    · rename_i g src
      split at ok
      · rename_i u route
        split at ok
        · rename_i accepted
          cases ok
          simp at accepted
          obtain ⟨⟨⟨repo,dir⟩,fixed⟩,range⟩ := accepted
          exact ⟨rfl,spec,g,u,parsed,src,route,repo,dir,fixed,range⟩
        · contradiction
      · contradiction
    · contradiction
  · contradiction

theorem receipt (job : Job) (refs : List GitSource.Ref) (id : GitSource.Id) (pkg : Json)
    (out : Wire.Packet) (ok : metadata job refs id pkg = .ok out) :
    out.body.isEmpty = true ∧ out.metadata.text "resolved" = PackGitStore.target job.source id ∧
    confirm job id (PackGitStore.target job.source id) = .ok (PackGitStore.target job.source id) := by
  unfold metadata at ok
  obtain ⟨raw,check,packet⟩ := (bound_success ..).mp ok
  cases packet
  have eq := (confirmed job id _ _ check).1
  subst raw
  exact ⟨rfl,rfl,check⟩

end Vnpm.Api.PackGitNetwork
