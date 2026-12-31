import Vnpm.Runtime.Unpack
import Vnpm.Proofs.Extract

namespace Vnpm.Runtime.Unpack

open Vnpm.Archive Integrity HttpClient

theorem eligible_iff (linked pinned prefer : Bool) (url : String) (claim : Option String) :
    eligible linked pinned prefer url claim = true ↔
      linked = false ∧ pinned = false ∧ prefer = false ∧ url ≠ "" ∧ ∃ sri, claim = some sri := by
  cases claim <;> simp [eligible, and_assoc]

theorem candidate_iff (expected : List Hash) (path : List String) :
    path ∈ candidates expected ↔ ∃ h ∈ expected, some h.alg = strongest expected ∧
      Cache.content h = some path := by
  simp only [candidates, List.mem_filterMap]
  apply exists_congr
  intro h
  split <;> simp_all

theorem only_strongest (hs : List Hash) (alg : Algorithm) (path : List String)
    (best : strongest hs = some alg) (found : path ∈ candidates hs) :
    ∃ h ∈ hs, h.alg = alg ∧ Cache.content h = some path := by
  simpa [candidate_iff, best] using found

theorem missed_target (r : Request) :
    (Job.queued r.missed).node = (Job.queued r).node ∧ r.missed.spec = r.spec ∧
    r.missed.pinnedGit = r.pinnedGit ∧ r.missed.direct = r.direct ∧ r.missed.lookup = false := by
  exact ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem missed_checked (r : Request) (sri : String) (claim : r.claim = some sri)
    (payload : Payload) (src : Install.Extract.Source)
    (ok : Install.Extract.authorize r.missed.claim payload = .ok src) :
    ∃ v : Verified, payload = .checked v ∧ matchesDigest (parse sri) v.measured = true := by
  simp only [Request.missed, claim, Install.Extract.authorize] at ok
  split at ok
  · cases ok
    rename_i valid
    exact Install.Extract.checked_against_claim ⟨some sri,payload,valid⟩ sri rfl
  · contradiction

theorem missed_reject (r : Request) (sri : String) (claim : r.claim = some sri)
    (payload : Verified) (bad : matchesDigest (parse sri) payload.measured = false) :
    Install.Extract.authorize r.missed.claim (.checked payload) = .error invalid := by
  simp [Request.missed, claim, Install.Extract.authorize, Install.Extract.allowed, bad]

theorem probe_paths_iff (lookup : Bool) (claim : Option String) (path : List String) :
    path ∈ probePaths lookup claim ↔ lookup = true ∧ ∃ sri, claim = some sri ∧
      ∃ h ∈ parse sri, some h.alg = strongest (parse sri) ∧ Cache.content h = some path := by
  cases lookup <;> cases claim <;> simp [probePaths, candidate_iff]

theorem probe_lookup (r : Request) (present : Bool) :
    (r.afterProbe present).lookup = true ↔ r.lookup = true ∧ present = true := by
  cases present <;> simp [Request.afterProbe, Request.missed]

theorem cold_stays_closed (r : Request) (later : Bool) :
    (r.afterProbe false).afterProbe later = r.missed ∧
    probePaths (r.afterProbe false).lookup (r.afterProbe false).claim = [] := by
  cases later <;> exact ⟨rfl,rfl⟩

theorem probe_preserves_request (r : Request) (present : Bool) :
    (Job.queued (r.afterProbe present)).node = r.node ∧
    (r.afterProbe present).spec = r.spec ∧ (r.afterProbe present).claim = r.claim ∧
    (r.afterProbe present).direct = r.direct ∧ (r.afterProbe present).pinnedGit = r.pinnedGit := by
  cases present <;> exact ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem probe_checked (r : Request) (present : Bool) (sri : String) (claim : r.claim = some sri)
    (payload : Payload) (src : Install.Extract.Source)
    (ok : Install.Extract.authorize (r.afterProbe present).claim payload = .ok src) :
    ∃ v : Verified, payload = .checked v ∧ matchesDigest (parse sri) v.measured = true := by
  rw [(probe_preserves_request r present).2.2.1] at ok
  exact missed_checked r sri claim payload src ok

theorem probe_reject (r : Request) (present : Bool) (sri : String) (claim : r.claim = some sri)
    (payload : Verified) (bad : matchesDigest (parse sri) payload.measured = false) :
    Install.Extract.authorize (r.afterProbe present).claim (.checked payload) = .error invalid := by
  rw [(probe_preserves_request r present).2.2.1]
  exact missed_reject r sri claim payload bad

