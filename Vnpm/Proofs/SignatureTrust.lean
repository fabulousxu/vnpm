import Vnpm.Runtime.SignatureTrust
import Vnpm.Audit.Attestation
import Vnpm.Proofs.RegistrySignature

namespace Vnpm.Audit.Trust

open Signatures Registry Config

theorem selected (cfg : Layers) (base : String) (s : Source)
    (h : source cfg base = .ok s) :
    Address.parse base = some s.url ∧ s.base = base ∧ s.target = keyPath s.url ∧
    Mfa.trusted cfg s.url = true ∧ Oidc.secure s.url = true ∧ s.url.query = "" ∧
    (s.url.scheme = "https" → cfg.get "strict-ssl" ≠ some (.flag false)) := by
  cases he : Address.parse base with
  | none => simp [source,he,throw] at h
  | some u =>
    simp [source,he,bind,Except.bind,pure,Except.pure,throw] at h
    split at h
    · contradiction
    cases h
    simp_all [trusted]

theorem user_cache (cfg : Layers) (project path : String) (h : cachePath cfg project = some path) :
    (∃ layer v, cfg.find "cache" = some (layer,v) ∧ layer ≠ .project) ∧
      path = Path.absolute (cfg.string "cache") "_tuf" ∧
      (project = "/" ∨ project ∉ Path.ancestors path) := by
  simp [cachePath,Option.bind_eq_some_iff,guard] at h
  obtain ⟨a,⟨v,hv⟩,⟨layer,_⟩,safe,rfl⟩ := h
  refine ⟨⟨a,v,hv,?_⟩,rfl,by by_cases t : project = "/"; exact .inl t; exact .inr (safe t)⟩
  intro eq
  subst a
  contradiction

theorem unlisted (s : Source) (row : Json) :
    decode s row = .ok .unlisted ↔ row.text "target" = s.target ∧ row.text "status" = "unlisted" := by
  unfold decode
  by_cases eq : row.text "target" = s.target
  · simp [eq]
    split
    · rename_i status
      rw [status]
      cases (row.get "text").string?
      · simp [throw]
      next text =>
        cases parsed : Json.parse text
        · simp [parsed,throw]
        next doc =>
          cases ks : keys true doc <;> simp [parsed,ks,Functor.map,Except.map]
    · simp_all [pure,Except.pure]
    · simp_all [throw]
  · simp [eq,bind,Except.bind,throw]

theorem target_order (ss : List Source) (xs : List Json) (out : List (Source × Decision))
    (h : decodeAll ss xs = .ok out) :
    out.map Prod.fst = ss ∧ out.length = xs.length := by
  induction ss generalizing xs out with
  | nil =>
    cases xs <;> simp [decodeAll] at h
    subst out
    simp
  | cons s ss ih =>
    cases xs with
    | nil => contradiction
    | cons x xs =>
      cases he : decode s x <;> cases ht : decodeAll ss xs <;>
        simp [decodeAll,he,ht,bind,Except.bind,pure,Except.pure] at h
      subst out
      obtain ⟨eq,len⟩ := ih _ _ ht
      simp [eq,len]

theorem unlisted_source (ss : List Source) (xs : List Json) (out : List (Source × Decision))
    (h : decodeAll ss xs = .ok out) (s : Source) (mem : (s,.unlisted) ∈ out) :
    ∃ row ∈ xs, row.text "target" = s.target ∧ row.text "status" = "unlisted" := by
  induction ss generalizing xs out with
  | nil =>
    cases xs <;> simp [decodeAll] at h
    subst out
    contradiction
  | cons y ss ih =>
    cases xs with
    | nil => contradiction
    | cons x xs =>
      cases he : decode y x <;> cases ht : decodeAll ss xs <;>
        simp [decodeAll,he,ht,bind,Except.bind,pure,Except.pure] at h
      subst out
      rcases List.mem_cons.mp mem with eq|later
      · cases eq
        exact ⟨x,by simp,(unlisted ..).mp he⟩
      · obtain ⟨row,known,fields⟩ := ih _ _ ht later
        exact ⟨row,List.mem_cons_of_mem _ known,fields⟩

