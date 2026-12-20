import Vnpm.Registry.Redirect

namespace Vnpm.Registry.Credentials

open Config Address Http

theorem first_match (cfg : Layers) (keys : List String) (key value : String)
    (h : select cfg keys = some (key, value)) :
    ∃ prior rest, keys = prior ++ key :: rest ∧ authorization cfg key = some value ∧
      ∀ other ∈ prior, authorization cfg other = none := by
  induction keys with
  | nil => simp [select] at h
  | cons k ks ih =>
    cases ha : authorization cfg k with
    | none =>
      simp only [select, ha] at h
      split at h
      · contradiction
      obtain ⟨prior, rest, eq, auth, before⟩ := ih h
      refine ⟨k :: prior, rest, by simp [eq], auth, ?_⟩
      simpa [ha] using before
    | some v =>
      simp [select, ha] at h
      obtain ⟨rfl, rfl⟩ := h
      exact ⟨[], ks, rfl, ha, by simp⟩

theorem selected_key (cfg : Layers) (keys : List String) (key value : String)
    (h : select cfg keys = some (key, value)) :
    key ∈ keys ∧ authorization cfg key = some value := by
  obtain ⟨_, _, eq, auth, _⟩ := first_match _ _ _ _ h
  exact ⟨by simp [eq], auth⟩

theorem candidate_scope (cfg : Layers) (u : URL) (key : String) (h : key ∈ candidates cfg u) :
    key ∈ keys u ∨ ∃ base, registry cfg = some base ∧
      u.scheme = base.scheme ∧ u.host = base.host ∧ key ∈ keys base := by
  cases hr : registry cfg with
  | none => simp_all [candidates]
  | some base =>
    by_cases ho : sameOrigin u base = true
    · have same : u.scheme = base.scheme ∧ u.host = base.host := by simpa [sameOrigin] using ho
      simpa [candidates, hr, ho, same.1, same.2] using h
    · have mem : key ∈ keys u := by simpa [candidates, hr, ho] using h
      exact .inl mem

theorem header_scope (cfg : Layers) (u : URL) (value : String)
    (h : ("authorization", value) ∈ headers cfg u) :
    ∃ key, authorization cfg key = some value ∧
      (key ∈ keys u ∨ ∃ base, registry cfg = some base ∧
        u.scheme = base.scheme ∧ u.host = base.host ∧ key ∈ keys base) := by
  have selected : ∃ key, select cfg (candidates cfg u) = some (key, value) := by
    cases hs : select cfg (candidates cfg u) with
    | none => simp [headers, hs] at h
    | some pair =>
      obtain ⟨key, auth⟩ := pair
      simp [headers, hs] at h
      split at h <;> simp at h <;> exact ⟨key, by simp [h]⟩
  obtain ⟨key, hs⟩ := selected
  have valid := selected_key _ _ _ _ hs
  exact ⟨key, valid.2, candidate_scope _ _ _ valid.1⟩

theorem cross_origin_drops (cfg : Layers) (a b : URL) (fields : Headers)
    (different : a.scheme ≠ b.scheme ∨ a.host ≠ b.host) (key value : String)
    (sensitive : ResponseCache.sensitive key = true) :
    (key, value) ∉ forward cfg a b fields := by
  have h : sameOrigin a b = false := by
    rcases different with d | d <;> simp [sameOrigin, d]
  simp [forward, sensitive, h]

theorem forwarded_authorization (cfg : Layers) (a b : URL) (fields : Headers) (value : String)
    (h : ("authorization", value) ∈ forward cfg a b fields) :
    ("authorization", value) ∈ fields ∧ a.scheme = b.scheme ∧ a.host = b.host ∧
      ∃ key ∈ keys b, authorization cfg key = some value := by
  have sensitive : ResponseCache.sensitive "authorization" = true := by
    decide
  simp [forward, sensitive, sameOrigin] at h
  obtain ⟨mem, ⟨scheme, host⟩, key, selected⟩ := h
  have valid := selected_key _ _ key value selected
  exact ⟨mem, scheme, host, key, valid⟩

end Vnpm.Registry.Credentials

namespace Vnpm.Registry.Redirect

open Http

theorem bound (cfg : Config.Layers) (req : Request) (r : Response) (hops : Nat) (dst : Request)
    (h : follow cfg req r hops = .ok dst) : hops < 20 := by
  by_cases hh : hops >= 20
  · cases e : r.headers.lookup "location" <;>
      simp only [follow, e, ite_eq_left hh] at h <;> cases h
  · omega

end Vnpm.Registry.Redirect

namespace Vnpm.Registry.Credentials

theorem identity_scope (cfg : Config.Layers) (url : Address.URL) (files : String × String)
    (h : identity cfg url = some files) :
    url.scheme = "https" ∧ ∃ key ∈ keys url, certificate cfg key = some files := by
  by_cases scheme : url.scheme = "https"
  · simp [identity, scheme, guard, Option.bind_eq_some_iff] at h
    obtain ⟨key, hk, cert⟩ := h
    exact ⟨scheme, key, List.mem_of_find?_eq_some hk, cert⟩
  · simp [identity, scheme, guard, Option.bind_eq_some_iff] at h

end Vnpm.Registry.Credentials
