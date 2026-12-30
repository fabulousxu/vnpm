import Vnpm.Proofs.ApiGitDepth

namespace Vnpm.Api.PackGitFallback

open Package PackGit PackGitNetwork

theorem repository_ok (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) (job : Job)
    (ok : repository s offline ca cache rules opts mode = .ok job) :
    job.source = s ∧ GitRemote.repositoryRoute offline (GitHosted.transport s.git) = .ok (.fetch job.endpoint) ∧
    job.endpoint.transport = .https ∧ PackGitStore.pinned s.git = true ∧
    ∃ fixed, s.pinned = some fixed := by
  unfold repository at ok
  obtain ⟨_,_,rest⟩ := (bound_success ..).mp ok
  obtain ⟨u,path,step⟩ := (bound_success ..).mp rest
  split at step
  · rename_i valid
    cases step
    simp only [Bool.and_eq_true,Option.isSome_iff_exists] at valid
    have tls := valid.1.2
    have eq : u.transport = .https := by
      cases h : u.transport <;> rw [h] at tls <;> first | contradiction | rfl
    exact ⟨rfl,selected _ _ _ path,eq,valid.1.1.2,valid.1.1.1⟩
  · contradiction

theorem origin (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) (job : Job)
    (ok : repository s offline ca cache rules opts mode = .ok job) :
    ∃ h : Hosted.Repo, offline = false ∧ job.source.git.hosted = some h ∧
    Hosted.providers.lookup h.provider = some h.host ∧ h.auth = "" ∧
    Vnpm.Archive.safePath (h.project.splitOn "/") = true ∧ job.endpoint.url = GitHosted.https h ∧
    GitRemote.admissible job.endpoint = true := by
  obtain ⟨src,valid,_,_,fixed,pin⟩ := repository_ok _ _ _ _ _ _ _ _ ok
  obtain ⟨h,_,host,_⟩ := Vnpm.Archive.GitArchive.fixed_origin pin
  have ordinary : GitRemote.explicitSSH (GitHosted.transport s.git) = false := by
    simp [GitRemote.explicitSSH, GitHosted.transport, host]
  rw [GitRemote.repositoryRoute,ordinary] at valid
  obtain ⟨online,rest⟩ := GitHosted.selected host valid
  rw [src]
  exact ⟨h,online,host,rest⟩

theorem offline_blocked (s : Source) (ca cache rules : String) (opts : Registry.Pick.Options)
    (mode : GitRemote.Clone) (job : Job) :
    repository s true ca cache rules opts mode ≠ .ok job := by
  intro ok
  exact GitRemote.repository_isolated _ _ (repository_ok _ _ _ _ _ _ _ _ ok).2.1

theorem status_range (n : Nat) (raw : Json) (t : Transfer) :
    http n raw = .ok t ↔ (400 ≤ n ∧ n < 600) ∧ recover raw = .ok t := by
  simp [http]
  split <;> simp_all
  omega

theorem no_redirect (n : Nat) (raw : Json) (nonError : n < 400) :
    http n raw = .error invalid := by
  simp [http,Nat.not_le.mpr nonError]

theorem verified (s : Source) (id : GitSource.Id) :
    verify s id = .ok () ↔ s.git.attrs.commit = some id.text := by
  simp [verify]

theorem checkout (s : Source) (id : GitSource.Id) (fixed : Vnpm.Archive.GitArchive.Fixed)
    (pin : s.pinned = some fixed) :
    verify s id = .ok () ↔ id.text = fixed.sha.text := by
  obtain ⟨_,_,_,_,_,_,_,commit,_⟩ := Vnpm.Archive.GitArchive.fixed_origin pin
  rw [verified,commit]
  simp [eq_comm]

theorem bytes_preserved (refs : List GitSource.Ref) (id : GitSource.Id) (packet : Wire.Packet) :
    (finish refs id packet).body = packet.body ∧
    (finish refs id packet).metadata.items.head? = some packet.metadata := by
  exact ⟨rfl,rfl⟩

end Vnpm.Api.PackGitFallback
