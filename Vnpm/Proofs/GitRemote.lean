import Vnpm.Package.GitRemote

namespace Vnpm.Package.GitRemote

theorem parsed {raw : String} {u : Endpoint} (ok : parse raw = some u) :
    admissible u = true ∧ raw = u.url := by
  simp [parse, Option.bind_eq_some_iff, guard, and_assoc] at ok
  obtain ⟨_, _, valid, raw, rfl⟩ := ok
  exact ⟨valid, raw⟩

theorem approved {offline : Bool} {g : Spec.Git} {u : Endpoint}
    (ok : route offline g = .ok (.fetch u)) :
    offline = false ∧ GitSource.localRepo g = none ∧ g.fetch = some u.url ∧ admissible u = true := by
  unfold route at ok
  split at ok
  · simp at ok
  rename_i localOnly
  split at ok
  · contradiction
  · rename_i url h
    split at ok
    · contradiction
    simp at ok
    subst url
    obtain ⟨raw, fetch, accepted⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨valid, rfl⟩ := parsed accepted
    simp_all

theorem isolated (g : Spec.Git) (u : Endpoint) :
    route true g ≠ .ok (.fetch u) := by
  intro h
  cases (approved h).1

theorem local_unchanged (g : Spec.Git) (offline : Bool) (path : String)
    (ok : GitSource.localRepo g = some path) : route offline g = .ok (.localStore path) := by
  simp [route, ok]

theorem public_url {offline : Bool} {g : Spec.Git} {u : Endpoint}
    (ok : route offline g = .ok (.fetch u)) :
    authority u.authority = true ∧ Archive.safePath (u.path.splitOn "/") = true ∧
      ∀ c ∈ u.url.toList, c.toNat > 32 ∧ c.toNat < 127 ∧ !"@%?#\\".contains c := by
  have h := (approved ok).2.2.2
  simp [admissible, and_assoc] at h ⊢
  exact ⟨h.1, h.2.1, h.2.2.2⟩

theorem source_operand {offline : Bool} {g : Spec.Git} {u : Endpoint}
    (ok : route offline g = .ok (.fetch u)) :
    (args u).toList.drop 17 = ["clone", "--mirror", "--no-local", "--no-recurse-submodules",
      "--template=", "--", g.fetch.getD "", "store"] := by
  rw [(approved ok).2.2.1]
  rfl

theorem query_operand {offline : Bool} {g : Spec.Git} {u : Endpoint}
    (ok : route offline g = .ok (.fetch u)) :
    (listArgs u).toList.drop 17 = ["ls-remote", "--", g.fetch.getD ""] := by
  rw [(approved ok).2.2.1]
  rfl

theorem fixed_id {ref : String} (refs : List GitSource.Ref)
    (fixed : GitSource.validId ref = true) : pin refs ref = ref := by
  simp [pin, fixed]

theorem cache_lifetime {cache : Cache} {u : Endpoint} {now : Nat} {raw : String}
    (hit : lookup cache u now = some raw) :
    ∃ stamp, cache.lookup u.url = some (stamp, raw) ∧ stamp ≤ now ∧ now < stamp + 300000 := by
  simp [lookup, fresh, Option.bind_eq_some_iff, guard] at hit
  grind

theorem cache_latest (cache : Cache) (u : Endpoint) (now : Nat) (raw : String) :
    lookup (insert cache u now raw) u now = some raw := by
  simp [lookup, fresh, insert, guard]

theorem cache_bounded (cache : Cache) (u : Endpoint) (now : Nat) (raw : String) :
    (insert cache u now raw).length ≤ 100 := by
  simp [insert]
  omega

theorem access_value (cache : Cache) (u : Endpoint) (now : Nat) :
    (access cache u now).1 = lookup cache u now := by
  unfold access lookup
  split <;> simp_all

theorem access_bounded (cache : Cache) (u : Endpoint) (now : Nat)
    (size : cache.length ≤ 100) : (access cache u now).2.length ≤ 100 := by
  unfold access
  split
  · exact cache_bounded ..
  · exact Nat.le_trans (List.length_filter_le ..) size

theorem access_promotes {cache : Cache} {u : Endpoint} {now : Nat} {raw : String}
    (hit : (access cache u now).1 = some raw) :
    ∃ stamp, cache.lookup u.url = some (stamp, raw) ∧
      (access cache u now).2 = insert cache u stamp raw ∧
      ∀ later, lookup (access cache u now).2 u later = lookup cache u later := by
  rw [access_value] at hit
  obtain ⟨stamp, stored, early, late⟩ := cache_lifetime hit
  have valid : now - stamp < 300000 := by omega
  have found : fresh cache u now = some (stamp, raw) := by
    simp [fresh, stored, guard, valid, early]
  refine ⟨stamp, stored, by simp [access, found], ?_⟩
  intro later
  simp only [access, found]
  simp [lookup, fresh, insert, stored]

end Vnpm.Package.GitRemote