variable {m : Type → Type} [Pure m] (s : Source) (read : String → m (List Key))

theorem authoritative (ring : List Key) :
    authority s (.verified ring) read = pure ring := rfl

theorem fallback_only :
    authority s .unlisted read = read (Http.joinUrl s.base "/-/npm/v1/keys") := rfl

end Vnpm.Audit.Trust

namespace Vnpm.Audit.Attestation

open Signatures Registry

theorem same_registry (base target : Address.URL) (metadata : Json)
    (h : endpoint base metadata = some target) :
    Submit.under base target = true ∧ target.query = "" ∧
    target.path.startsWith ((base.path.dropSuffix "/").toString ++ "/-/npm/v1/attestations/") = true := by
  simp [endpoint,guard,Option.bind_eq_some_iff] at h
  obtain ⟨declared,_,⟨start,_⟩,_,safe,path,query⟩ := h
  exact ⟨safe,query,by simpa [path] using start⟩

theorem extracted (raw : Json) (e : Entry) (h : entry raw = .ok e) :
    e.raw = raw ∧ e.bundle = raw.get "bundle" ∧ e.predicate = raw.text "predicateType" ∧
    Provenance.extract e.bundle = .ok e.statement := by
  cases hs : (((raw.get "bundle").get "dsseEnvelope").get "signatures").items with
  | nil => simp [entry,hs,throw] at h
  | cons sig rest =>
    cases rest <;> simp [entry,hs,throw] at h
    cases hv : (sig.get "sig").string? <;> cases he : Provenance.extract (raw.get "bundle") <;>
      simp [hv,he,Except.mapError,Functor.map,Except.map] at h
    subst e
    simp [he]

theorem nonempty (id : String) (ring : List Key) (body : Json) (xs : List Entry)
    (h : records id ring body = .ok xs) :
    xs ≠ [] ∧ ∃ rs, body.get "attestations" = .arr rs ∧ rs.mapM entry = .ok xs := by
  cases ha : body.get "attestations" <;> try simp [records,ha,throw] at h
  next raw =>
    cases raw with
    | nil => simp [bind,Except.bind] at h
    | cons x rs =>
      cases he : entry x <;> cases ht : rs.mapM entry <;>
        simp [List.mapM_cons,he,ht,bind,Except.bind,pure,Except.pure] at h
      split at h
      · contradiction
      cases h
      simp [List.mapM_cons,he,ht,bind,Except.bind,pure,Except.pure]

theorem keyed (id : String) (ring : List Key) (e : Entry) (k : Key)
    (h : selectKey id ring e = .ok (some k)) :
    k ∈ ring ∧ k.id = e.keyId.getD "" ∧ k.valid (integrated e) = true := by
  cases hc : current id "attestations" (e.keyId.getD "") ring (integrated e) <;>
    simp [selectKey,hc,bind,Except.bind,pure,Except.pure] at h
  all_goals split at h <;> simp at h
  subst k
  exact recognized _ _ _ _ _ _ hc

theorem keyless (id : String) (ring : List Key) (e : Entry) :
    selectKey id ring e = .ok none ↔ e.keyId.getD "" = "" := by
  cases hc : current id "attestations" (e.keyId.getD "") ring (integrated e) <;>
    simp [selectKey,hc,bind,Except.bind,pure,Except.pure] <;> split <;> simp_all

