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

theorem deferHttp_iff (b : Batch) (e : HttpClient.PackageError) :
    b.deferHttp e = true ↔ b.settle = true ∧
      ∃ status, e.status = some status ∧ 400 ≤ status ∧ status < 600 := by
  cases status : e.status <;> simp [Batch.deferHttp, status]

theorem dispatch_groups (jobs : List (Job × Bool)) (cold : ∀ p ∈ jobs, p.1.coldRemote = true)
    (probe : jobs.any Prod.snd = true) (direct : jobs.any (fun p => !p.2) = true) :
    dispatch jobs = ⟨(jobs.filter (fun p => !p.2)).map Prod.fst ++
      (jobs.filter Prod.snd).map Prod.fst, true⟩ := by
  simp [dispatch, List.all_eq_true.mpr cold, probe, direct, List.partition_eq_filter_filter, Function.comp_def]

theorem dispatch_perm (jobs : List (Job × Bool)) : (dispatch jobs).jobs.Perm (jobs.map Prod.fst) := by
  unfold dispatch
  split
  · rw [List.partition_eq_filter_filter]
    exact (List.filter_append_perm _ _).map Prod.fst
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
