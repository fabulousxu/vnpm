import Vnpm.Runtime.Unpack
import Vnpm.Proofs.Extract

namespace Vnpm.Runtime.Unpack

open Vnpm.Archive Integrity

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

end Vnpm.Runtime.Unpack
