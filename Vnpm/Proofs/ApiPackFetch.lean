import Vnpm.Api.PackFetch
import Vnpm.Proofs.ApiStore

namespace Vnpm.Api.PackFetch

open Package Integrity

theorem follow_spec (s : Spec.Result) (path : String) (p : Json) (registry : Bool) (v : Json) :
    follow s path p registry = .ok v ↔
      sameSource s path registry = true ∧ Pack.authorize s p false registry = .ok () ∧
      Pack.describe s true false = v := by
  unfold follow
  split
  · exact iff_of_false (fun h => by contradiction) (by simp_all)
  · rename_i h
    cases e : Pack.authorize s p false registry with
    | error err => exact iff_of_false (fun h => by contradiction) (by simp)
    | ok u => cases u; simp_all [bound_success,pure,Except.pure]

theorem follow_kind (s : Spec.Result) (path : String) (p : Json) (registry : Bool) (v : Json)
    (ok : follow s path p registry = .ok v) :
    (s.type = "remote" ∨ registry = false ∧ s.type = "file" ∧ Pack.absolute path = true) ∧
    s.fetch? = some path := by
  simpa [sameSource,and_assoc] using ((follow_spec ..).mp ok).1

theorem remote_only (s : Spec.Result) (path : String) (p : Json) (v : Json)
    (ok : follow s path p true = .ok v) : s.type = "remote" ∧ s.fetch? = some path := by
  simpa using follow_kind _ _ _ _ _ ok

theorem local_permission (s : Spec.Result) (path : String) (p : Json) (v : Json)
    (ok : follow s path p false = .ok v) :
    Pack.lookup p (Registry.SourcePolicy.kind s) = "all" := by
  have h := ((follow_spec ..).mp ok).2.1
  simp [Pack.authorize,Pack.permission,Registry.SourcePolicy.allowed] at h
  exact h

theorem no_resolved_hook (s : Spec.Result) (path : String) (p : Json) (registry : Bool) (v : Json)
    (ok : follow s path p registry = .ok v) : v.get "hooks" ≠ .bool true := by
  rw [← ((follow_spec ..).mp ok).2.2]
  simp [Pack.hook_scope]

theorem cache_spec (preferOnline : Bool) (sri : Option String) :
    useCache preferOnline sri = true ↔ preferOnline = false ∧ ∃ claim, sri = some claim := by
  cases sri <;> simp [useCache]

theorem fallback (code : String) (corrupt : Bool)
    (ok : miss (.str code) = .ok (.arr [.bool true,.bool corrupt])) :
    code = "ENOENT" ∨ code = "EISDIR" ∨ code = "EINTEGRITY" ∨ code = "Z_DATA_ERROR" := by
  simp [miss,PackSteps.retriable] at ok
  exact ok.1

theorem recorded (claim : String) (bytes : ByteArray) (actual : List Hash) (r : Record)
    (ok : record claim bytes actual = .ok r) :
    actual = r.primary :: r.rest ∧ r.payload.data = bytes ∧
    r.payload.measured ∈ actual ∧ r.payload.expected = Integrity.parse claim := by
  cases actual with
  | nil => contradiction
  | cons first rest =>
    simp only [record] at ok
    split at ok
    · split at ok
      · rename_i measured found
        split at ok
        · contradiction
        · rename_i verified accepted
          cases ok
          obtain ⟨data,hash,expected⟩ := accept_inputs _ _ _ _ _ accepted
          exact ⟨rfl,data,hash.symm ▸ List.mem_of_find?_eq_some found,expected⟩
      · contradiction
    · contradiction

theorem index_measurements (claim : String) (bytes : ByteArray) (actual : List Hash) (r : Record)
    (ok : record claim bytes actual = .ok r) : r.index = Integrity.render actual := by
  rw [(recorded _ _ _ _ ok).1]
  rfl

theorem record_match (claim : String) (bytes : ByteArray) (actual : List Hash) (r : Record)
    (ok : record claim bytes actual = .ok r) :
    ∃ h ∈ actual, strongest (Integrity.parse claim) = some h.alg ∧
      ∃ k ∈ Integrity.parse claim, k.alg = h.alg ∧ k.digest = h.digest := by
  obtain ⟨_,_,mem,expected⟩ := recorded _ _ _ _ ok
  exact ⟨r.payload.measured,mem,expected ▸ verified_evidence r.payload⟩

end Vnpm.Api.PackFetch
