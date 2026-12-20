import Vnpm.Registry.WebAuth

namespace Vnpm.Registry.WebMfa

open Config Address Http

/-- The OTP endpoint is handed out by one registry. A second matching
    registry at the host root cannot widen the more specific path.
    Unlike the initial login protocol there is no mirror substitution. -/
def contained (cfg : Layers) (fromUrl dest : URL) : Bool :=
  sameOrigin fromUrl dest && Mfa.trusted cfg fromUrl &&
    (Mfa.roots cfg).all fun root => !Submit.under root fromUrl || Submit.under root dest

def dialog (cfg : Layers) (r : Response) : Option WebAuth.Dialog := do
  guard (Mfa.challenge r)
  let body ← r.json
  let login := body.text "authUrl"
  let done := body.text "doneUrl"
  let target ← Address.parse r.url
  let page ← Address.parse login
  let dest ← Address.parse done
  guard (Oidc.secure target && Oidc.secure page && Oidc.secure dest)
  guard (contained cfg target dest && !dest.path.contains '%' && !done.contains '#')
  return ⟨login,dest⟩

end Vnpm.Registry.WebMfa
