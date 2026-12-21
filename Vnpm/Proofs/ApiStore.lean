import Vnpm.Runtime.ApiStore
import Vnpm.Proofs.ApiPack
import Vnpm.Proofs.ApiMembership
import Vnpm.Proofs.Integrity

namespace Vnpm.Api.PackStore

open Integrity

theorem location_ok (dir : String) (u : Unit) :
    location dir = .ok u ↔ Api.Pack.absolute dir = true ∧ dir ≠ "/" := by
  cases u
  simp [location]

theorem file_spec (dir : String) (pkg dry : Json) (t : Target) :
    file dir pkg dry = .ok t ↔ dry = .bool false ∧ Api.Pack.absolute dir = true ∧ dir ≠ "/" ∧
      ∃ path, Api.Pack.destination pkg = .ok path ∧ t = .file dir path := by
  unfold file
  split
  · simp [bound_success,location_ok,pure,Except.pure,and_assoc,eq_comm (a := t)]
  · rename_i h
    simp [throw,MonadExcept.throw]
    intro eq
    exact False.elim (h eq)

theorem file_path (dir : String) (pkg dry : Json) (to : String) (name : Vnpm.Archive.Path)
    (ok : file dir pkg dry = .ok (.file to name)) :
    dry = .bool false ∧ to = dir ∧ name.parts.length = 1 ∧
      name.parts.all Vnpm.Archive.safePart = true := by
  obtain ⟨rfl,_,_,p,d,h⟩ := (file_spec ..).mp ok
  cases h
  exact ⟨rfl,rfl,Api.Pack.safe_output d⟩

theorem cache_path (dir origin : String) (t : Target) (ok : cache dir origin = .ok t) :
    Api.Pack.absolute dir = true ∧ dir ≠ "/" ∧ origin ≠ "" ∧ origin.contains '\x00' = false ∧
      t = .cache dir ("pacote:tarball:" ++ origin) := by
  simp only [cache,bound_success,location_ok] at ok
  obtain ⟨_,⟨a,b⟩,h⟩ := ok
  split at h
  · contradiction
  · rename_i usable
    cases h
    simp [a,b]
    simpa using usable

theorem verified (target : Target) (claim : String) (bytes : ByteArray) (hash : Hash)
    (job : Job) (ok : commit target claim bytes hash = .ok job) :
    job.target = target ∧ job.payload.data = bytes ∧ job.payload.measured = hash ∧
    job.payload.expected = Integrity.parse claim := by
  unfold commit at ok
  split at ok
  · contradiction
  · rename_i v valid
    cases ok
    exact ⟨rfl,accept_inputs _ _ _ _ _ valid⟩

theorem authorized (target : Target) (claim : String) (bytes : ByteArray) (hash : Hash) :
    (∃ job, commit target claim bytes hash = .ok job) ↔
      strongest (Integrity.parse claim) = some hash.alg ∧
      ∃ h ∈ Integrity.parse claim, h.alg = hash.alg ∧ h.digest = hash.digest := by
  rw [← accept_iff (Integrity.parse claim) bytes hash none]
  unfold commit
  cases accept (Integrity.parse claim) bytes hash <;> simp

theorem changed (target : Target) (claim : String) (bytes : ByteArray) (hash : Hash)
    (mismatch : ∀ h ∈ Integrity.parse claim, h.alg = hash.alg → h.digest ≠ hash.digest)
    (job : Job) : commit target claim bytes hash ≠ .ok job := by
  intro ok
  obtain ⟨_,h,mem,alg,digest⟩ := (authorized ..).mp ⟨job,ok⟩
  exact mismatch h mem alg digest

theorem success_reply (job : Job) :
    (report job).body.size = 0 ∧
    ∃ h ∈ job.payload.expected, h.alg = job.payload.measured.alg ∧
      h.digest = job.payload.measured.digest ∧
      (report job).metadata = .str job.payload.measured.render := by
  obtain ⟨_,h,m,a,b⟩ := verified_evidence job.payload
  exact ⟨rfl,h,m,a,b,rfl⟩

end Vnpm.Api.PackStore
