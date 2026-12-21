import Vnpm.Runtime.RegistrySignature

namespace Vnpm.Audit.Signatures

open Registry

theorem identity_bound (i : Info) (raw : Json) (h : identity i raw = .ok ()) :
    raw.text "name" = i.name ∧ raw.text "version" = i.version ∧
    (Package.Update.truthy (raw.get "_id") = true →
      raw.text "_id" = raw.text "name" "undefined" ++ "@" ++ raw.text "version" "undefined") := by
  simp [identity,bind,Except.bind,throw,pure,Except.pure] at h
  split at h <;> simp_all
  split at h <;> simp_all

theorem selected_manifest (i : Info) (doc : Json) (staged : Bool) (m : Metadata)
    (h : inspect i doc staged = .ok m) :
    canonical i = true ∧ ∃ raw, Pick.pick doc i.version {includeStaged := staged} = .ok raw ∧
      identity i raw = .ok () := by
  cases hc : canonical i
  · simp [inspect,hc,bind,Except.bind,throw] at h
  cases hp : Pick.pick doc i.version {includeStaged := staged} with
  | error => simp [inspect,hc,hp,bind,Except.bind] at h
  | ok raw =>
    cases hid : identity i raw
    · simp [inspect,hc,hp,hid,bind,Except.bind] at h
    · exact ⟨rfl,raw,rfl,hid⟩

theorem guarded (input m : Metadata) (h : guardIntegrity input = .ok m) :
    m = input ∧ (m.signatures ≠ [] ∨ m.attestations.isSome = true →
      ∃ integrity, m.integrity = some integrity ∧ usable integrity = true) := by
  unfold guardIntegrity at h
  split at h
  · contradiction
  next check =>
    cases h
    simp [Option.any_eq_true] at check
    simpa using check

theorem signed_integrity (i : Info) (doc : Json) (staged : Bool) (m : Metadata)
    (h : inspect i doc staged = .ok m) :
    m.info = i ∧ (m.signatures ≠ [] ∨ m.attestations.isSome = true →
      ∃ integrity, m.integrity = some integrity ∧ usable integrity = true) := by
  obtain ⟨hc,raw,selected,ok⟩ := selected_manifest i doc staged m h
  cases eq : signatures (raw.get "dist") <;> simp [inspect,hc,selected,ok,eq,bind,Except.bind] at h
  have result := guarded _ _ h
  exact ⟨by rw [result.1],result.2⟩

theorem expiry (k : Key) (atTime : Option Int) (date : String) (e : k.expires = some date) :
    k.valid atTime = true ↔
      ∃ t stop, atTime = some t ∧ ReleaseTime.millis date = some stop ∧ t < stop := by
  simp [Key.valid,e,Option.any_eq_true]

theorem recognized (id description keyId : String) (ring : List Key) (time : Option Int)
    (k : Key) (h : current id description keyId ring time = .ok k) :
    k ∈ ring ∧ k.id = keyId ∧ k.valid time = true := by
  simp only [current] at h
  cases he : ring.find? (·.id == keyId) with
  | none => simp [he,throw] at h
  | some found =>
    have mem := List.mem_of_find?_eq_some he
    have matchId := List.find?_some he
    simp [he,bind,Except.bind,pure,Except.pure,throw] at h
    split at h <;> simp_all

theorem bound (m : Metadata) (ring : List Key) (sig : Signature) (j : Job)
    (h : authorize m ring sig = .ok j) :
    j.key ∈ ring ∧ j.key.id = sig.keyId ∧ j.signature = sig ∧
    j.key.valid (ReleaseTime.millis m.published) = true ∧
    ∃ digest, m.integrity = some digest ∧ j.message = m.info.id ++ ":" ++ digest := by
  cases e : current m.info.id "a registry signature" sig.keyId ring (ReleaseTime.millis m.published) with
  | error => simp [authorize,e,bind,Except.bind] at h
  | ok k =>
    obtain ⟨mem,eq,ok⟩ := recognized _ _ _ _ _ _ e
    cases v : m.integrity <;> simp [authorize,e,v,bind,Except.bind,pure,Except.pure,throw] at h
    subst j
    simp [mem,eq,ok]

