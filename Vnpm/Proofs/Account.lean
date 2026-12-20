import Vnpm.Runtime.Identity

namespace Vnpm.Registry.Account

open Config

theorem exact_scope {a b : Layers} {url key : String}
    (scope : Auth.scope? url = some key)
    (same : ∀ field, a.string (key ++ ":" ++ field) = b.string (key ++ ":" ++ field)) :
    profile a url = profile b url := by
  have cert := same "certfile"
  have secret := same "keyfile"
  simp only [String.append_assoc] at cert secret
  change a.string (key ++ ":certfile") = b.string (key ++ ":certfile") at cert
  change a.string (key ++ ":keyfile") = b.string (key ++ ":keyfile") at secret
  simp [profile,scope,atScope,Credentials.certificate,same,cert,secret]

theorem invalid_url (cfg : Layers) {base : String} (bad : Auth.scope? base = none) :
    identify (profile cfg base) = .missing := by
  simp [profile,bad]
  rfl

theorem prefer_token {token : String} (set : token ≠ "") (user secret encoded : String) :
    method token user secret encoded = .bearer token := by simp [method,set]

theorem prefer_pair {user secret : String} (named : user ≠ "") (hasPass : secret ≠ "")
    (encoded : String) :
    method "" user secret encoded = .basic user (Utf8.decode (Binary.displayBase64 secret)) := by
  simp [method,named,hasPass]

theorem requires_credentials {p : Profile} (remote : identify p = .query) :
    p.certificate = true ∨ ∃ token, p.method = .bearer token := by
  rcases p with ⟨m,cert⟩
  cases m <;> cases cert <;> simp_all [identify]
  split at remote <;> contradiction

theorem local_user {m : Type → Type} [Monad m] {who : String} (present : who ≠ "")
    (secret : String) (cert : Bool) (read : Unit → m Json) :
    lookup ⟨.basic who secret,cert⟩ read = pure (some who) := by
  simp [lookup,identify,present]

theorem no_credentials {m : Type → Type} [Monad m] (read : Unit → m Json) :
    lookup {} read = pure none := by simp [lookup,identify]

theorem bearer_lookup {m : Type → Type} [Monad m] (token : String) (cert : Bool) (read : Unit → m Json) :
    lookup ⟨.bearer token,cert⟩ read =
      (do return ((← read ()).get "username").string?) := by simp [lookup,identify]

theorem certificate_lookup {m : Type → Type} [Monad m] (read : Unit → m Json) :
    lookup ⟨.anonymous,true⟩ read =
      (do return ((← read ()).get "username").string?) := by simp [lookup,identify]

theorem private_request (base path : String) (res : Http.Response) :
    let req := (Runtime.RegistryAPI.accountEndpoint base path).request
    req.cache = false ∧ ResponseCache.storable req res = false := by
  simp [Runtime.RegistryAPI.accountEndpoint,Runtime.RegistryAPI.Endpoint.request,ResponseCache.storable]

end Vnpm.Registry.Account
