import Vnpm.Registry.Credentials

namespace Vnpm.Registry.Redirect

open Config Http

def follows (status : Nat) := [301, 302, 303, 307, 308].contains status

def follow (cfg : Layers) (req : Request) (r : Response) (hops : Nat) : Except Failure Request := do
  let some raw := r.headers.lookup "location" |
    throw ⟨"EINVALIDREDIRECT", "redirect location header missing for: " ++ redact req.url⟩
  if hops >= 20 then throw ⟨"EMAXREDIRECT", "maximum redirect reached at: " ++ redact req.url⟩
  let some base := Address.parse req.url | throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let some dest := Address.resolve base raw | throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let headers := Credentials.forward cfg base dest req.headers
  return {req with url := dest.format, headers}

end Vnpm.Registry.Redirect
