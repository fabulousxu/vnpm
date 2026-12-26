import Vnpm.Registry.Oidc
import Vnpm.Registry.Provenance

namespace Vnpm.Registry.Attestation

open Config Http

/-- The unverified claim is only a hint for enabling an extra check.
    Registry credentials always come from a successful exchange. -/
def claims (token : String) : Option Json := do
  let header :: body :: _ := token.splitOn "." | none
  guard (!header.isEmpty && !body.isEmpty)
  (Json.parse (Utf8.decode (Binary.displayBase64 body))).toOption

def candidate (env : Environment) (isDefault : Bool) (file : String) (grant : Option Oidc.Grant) : Bool :=
  isDefault && file.isEmpty && !CI.circle env && grant.any fun g =>
    (claims g.idToken).any fun payload =>
      (CI.github env && payload.get "repository_visibility" == .str "public") ||
      (CI.gitlab env && payload.get "project_visibility" == .str "public" &&
        !((env.lookup "SIGSTORE_ID_TOKEN").getD "").isEmpty)

def privatePackage := "Can't generate provenance for new or private package, you must set `access` to public."

def prerequisites (env : Environment) : Except String Unit :=
  if CI.github env then
    if ((env.lookup "ACTIONS_ID_TOKEN_REQUEST_URL").getD "").isEmpty then
      .error "Provenance generation in GitHub Actions requires \"write\" access to the \"id-token\" permission"
    else .ok ()
  else if CI.gitlab env then
    if ((env.lookup "SIGSTORE_ID_TOKEN").getD "").isEmpty then
      .error ("Provenance generation in GitLab CI requires \"SIGSTORE_ID_TOKEN\" with \"sigstore\" " ++
        "audience to be present in \"id_tokens\". For more info see:\n" ++
        "https://docs.gitlab.com/ee/ci/secrets/id_token_authentication.html")
    else .ok ()
  else .error ("Automatic provenance generation not supported for provider: " ++ Provenance.provider env)

def actions (endpoint : Address.URL) (token : String) : Option Request :=
  if Oidc.secure endpoint && Oidc.usable token then
    let params := Form.parse (endpoint.query.dropPrefix "?").toString
    let query := Form.query (params ++ [("audience","sigstore")])
    some {url := endpoint.origin ++ endpoint.path ++ "?" ++ query,cache := false
          headers := [("accept","application/json"),("authorization","Bearer " ++ token)]}
  else none

/-- Complete the signer's application headers at the transport boundary. -/
def signingRequest (endpoint : Address.URL) (token : String) : Option Request :=
  (actions endpoint token).map fun req => {req with headers := req.headers ++ Oidc.transportHeaders}

inductive Plan where
  | preview | offline | plain | conflict | generate | supplied (file : String)
  deriving Repr, BEq

def plan (dry offline enabled : Bool) (file : String) : Plan :=
  if dry then .preview
  else if offline then .offline
  else if file.isEmpty then (if enabled then .generate else .plain)
  else if enabled then .conflict else .supplied file

/-- The verifier is handed the very same bundle that passed the subject
    check. It must accept before the attachment is added. -/
def supplied {m : Type → Type} [Monad m] (s : Provenance.Subject) (r : Publish.Release)
    (doc bundle : Json) (verify : Json → m (Except String Unit)) : m (Except String Json) :=
  match Provenance.inspect s bundle with
  | .error e => pure (.error e)
  | .ok () => do
    let checked ← verify bundle
    return checked.map fun _ => Provenance.attach doc r bundle

end Vnpm.Registry.Attestation
