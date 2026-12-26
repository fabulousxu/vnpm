import Vnpm.Registry.Attestation

namespace Vnpm.Registry.Attestation

open Config Http

theorem preview (offline enabled : Bool) (path : String) :
    plan true offline enabled path = .preview := by simp [plan]

theorem disconnected (enabled : Bool) (path : String) :
    plan false true enabled path = .offline := by simp [plan]

theorem generating {dry offline enabled : Bool} {path : String}
    (h : plan dry offline enabled path = .generate) :
    dry = false ∧ offline = false ∧ enabled = true ∧ path = "" := by
  cases dry <;> cases offline <;> cases enabled <;> by_cases empty : path = "" <;>
    simp_all [plan]

theorem file_selected {dry offline enabled : Bool} {path file : String}
    (h : plan dry offline enabled path = .supplied file) :
    dry = false ∧ offline = false ∧ enabled = false ∧ path = file ∧ file ≠ "" := by
  cases dry <;> cases offline <;> cases enabled <;> by_cases empty : path = "" <;>
    simp_all [plan]

theorem automatic_requirements {env : Environment} {defaulted : Bool} {file : String}
    {grant : Option Oidc.Grant} (h : candidate env defaulted file grant = true) :
    defaulted = true ∧ file = "" ∧ CI.circle env = false ∧
      ∃ g payload, grant = some g ∧ claims g.idToken = some payload ∧
        ((CI.github env = true ∧ payload.get "repository_visibility" == .str "public") ∨
          (CI.gitlab env = true ∧ payload.get "project_visibility" == .str "public" ∧
            ((env.lookup "SIGSTORE_ID_TOKEN").getD "") ≠ "")) := by
  simp [candidate,Option.any_eq_true] at h
  obtain ⟨⟨⟨d,f⟩,c⟩,g,hg,p,hp,h⟩ := h
  exact ⟨d,f,c,g,p,hg,hp,by simpa [and_assoc] using h⟩

theorem identity_request {endpoint : Address.URL} {secret : String} {req : Request}
    (ok : actions endpoint secret = some req) :
    Oidc.secure endpoint = true ∧ Oidc.usable secret = true ∧ req.cache = false ∧
    req.headers = [("accept","application/json"),("authorization","Bearer " ++ secret)] ∧
    req.url = endpoint.origin ++ endpoint.path ++ "?" ++
      Form.query (Form.parse (endpoint.query.dropPrefix "?").toString ++ [("audience","sigstore")]) := by
  unfold actions at ok
  split at ok
  · rename_i good
    cases ok
    exact ⟨(Bool.and_eq_true_iff.mp good).1,(Bool.and_eq_true_iff.mp good).2,rfl,rfl,rfl⟩
  · contradiction

theorem signing_request {endpoint : Address.URL} {secret : String} {req : Request}
    (ok : signingRequest endpoint secret = some req) :
    Oidc.secure endpoint = true ∧ Oidc.usable secret = true ∧ req.cache = false ∧
    req.headers = [("accept","application/json"),("authorization","Bearer " ++ secret),
      ("user-agent","minipass-fetch/6.0.1 (+https://github.com/isaacs/minipass-fetch)"),
      ("accept-encoding","gzip,deflate"),("connection","keep-alive")] ∧
    req.url = endpoint.origin ++ endpoint.path ++ "?" ++
      Form.query (Form.parse (endpoint.query.dropPrefix "?").toString ++ [("audience","sigstore")]) := by
  unfold signingRequest at ok
  cases h : actions endpoint secret with
  | none => simp [h] at ok
  | some app =>
    obtain ⟨secure,usable,uncached,headers,url⟩ := identity_request h
    rw [h] at ok
    cases ok
    exact ⟨secure,usable,uncached,by simp [headers, Oidc.transportHeaders],url⟩

theorem signing_denied {endpoint : Address.URL} {secret : String}
    (denied : Oidc.secure endpoint = false ∨ Oidc.usable secret = false) :
    signingRequest endpoint secret = none := by
  rcases denied with insecure | invalid <;> simp_all [signingRequest, actions]

variable {m : Type → Type} [Monad m] {s : Provenance.Subject} {r : Publish.Release}
  {doc bundle : Json} {verify : Json → m (Except String Unit)}

theorem bad_subject {msg : String} (bad : Provenance.inspect s bundle = .error msg) :
    supplied s r doc bundle verify = pure (.error msg) := by
  simp [supplied,bad]

theorem same_bundle (ok : Provenance.inspect s bundle = .ok ()) :
    supplied s r doc bundle verify =
      (do let checked ← verify bundle
          return checked.map fun _ => Provenance.attach doc r bundle) := by
  simp [supplied,ok]

theorem rejected [LawfulMonad m] {msg : String} (ok : Provenance.inspect s bundle = .ok ())
    (bad : verify bundle = pure (.error msg)) :
    supplied s r doc bundle verify = pure (.error msg) := by
  simp [supplied,ok,bad,Except.map]

theorem verified [LawfulMonad m] (ok : Provenance.inspect s bundle = .ok ())
    (good : verify bundle = pure (.ok ())) :
    supplied s r doc bundle verify = pure (.ok (Provenance.attach doc r bundle)) := by
  simp [supplied,ok,good,Except.map]

end Vnpm.Registry.Attestation