theorem reviewed (id : String) (jobs : List (Except Error Job)) (answers : List (Except Error Bool)) :
    review id jobs answers = .ok none ↔
    (∀ task ∈ jobs, ∃ j, task = .ok j) ∧ answers = List.replicate jobs.length (.ok true) := by
  induction jobs generalizing answers with
  | nil => cases answers <;> simp [review]
  | cons task jobs ih =>
    cases task
    · simp [review]
    cases answers
    · simp [review,List.replicate_succ]
    next a ys =>
      cases a
      · simp [review,List.replicate_succ]
      next result =>
        cases result <;> simp [review,List.replicate_succ,ih]

theorem authenticated (m : Metadata) (ring : List Key) (answers : List (Except Error Bool))
    (h : assess m ring answers = .ok (.ok true)) :
    m.signatures ≠ [] ∧ answers = List.replicate m.signatures.length (.ok true) ∧
    ∀ sig ∈ m.signatures, ∃ j, authorize m ring sig = .ok j := by
  cases e : review m.info.id (plan m ring) answers with
  | error => simp [assess,e,bind,Except.bind] at h
  | ok val =>
    cases val <;> simp [assess,e,bind,Except.bind,pure,Except.pure] at h
    obtain ⟨ok,count⟩ := (reviewed ..).mp e
    exact ⟨h,by simpa [plan] using count,fun sig mem =>
      ok (authorize m ring sig) (List.mem_map.mpr ⟨sig,mem,rfl⟩)⟩

theorem every_signature (m : Metadata) (ring : List Key) (answers : List (Except Error Bool))
    (h : assess m ring answers = .ok (.ok true)) (sig : Signature) (mem : sig ∈ m.signatures) :
    ∃ j, Except.ok j ∈ plan m ring ∧ j.key ∈ ring ∧ j.key.id = sig.keyId ∧ j.signature = sig ∧
      j.key.valid (ReleaseTime.millis m.published) = true ∧
      ∃ digest, m.integrity = some digest ∧ j.message = m.info.id ++ ":" ++ digest := by
  obtain ⟨j,ok⟩ := (authenticated _ _ _ h).2.2 _ mem
  exact ⟨j,List.mem_map.mpr ⟨sig,mem,ok⟩,bound _ _ _ _ ok⟩

theorem wrong_count (m : Metadata) (ring : List Key) (answers : List (Except Error Bool))
    (wrong : answers.length ≠ m.signatures.length) :
    assess m ring answers ≠ .ok (.ok true) := by
  intro h
  have count := (authenticated m ring answers h).2.1
  exact wrong (by simp [count])

theorem unsigned (m : Metadata) (ring : List Key) (h : m.signatures = []) :
    assess m ring [] = .ok (.ok false) := by
  simp [assess,plan,h,review,bind,Except.bind,pure,Except.pure]

end Vnpm.Audit.Signatures

namespace Vnpm.Runtime.RegistrySignature

open Audit.Signatures

theorem complete (count : Nat) (raw : ByteArray) (out : List (Except Error Bool))
    (h : answers count raw = .ok out) : out.length = count := by
  have length {α β : Type} (f : α → Except Error β) (xs : List α) (ys : List β)
      (h : xs.mapM f = .ok ys) : ys.length = xs.length := by
    induction xs generalizing ys with
    | nil =>
      simp [pure,Except.pure] at h
      subst ys
      rfl
    | cons x xs ih =>
      rw [List.mapM_cons] at h
      cases hx : f x <;> cases hxs : xs.mapM f <;>
        simp [hx,hxs,bind,Except.bind,pure,Except.pure] at h
      subst ys
      simp [ih _ hxs]
  simp only [answers] at h
  split at h <;> try contradiction
  split at h <;> try contradiction
  split at h <;> try contradiction
  exact (length _ _ _ h).trans (by simp_all)

end Vnpm.Runtime.RegistrySignature