theorem digest_bound (manifest : Metadata) (want : Provenance.Subject)
    (h : expected manifest = .ok want) :
    (∃ req, Package.Spec.request (some manifest.info.name) manifest.info.version = .ok req ∧
      Package.Spec.purl req "version" Package.Spec.defaultRegistry = .ok want.name) ∧
    ∃ value hash digest, manifest.integrity = some value ∧ Integrity.parse value = [hash] ∧
      hash.alg = .sha512 ∧ Binary.decode64 hash.digest = some digest ∧
      digest.size = 64 ∧ want.sha512 = Binary.hex digest := by
  cases hr : Package.Spec.request (some manifest.info.name) manifest.info.version <;>
    simp [expected,hr,Except.mapError,bind,Except.bind,throw,pure,Except.pure] at h
  next req =>
    cases hp : Package.Spec.purl req "version" Package.Spec.defaultRegistry <;>
      simp [hp] at h
    cases hi : manifest.integrity <;> simp [hi] at h
    next value =>
      cases hh : Integrity.parse value with
      | nil => simp [hh] at h
      | cons hash rest =>
        cases rest <;> simp [hh] at h
        cases hd : Binary.decode64 hash.digest <;> simp [hd] at h
        next bytes =>
          split at h
          · contradiction
          cases h
          exact ⟨⟨req,rfl,hp⟩,value,hash,bytes,rfl,hh,by simp_all,hd,by simp_all,rfl⟩

theorem subject_bound (id : String) (want : Provenance.Subject) (e : Entry)
    (h : subject id want e = .ok ()) :
    e.predicate ≠ "" ∧ e.statement.text "predicateType" = e.predicate ∧
    ∃ s, (e.statement.get "subject").items = [s] ∧
      (s.get "name").string? = some want.name ∧
      ((s.get "digest").get "sha512").string? = some want.sha512 := by
  cases hs : (e.statement.get "subject").items with
  | nil => simp [subject,hs,throw] at h
  | cons s rest =>
    cases rest <;> simp [subject,hs,bind,Except.bind,throw,pure,Except.pure] at h
    split at h
    · split at h
      · split at h <;> simp_all
      · contradiction
    · contradiction

theorem authorized (manifest : Metadata) (ring : List Key) (e : Entry) (k : Option Key)
    (h : authorize manifest ring e = .ok k) :
    selectKey manifest.info.id ring e = .ok k ∧
    ∃ want, expected manifest = .ok want ∧ subject manifest.info.id want e = .ok () := by
  cases sk : selectKey manifest.info.id ring e <;>
    cases ex : expected manifest <;> simp [authorize,sk,ex,bind,Except.bind] at h
  next key want =>
    cases hs : subject manifest.info.id want e <;>
      simp [hs,pure,Except.pure] at h
    subst k
    exact ⟨rfl,want,rfl,hs⟩

variable {m : Type → Type} [Monad m] [LawfulMonad m] (manifest : Metadata) (ring : List Key)
    (check : Json → Option String → m (Except String Unit)) (e : Entry) (es : List Entry)

theorem refused {err : Error} (bad : authorize manifest ring e = .error err) :
    (validate manifest ring check (e :: es)).run = pure (.error err) := by
  simp [validate,ExceptT.run_bind,bad]

theorem verify_same {k : Option Key} (ok : authorize manifest ring e = .ok k) :
    (validate manifest ring check (e :: es)).run =
      (do match ← check e.bundle (k.map Key.bytes) with
          | .error msg => pure (.ok (.error (rejection manifest.info.id e msg)))
          | .ok () => (validate manifest ring check es).run) := by
  simp [validate,ExceptT.run_bind,ok]
  congr 1

theorem failed {k : Option Key} {msg : String} (ok : authorize manifest ring e = .ok k)
    (bad : check e.bundle (k.map Key.bytes) = pure (.error msg)) :
    (validate manifest ring check (e :: es)).run =
      pure (.ok (.error (rejection manifest.info.id e msg))) := by
  rw [verify_same manifest ring check e es ok,bad]
  simp

theorem remaining {k : Option Key} (ok : authorize manifest ring e = .ok k)
    (good : check e.bundle (k.map Key.bytes) = pure (.ok ())) :
    (validate manifest ring check (e :: es)).run = (validate manifest ring check es).run := by
  rw [verify_same manifest ring check e es ok,good]
  simp

end Vnpm.Audit.Attestation