private theorem repeatedURLs_acc (urls : List String) (url : String)
    (seen twice : Std.HashSet String) :
    url ∈ repeatedURLs urls seen twice ↔ url ∈ twice ∨
      2 ≤ urls.count url + (if url ∈ seen then 1 else 0) := by
  induction urls generalizing seen twice with
  | nil =>
    by_cases h : url ∈ seen <;> simp [repeatedURLs, h]
  | cons x xs ih =>
    rw [repeatedURLs]
    by_cases eq : x = url
    · subst x
      by_cases h : url ∈ seen
      · simp [Std.HashSet.contains_iff_mem, h, ih]
      · simp [Std.HashSet.contains_iff_mem, h, ih]
    · by_cases h : x ∈ seen <;> simp [Std.HashSet.contains_iff_mem, h, ih, eq]

/-- A single pending transfer never consults the batch HTTP snapshot. -/
theorem repeatedURLs_iff (jobs : List Job) (url : String) :
    url ∈ repeatedURLs (jobs.filterMap Job.pendingURL) ↔
      2 ≤ (jobs.filterMap Job.pendingURL).count url := by
  simp [repeatedURLs_acc]

/-- The snapshot may affect only queued remote fallbacks with an absent URL.
    A hit at the integrity-addressed layer always keeps its own read path. -/
theorem initialMiss_iff (j : Job) (missing : Std.HashSet String) :
    j.initialMiss missing = true ↔ ∃ r url, j = .queued r ∧ r.lookup = false ∧
      r.spec.source = .remote url ∧ url ∈ missing := by
  cases j with
  | queued r =>
    cases s : r.spec.source <;> cases l : r.lookup <;>
      simp [Job.initialMiss, Job.pendingURL, l, s, Std.HashSet.contains_iff_mem]
  | _ => simp [Job.initialMiss, Job.pendingURL]

theorem afterProbes_perm (jobs : List (Job × Bool)) :
    (afterProbes jobs).Perm (jobs.map Prod.fst) := by
  rw [afterProbes, List.partition_eq_filter_filter]
  exact (List.filter_append_perm _ _).map Prod.fst

theorem versionBatch_members (cfg : Config.Layers) (base : Registry.Address.URL)
    (jobs : List (Job × Bool)) (ok : versionBatch cfg base jobs = true)
    (job : Job) (probe : Bool) (mem : (job, probe) ∈ jobs) :
    (job.coldRemote = true ∧ job.servedBy base = true) ∨
      ∃ req, job.exact? = some req ∧ ∃ url,
        Registry.Address.parse (HttpClient.registry cfg req.scope?) = some url ∧
        Install.RegistrySource.agrees base url = true := by
  have h := List.all_eq_true.mp (Bool.and_eq_true _ _ |>.mp ok).2 (job, probe) mem
  simpa only [Bool.or_eq_true, Bool.and_eq_true, Job.localVersion, Option.any_eq_true] using h

theorem Transfer.begin_job (job : Job) (settle : Bool) :
    (begin settle job).job = job := by
  cases settle <;> cases h : job.exact? <;> simp [begin, h, Transfer.job]

theorem Transfer.advance_job (work : Transfer) (reply : work.Reply) :
    (work.advance reply).job = work.job := by
  cases work with
  | start j req =>
    change Option InstallDownload.Selected at reply
    cases reply <;> rfl
  | _ => rfl

def Transfer.remaining : Transfer → Nat
  | .start .. => 3
  | .expand .. => 2
  | .ready .. => 1

theorem Transfer.budget (t : Transfer) :
    0 < t.remaining ∧ t.remaining ≤ rounds := by
  cases t <;> simp [remaining, rounds]

theorem Transfer.progress (t : Transfer) (reply : t.Reply) :
    (∃ job packet, t = .ready job packet) ∨ (t.advance reply).remaining < t.remaining := by
  cases t with
  | ready j p => exact .inl ⟨j, p, rfl⟩
  | expand j req => exact .inr (by simp [advance, remaining])
  | start j req =>
    change Option InstallDownload.Selected at reply
    right
    cases reply <;> simp [advance, remaining]

theorem Transfer.recover (j : Job) (req : Package.Spec.Request) (full : InstallDownload.Selected) :
    ((Transfer.start j req).advance none).advance full = .ready j (some full) := rfl

