import Vnpm.Proofs.ApiPackGit

namespace Vnpm.Api.PackGitStore

open Package PackGit

theorem local_ok (s : Source) (cache rules : String) (opts : Registry.Pick.Options) (j : Job)
    (ok : localStore s cache rules opts = .ok j) :
    GitSource.localRepo (GitHosted.transport s.git) = some j.dir ∧ Pack.absolute j.dir = true ∧
    j.dir ≠ "/" ∧ s.pinned = none ∧ (s.root = true ∨ pinned s.git = true) ∧
    j.source = s ∧ j.cache = cache ∧ Pack.absolute cache = true ∧ cache ≠ "/" := by
  unfold localStore at ok
  obtain ⟨_,loc,step⟩ := (bound_success ..).mp ok
  split at step
  · rename_i dir path
    split at step
    · rename_i valid
      cases step
      simp at valid
      obtain ⟨⟨⟨a,b⟩,c⟩,d⟩ := valid
      exact ⟨path,a,b,c,d,rfl,rfl,(PackStore.location_ok ..).mp loc⟩
    · contradiction
  · contradiction

theorem pinned_id (g : Spec.Git) (fixed : pinned g = true) :
    g.attrs.range = none ∧ ∃ id : GitSource.Id, g.attrs.commit = some id.text := by
  simp only [pinned,Bool.and_eq_true,Option.isNone_iff_eq_none] at fixed
  rcases fixed with ⟨range,sha⟩
  refine ⟨range,?_⟩
  cases h : g.attrs.commit with
  | none => simp [h] at sha
  | some raw =>
    by_cases ok : GitSource.validId raw = true
    · exact ⟨⟨raw,ok⟩,rfl⟩
    · simp [h,GitSource.id?,ok] at sha

theorem second_fixed (s : Source) (cache rules : String) (opts : Registry.Pick.Options) (j : Job)
    (ok : localStore s cache rules opts = .ok j) (follow : s.root = false) :
    j.source.git.attrs.range = none ∧
      ∃ id : GitSource.Id, j.source.git.attrs.commit = some id.text := by
  obtain ⟨_,_,_,_,choice,eq,_⟩ := local_ok _ _ _ _ _ ok
  rw [eq]
  apply pinned_id
  simpa [follow] using choice

theorem local_route (s : Source) (cache rules : String) (opts : Registry.Pick.Options) (j : Job)
    (ok : localStore s cache rules opts = .ok j) (offline : Bool) :
    GitRemote.route offline (GitHosted.transport j.source.git) = .ok (.localStore j.dir) := by
  obtain ⟨repo,_,_,_,_,eq,_⟩ := local_ok _ _ _ _ _ ok
  simp [eq,GitRemote.route,repo]

theorem confirmed (job : Job) (id : GitSource.Id) (raw output : String)
    (ok : confirm job id raw = .ok output) :
    output = raw ∧ ∃ spec g, Spec.parse ⟨"/",job.source.home⟩ output = .ok spec ∧
      spec.source = .git g ∧ GitSource.localRepo (GitHosted.transport g) = some job.dir ∧
      GitSource.folder g.attrs = some job.source.subdir ∧ g.attrs.commit = some id.text ∧
      g.attrs.range = none := by
  unfold confirm at ok
  split at ok
  · rename_i spec parsed
    split at ok
    · rename_i g src
      split at ok
      · rename_i accepted
        cases ok
        simp [matchesStore] at accepted
        obtain ⟨⟨⟨repo,dir⟩,fixed⟩,range⟩ := accepted
        exact ⟨rfl,spec,g,parsed,src,repo,dir,fixed,range⟩
      · contradiction
    · contradiction
  · contradiction

theorem command_field (pkg : Json) (k : String) (v : Json)
    (h : (k,v) ∈ commandFields pkg) :
    (k,v) ∈ pkg.fields ∧ (k = "name" ∨ k = "version" ∨ k = "bin" ∨ k = "_id") := by
  simp [commandFields] at h
  exact h

theorem no_override (pkg : Json) (k : String) (v : Json)
    (reserved : k = "resolved" ∨ k = "claim" ∨ k = "hint") :
    (k,v) ∉ commandFields pkg := by
  intro h
  have key := (command_field pkg k v h).2
  rcases reserved with rfl | rfl | rfl <;> simp at key

theorem metadata_bound (job : Job) (id : GitSource.Id) (pkg : Json) (out : Wire.Packet)
    (ok : metadata job id pkg = .ok out) :
    out.body.isEmpty = true ∧ out.metadata.text "resolved" = target job.source id ∧
    confirm job id (target job.source id) = .ok (target job.source id) := by
  unfold metadata at ok
  obtain ⟨raw,check,packet⟩ := (bound_success ..).mp ok
  cases packet
  have eq := (confirmed job id _ _ check).1
  subst raw
  exact ⟨rfl,rfl,check⟩

theorem no_retarget (job : Job) (id : GitSource.Id) (a b : Json) :
    (metadata job id a).isOk = (metadata job id b).isOk := by
  unfold metadata
  cases confirm job id (target job.source id) <;> rfl

end Vnpm.Api.PackGitStore
