import Vnpm.Api.PackDigest
import Vnpm.Proofs.ApiWire
import Vnpm.Proofs.Download

namespace Vnpm.Api.PackDigest

open Integrity

theorem strongest_selected (raw : String) (requested : List Algorithm) (alg : Algorithm)
    (ok : selected (some raw) requested = .ok alg) :
    strongest (Integrity.parse raw) = some alg := Api.Archive.selected ok

theorem chosen_measured (requested : List Algorithm) (chosen : Algorithm) :
    chosen ∈ measureList requested chosen := by simp [measureList]

theorem measurements_exact (requested : List Algorithm) (chosen alg : Algorithm) :
    alg ∈ measureList requested chosen ↔ alg ∈ requested ∨ alg = chosen := by
  simp [measureList]

theorem newly_measured (requested actual : List Hash) (h : Hash) :
    h ∈ extra requested actual ↔ h ∈ actual ∧ ∀ k ∈ requested, k.alg ≠ h.alg := by
  simp [extra]

theorem retained_claim (requested actual : List Hash) (h : Hash) (mem : h ∈ requested) :
    (requested ++ extra requested actual).filter (·.alg == h.alg) =
      requested.filter (·.alg == h.alg) := by
  rw [List.filter_append]
  suffices (extra requested actual).filter (·.alg == h.alg) = [] by simp [this]
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro k hk
  obtain ⟨seen,eqn⟩ := List.mem_filter.mp hk
  exact (newly_measured ..).mp seen |>.2 h mem (beq_iff_eq.mp eqn).symm

theorem size_error (p : Plan) (bytes : ByteArray) (actual : List Hash) (n : String)
    (supplied : p.size = some n) (wrong : n ≠ toString bytes.size) :
    check p bytes actual = .error (sizeError p.claim n bytes.size) := by
  change n ≠ bytes.size.repr at wrong
  simp [check,supplied,wrong]

theorem witness (p : Plan) (bytes : ByteArray) (actual : List Hash) (packet : Wire.Packet)
    (ok : check p bytes actual = .ok packet) :
    (∀ n, p.size = some n → n = toString bytes.size) ∧
    ∃ h ∈ actual, h.alg = p.alg ∧ ∃ payload, Vnpm.Archive.capture p.claim bytes h = .ok payload ∧
      packet = ⟨.str (display (claims p.claim) actual),payload.data⟩ := by
  unfold check at ok
  split at ok
  · contradiction
  · rename_i size
    constructor
    · intro n someSize
      simpa [someSize] using size
    split at ok
    · contradiction
    · rename_i h found
      refine ⟨h,List.mem_of_find?_eq_some found,by simpa using List.find?_some found,?_⟩
      dsimp only at ok
      split at ok
      · contradiction
      · rename_i payload captured
        exact ⟨payload,captured,(Except.ok.inj ok).symm⟩

theorem preserved_bytes (p : Plan) (bytes : ByteArray) (actual : List Hash) (packet : Wire.Packet)
    (ok : check p bytes actual = .ok packet) :
    packet.body = bytes ∧ packet.metadata = .str (display (claims p.claim) actual) := by
  obtain ⟨_,h,_,_,payload,captured,rfl⟩ := witness _ _ _ _ ok
  exact ⟨(Vnpm.Archive.capture_preserves _ _ h _ captured).1,rfl⟩

theorem matching_claim (p : Plan) (raw : String) (bytes : ByteArray) (actual : List Hash)
    (packet : Wire.Packet) (supplied : p.claim = some raw) (ok : check p bytes actual = .ok packet) :
    strongest (Integrity.parse raw) = some p.alg ∧
    ∃ h ∈ actual, h.alg = p.alg ∧ ∃ claim ∈ Integrity.parse raw,
      claim.alg = p.alg ∧ claim.digest = h.digest := by
  obtain ⟨_,h,mem,alg,payload,captured,_⟩ := witness _ _ _ _ ok
  rw [supplied] at captured
  obtain ⟨v,_,_,measured,expected⟩ := Vnpm.Archive.claimed_content _ _ _ _ captured
  have ev := verified_evidence v
  rw [expected,measured,alg] at ev
  exact ⟨ev.1,h,mem,alg,ev.2⟩

end Vnpm.Api.PackDigest