theorem Transfer.selected (j : Job) (req : Package.Spec.Request) (packet : InstallDownload.Selected) :
    (Transfer.start j req).advance (some packet) = .ready j (some packet) := rfl

theorem selection_failure_iff (b : Batch) (packet : Option InstallDownload.Selected) :
    b.deferSelection packet = true ↔ b.settle = true ∧
      ∃ e, packet = some (.error e) ∧ (e.code = "ETARGET" ∨ e.code = "ENOVERSIONS") := by
  cases packet with
  | none => simp [Batch.deferSelection]
  | some r => cases r <;> simp [Batch.deferSelection]

theorem deferHttp_iff (b : Batch) (e : HttpClient.PackageError) :
    b.deferHttp e = true ↔ b.settle = true ∧
      ∃ status, e.status = some status ∧ 400 ≤ status ∧ status < 600 := by
  cases status : e.status <;> simp [Batch.deferHttp, status]

theorem optional_never_deferred (b : Batch) (e : HttpClient.PackageError)
    (packet : Option InstallDownload.Selected) :
    b.deferFailure true e packet = false := by
  simp [Batch.deferFailure]

theorem required_deferred_iff (b : Batch) (e : HttpClient.PackageError)
    (packet : Option InstallDownload.Selected) :
    b.deferFailure false e packet = true ↔ b.settle = true ∧
      ((∃ status, e.status = some status ∧ 400 ≤ status ∧ status < 600) ∨
       ∃ failure, packet = some (.error failure) ∧
         (failure.code = "ETARGET" ∨ failure.code = "ENOVERSIONS")) := by
  simp only [Batch.deferFailure, Bool.not_false, Bool.true_and, Bool.or_eq_true,
    deferHttp_iff, selection_failure_iff, and_or_left]

theorem dispatch_groups (jobs : List (Job × Bool)) (cold : ∀ p ∈ jobs, p.1.coldRemote = true)
    (probe : jobs.any Prod.snd = true) (direct : jobs.any (fun p => !p.2) = true) :
    dispatch jobs = ⟨(jobs.filter (fun p => !p.2)).map Prod.fst ++
      (jobs.filter Prod.snd).map Prod.fst, true⟩ := by
  simp [dispatch, afterProbes, List.all_eq_true.mpr cold, probe, direct, List.partition_eq_filter_filter, Function.comp_def]

theorem dispatch_perm (jobs : List (Job × Bool)) : (dispatch jobs).jobs.Perm (jobs.map Prod.fst) := by
  unfold dispatch
  split
  · exact afterProbes_perm jobs
  · exact List.Perm.refl _

theorem dispatch_barrier (jobs : List (Job × Bool)) (j : Job) (wasLookup : Bool)
    (mem : (j, wasLookup) ∈ jobs) (barrier : j.coldRemote = false) :
    dispatch jobs = ⟨jobs.map Prod.fst, false⟩ := by
  unfold dispatch
  split
  · rename_i all
    have := List.all_eq_true.mp all.1 (j, wasLookup) mem
    simp [barrier] at this
  · rfl

theorem firstFailure_order (earlier rest : List Graph.Node) (n : Graph.Node)
    (failures : Graph.Map HttpClient.PackageError) (e : HttpClient.PackageError)
    (clear : ∀ p ∈ earlier, failures[p.location]? = none) (rejected : failures[n.location]? = some e) :
    firstFailure (earlier ++ n :: rest) failures = some e := by
  induction earlier with
  | nil => simp [firstFailure, rejected]
  | cons p tail ih =>
    have head := clear p (by simp)
    have next := ih (fun x member => clear x (List.mem_cons_of_mem _ member))
    simpa [firstFailure, List.findSome?, head] using next

end Vnpm.Runtime.Unpack

namespace Vnpm.Runtime.InstallDownload

theorem previous_iff (cfg : Config.Layers) (req : Package.Spec.Request) (journal : Manifests.Journal)
    (key : String) (doc : Json) :
    previous cfg req journal = some (key,doc) ↔
      key = Manifests.documentKey cfg req (Registry.ReleasePolicy.cutoff cfg 0).isSome ∧
        journal.documents[key]? = some doc := by
  simp [previous, Option.bind_eq_some_iff]
  grind

end Vnpm.Runtime.InstallDownload
